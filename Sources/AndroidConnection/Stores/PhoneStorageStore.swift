import Foundation
import AppKit

@MainActor
final class PhoneStorageStore: ObservableObject {
    let serial: String
    @Published private(set) var isMounted = false
    @Published private(set) var isBusy = false
    @Published private(set) var mountPath = ""
    @Published private(set) var serverURL = ""
    @Published private(set) var isServerRunning = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private var server: PhoneStorageServer?
    private var statusTask: Task<Void, Never>?

    init(serial: String) {
        self.serial = serial
    }

    var buttonTitle: String {
        if isServerRunning { return "断开手机存储" }
        return "在 Finder 中显示手机存储"
    }

    func toggleMount() async {
        if isServerRunning {
            await unmount()
        } else {
            await mount()
        }
    }

    func mount() async {
        guard !isBusy, !isServerRunning else { return }
        isBusy = true
        errorMessage = nil
        statusMessage = "正在准备手机存储…"
        defer { isBusy = false }

        let listener = PhoneStorageServer(serial: serial)
        guard let port = listener.start() else {
            errorMessage = "无法启动本机存储桥接服务"
            return
        }
        server = listener
        isServerRunning = true
        serverURL = "http://127.0.0.1:\(port)/"
        let url = serverURL

        let result = await Task.detached(priority: .userInitiated) { () -> (Int32, String) in
            Self.runProcess(
                "/usr/bin/osascript",
                ["-e", "tell application \"Finder\" to mount volume \"\(url)\""]
            )
        }.value

        let output = result.1.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedPath = output.hasPrefix("/Volumes/") ? output : ""
        if result.0 == 0, resolvedPath.isEmpty {
            let mounts = await Task.detached(priority: .userInitiated) { () -> (Int32, String) in
                Self.runProcess("/sbin/mount", [])
            }.value.1
            for line in mounts.split(separator: "\n") where line.contains(url) {
                if let onRange = line.range(of: " on "),
                   let parenRange = line.range(of: " (", range: onRange.upperBound..<line.endIndex) {
                    resolvedPath = String(line[onRange.upperBound..<parenRange.lowerBound])
                    break
                }
            }
            if resolvedPath.isEmpty, FileManager.default.fileExists(atPath: "/Volumes/127.0.0.1") {
                resolvedPath = "/Volumes/127.0.0.1"
            }
        }
        if result.0 == 0, !resolvedPath.isEmpty {
            mountPath = resolvedPath
            isMounted = true
            flash("已挂载到 Finder：\(resolvedPath)")
            AppLog.write("phone storage mounted path=\(resolvedPath) url=\(url)")
        } else {
            // Finder's WebDAV client is not available or refused the volume;
            // fall back to the built-in HTML directory browser.
            if let browserURL = URL(string: url) {
                NSWorkspace.shared.open(browserURL)
            }
            flash("Finder 挂载未成功，已打开本机浏览器查看手机存储")
            AppLog.write("phone storage mount failed status=\(result.0) out=\(output.prefix(200))")
        }
    }

    func unmount() async {
        if isMounted, !mountPath.isEmpty {
            let path = mountPath
            _ = await Task.detached(priority: .userInitiated) { () -> (Int32, String) in
                Self.runProcess("/usr/sbin/diskutil", ["unmount", path])
            }.value
        }
        server?.stop()
        server = nil
        isServerRunning = false
        isMounted = false
        mountPath = ""
        serverURL = ""
        flash("已断开手机存储")
    }

    func stop() {
        server?.stop()
        server = nil
        isServerRunning = false
        isMounted = false
        mountPath = ""
        serverURL = ""
    }

    private func flash(_ text: String) {
        statusTask?.cancel()
        errorMessage = nil
        statusMessage = text
        statusTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, !Task.isCancelled, self.statusMessage == text else { return }
            self.statusMessage = nil
        }
    }

    nonisolated private static func runProcess(_ executable: String, _ arguments: [String]) -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        let deadline = Date().addingTimeInterval(25)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            return (-2, "操作超时")
        }
        let out = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let err = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (process.terminationStatus, out.isEmpty ? err : out)
    }
}
