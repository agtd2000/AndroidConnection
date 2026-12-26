import Foundation
import Darwin

/// scrcpy video server connection.
///
/// Unlike `adb shell screenrecord`, scrcpy's video server streams an Annex-B
/// H.264 elementary stream with no 180-second limit and without MediaProjection
/// consent. Screen dimming is handled separately in `MirrorSession`; powering
/// the physical display down makes some devices return black frames and drop
/// injected touches.
@MainActor
final class ScrcpyVideo {
    var onData: ((Data) -> Void)?
    var onStatus: ((String) -> Void)?
    var onExit: ((Int32) -> Void)?

    private let adb = ADB.shared
    private let serial: String
    private let remoteJar = "/data/local/tmp/androidconnection-server.jar"

    private var stream: ADBStream?
    private var videoFD: Int32 = -1
    private var controlFD: Int32 = -1
    private var port = 0
    private var running = false
    private let writeLock = NSLock()

    init(serial: String) {
        self.serial = serial
    }

    var isRunning: Bool { running }

    func listCameras() async -> [ScrcpyCameraInfo] {
        guard let jar = Bundle.main.url(forResource: "scrcpy-server", withExtension: "jar") else { return [] }
        _ = try? await adb.run(["push", jar.path, remoteJar], serial: serial, timeout: 30)
        let command = "CLASSPATH=\(remoteJar) app_process / com.genymobile.scrcpy.Server 5.0.1 list_cameras=true log_level=info"
        guard let result = try? await adb.shell(command, serial: serial, timeout: 25) else { return [] }
        let text = result.output + "\n" + result.errorOutput
        let pattern = #"--camera-id=(\d+)\s+\((back|front|external),\s*(\d+)x(\d+),\s*fps=\{([^}]*)\}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        var cameras: [ScrcpyCameraInfo] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges >= 6 {
            let id = ns.substring(with: match.range(at: 1))
            let facingText = ns.substring(with: match.range(at: 2))
            let width = Int(ns.substring(with: match.range(at: 3))) ?? 0
            let height = Int(ns.substring(with: match.range(at: 4))) ?? 0
            let fps = ns.substring(with: match.range(at: 5))
            cameras.append(ScrcpyCameraInfo(
                id: id,
                facing: facingText == "front" ? .front : .back,
                maxWidth: width,
                maxHeight: height,
                fps: fps
            ))
        }
        return cameras
    }

    func start(
        maxSize: Int?,
        bitrate: Int,
        maxFps: Int? = nil,
        cameraFacing: String? = nil,
        cameraId: String? = nil,
        cameraAspectRatio: String? = nil,
        cameraFps: Int? = nil,
        cameraTorch: Bool = false,
        control: Bool = true
    ) async throws {
        guard !running else { return }
        setStatus(cameraFacing == nil ? "正在连接视频通道…" : "正在连接手机相机…")

        guard let jar = Bundle.main.url(forResource: "scrcpy-server", withExtension: "jar") else {
            throw VideoError.missingServer
        }
        let push = try await adb.run(["push", jar.path, remoteJar], serial: serial, timeout: 30)
        guard push.succeeded else { throw VideoError.message(push.messages.trimmed) }

        let scid = Int.random(in: 1...0x7FFF_FFFF)
        let hexScid = String(scid, radix: 16)
        let socketName = String(format: "scrcpy_%08x", scid)
        port = try Self.reservePort()
        _ = try? await adb.run(["forward", "--remove", "tcp:\(port)"], serial: serial, timeout: 8)
        let forward = try await adb.run(
            ["forward", "tcp:\(port)", "localabstract:\(socketName)"],
            serial: serial,
            timeout: 10
        )
        guard forward.succeeded else { throw VideoError.message(forward.messages.trimmed) }

        var options = [
            "video=true", "audio=false", "control=\(control ? "true" : "false")",
            "video_codec=h264", "video_bit_rate=\(bitrate)",
            "send_device_meta=false", "send_frame_meta=false", "send_stream_meta=false",
            "send_dummy_byte=true", "tunnel_forward=true",
            "scid=\(hexScid)", "cleanup=false", "log_level=info"
        ]
        if let maxSize {
            options.append("max_size=\(maxSize)")
        }
        if let maxFps, maxFps > 0 {
            options.append("max_fps=\(maxFps)")
        }
        if let cameraFacing {
            options.append("video_source=camera")
            if let cameraId, !cameraId.isEmpty {
                options.append("camera_id=\(cameraId)")
            }
            options.append("camera_facing=\(cameraFacing)")
            if let cameraAspectRatio, !cameraAspectRatio.isEmpty {
                options.append("camera_ar=\(cameraAspectRatio)")
            }
            if let cameraFps {
                options.append("camera_fps=\(cameraFps)")
            }
            if cameraTorch {
                options.append("camera_torch=true")
            }
        }
        let command = "CLASSPATH=\(remoteJar) app_process / com.genymobile.scrcpy.Server 5.0.1 "
            + options.joined(separator: " ")
        stream = try adb.stream(
            arguments: ["shell", command],
            serial: serial,
            onData: { [weak self] data in
                guard let text = String(data: data, encoding: .utf8) else { return }
                DispatchQueue.main.async { self?.setStatus(text.trimmed.isEmpty ? "视频服务运行中" : text.trimmed) }
            },
            onExit: { [weak self] code in
                DispatchQueue.main.async { self?.serverExited(code) }
            }
        )

        // Over Wi-Fi, the server can need substantially longer than the
        // first few hundred milliseconds to initialise. ADB's forward
        // listener accepts the TCP connection even before the server's
        // abstract socket exists, so a successful connect is not proof that
        // the video socket is ready. Retry the connect + dummy-byte read as
        // one operation until the server actually writes its first byte.
        guard let videoFD = connectToVideoWithDummy() else {
            AppLog.write("video connect failed port=\(port) scid=\(hexScid) stderr=\((stream?.stderrText ?? "").suffix(1200))")
            throw VideoError.connectFailed
        }

        // The control socket is the second connection accepted by the server.
        var openedControlFD: Int32?
        if control {
            for _ in 0..<30 {
                if let fd = Self.connect(port: port) {
                    openedControlFD = fd
                    break
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard let fd = openedControlFD else {
                close(videoFD)
                throw VideoError.connectFailed
            }
            self.controlFD = fd
        } else {
            self.controlFD = -1
        }

        self.videoFD = videoFD
        running = true
        setStatus(cameraFacing == nil ? "视频已连接" : "相机已连接")
        AppLog.write("video start serial=\(serial) port=\(port) scid=\(hexScid) source=\(cameraFacing == nil ? "display" : "camera") max=\(maxSize.map(String.init) ?? "native") control=\(control)")

        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            self?.readVideoLoop(videoFD)
        }
        if let fd = openedControlFD {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                self?.readControlLoop(fd)
            }
        }
    }

    func stop() {
        running = false
        if videoFD >= 0 {
            shutdown(videoFD, SHUT_RDWR)
            close(videoFD)
            videoFD = -1
        }
        if controlFD >= 0 {
            shutdown(controlFD, SHUT_RDWR)
            close(controlFD)
            controlFD = -1
        }
        stream?.stop()
        stream = nil
        if port > 0 {
            let stalePort = port
            port = 0
            Task { [adb, serial] in
                _ = try? await adb.run(["forward", "--remove", "tcp:\(stalePort)"], serial: serial, timeout: 8)
            }
        }
    }

    @discardableResult
    func setDisplayPowerMode(off: Bool) -> Bool {
        guard running, controlFD >= 0 else { return false }
        // scrcpy control message 10: 0 = OFF, 1 = NORMAL.
        return write(Data([10, off ? 0 : 1]), to: controlFD)
    }

    @discardableResult
    func rotate() -> Bool {
        guard running, controlFD >= 0 else { return false }
        return write(Data([11]), to: controlFD)
    }

    private func readVideoLoop(_ fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count <= 0 { break }
            onData?(Data(buffer[0..<count]))
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.running else { return }
            AppLog.write("video read ended stderr=\((self.stream?.stderrText ?? "").suffix(300))")
            self.onStatus?("视频通道已断开")
            self.stop()
            self.onExit?(0)
        }
    }

    private func readControlLoop(_ fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 32 * 1024)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count <= 0 { break }
            // Control messages from the device are not needed here; the
            // clipboard channel has its own reader.
        }
    }

    private func serverExited(_ code: Int32) {
        AppLog.write("video server exit code=\(code) running=\(running) stderr=\((stream?.stderrText ?? "").suffix(1200))")
        guard running else { return }
        onStatus?("视频服务已退出（\(code)）")
        stop()
        onExit?(code)
    }

    private func write(_ data: Data, to fd: Int32) -> Bool {
        writeLock.lock()
        defer { writeLock.unlock() }
        var offset = 0
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            while offset < data.count {
                let written = Darwin.write(fd, base.advanced(by: offset), data.count - offset)
                if written <= 0 { return false }
                offset += written
            }
            return true
        }
    }

    private func connectToVideoWithDummy() -> Int32? {
        for _ in 0..<100 {
            if let fd = Self.connect(port: port) {
                var dummy: UInt8 = 0
                var timeout = timeval(tv_sec: 0, tv_usec: 250_000)
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                let received = read(fd, &dummy, 1)
                if received == 1 {
                    var noTimeout = timeval(tv_sec: 0, tv_usec: 0)
                    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &noTimeout, socklen_t(MemoryLayout<timeval>.size))
                    return fd
                }
                close(fd)
            }
            usleep(100_000)
        }
        return nil
    }

    private func setStatus(_ text: String) {
        onStatus?(text)
    }

    private static func reservePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw VideoError.connectFailed }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        guard withUnsafePointer(to: &address, { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }) == 0 else { throw VideoError.connectFailed }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        guard withUnsafeMutablePointer(to: &address, { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }) == 0 else { throw VideoError.connectFailed }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    private static func connect(port: Int) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 {
            close(fd)
            return nil
        }
        return fd
    }
}

private enum VideoError: LocalizedError {
    case missingServer
    case connectFailed
    case message(String)

    var errorDescription: String? {
        switch self {
        case .missingServer: return "应用包内缺少视频服务端"
        case .connectFailed: return "无法连接视频通道"
        case .message(let text): return text.isEmpty ? "视频服务启动失败" : text
        }
    }
}
