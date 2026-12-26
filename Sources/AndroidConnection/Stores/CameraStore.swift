import Foundation
import AppKit
import CoreImage
import CoreVideo
import AVFoundation
import SwiftUI

enum CameraFacing: String, CaseIterable, Identifiable {
    case back
    case front

    var id: String { rawValue }

    var title: String {
        switch self {
        case .back: return "后置摄像头"
        case .front: return "前置摄像头"
        }
    }

    var shortTitle: String {
        switch self {
        case .back: return "后置"
        case .front: return "前置"
        }
    }

    var icon: String {
        switch self {
        case .back: return "camera.fill"
        case .front: return "person.crop.square.fill"
        }
    }
}

struct ScrcpyCameraInfo: Identifiable, Hashable {
    let id: String
    let facing: CameraFacing
    let maxWidth: Int
    let maxHeight: Int
    let fps: String

    var title: String { "\(facing == .back ? "后置" : "前置") \(id) · \(maxWidth)×\(maxHeight)" }
}

@MainActor
final class CameraStore: ObservableObject {
    let serial: String
    private let settings: SettingsStore
    private let video: ScrcpyVideo
    private let decoder = H264StreamDecoder()
    private let ciContext = CIContext()

    @Published var facing: CameraFacing = .back
    @Published private(set) var resolutionSetting: CameraResolution
    @Published private(set) var mirrored: Bool
    @Published private(set) var torchOn: Bool
    @Published private(set) var isRunning = false
    @Published private(set) var isStarting = false
    @Published private(set) var resolution: CGSize = .zero
    @Published private(set) var lastCaptureURL: URL?
    @Published private(set) var lastVideoURL: URL?
    @Published private(set) var isCapturing = false
    @Published private(set) var isRecording = false
    @Published private(set) var recordingDuration: TimeInterval = 0
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    weak var preview: CameraPreviewView?
    #if DEBUG
    @Published var previewStill: NSImage?
    #endif

    private var latestPixelBuffer: CVPixelBuffer?
    private var generation = 0
    private var statusTask: Task<Void, Never>?
    private var recordingTimer: Task<Void, Never>?
    private var assetWriter: AVAssetWriter?
    private var writerInput: AVAssetWriterInput?
    private var pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var recordingStart: CMTime?
    private var recordingURL: URL?
    private var recordingSize = CGSize.zero
    private var recordingMirrored = false

    init(serial: String, settings: SettingsStore) {
        self.serial = serial
        self.settings = settings
        self.video = ScrcpyVideo(serial: serial)
        self.resolutionSetting = settings.cameraResolution
        self.mirrored = settings.cameraMirror
        self.torchOn = settings.cameraTorch
        configureCallbacks()
    }

    var effectiveTorchOn: Bool { torchOn && facing == .back }
    var photoFolderHint: String { URL(fileURLWithPath: settings.photoSaveFolder, isDirectory: true).lastPathComponent }
    var videoFolderHint: String { URL(fileURLWithPath: settings.videoSaveFolder, isDirectory: true).lastPathComponent }

    private func configureCallbacks() {
        video.onData = { [weak self] data in
            self?.decoder.append(data)
        }
        video.onExit = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isRunning else { return }
                if self.isRecording { Task { await self.stopRecording() } }
                self.isRunning = false
                self.isStarting = false
                self.latestPixelBuffer = nil
                self.preview?.clear()
                Task { await DeviceAwakeController.shared.restore() }
                self.flashError("相机流已断开，请确认手机已解锁且相机未被其他应用占用")
            }
        }
        decoder.onFrame = { [weak self] buffer, size in
            DispatchQueue.main.async {
                guard let self, self.isRunning else { return }
                self.latestPixelBuffer = buffer
                if self.resolution != size { self.resolution = size }
                self.preview?.display(buffer, size: size)
                if self.isRecording { self.appendRecordingFrame(buffer) }
            }
        }
        decoder.onError = { [weak self] message in
            DispatchQueue.main.async { self?.flashError(message) }
        }
    }

    func attachPreview(_ view: CameraPreviewView) {
        preview = view
        view.setMirrored(mirrored)
        if let latestPixelBuffer {
            view.display(latestPixelBuffer, size: resolution)
        }
    }

    func setMirrored(_ enabled: Bool) {
        mirrored = enabled
        settings.cameraMirror = enabled
        preview?.setMirrored(enabled)
    }

    func setResolution(_ newValue: CameraResolution) async {
        guard newValue != resolutionSetting else { return }
        let wasActive = isRunning || isStarting
        resolutionSetting = newValue
        settings.cameraResolution = newValue
        if wasActive { await restart() }
    }

    func setTorch(_ enabled: Bool) async {
        guard facing == .back else { return }
        guard enabled != torchOn else { return }
        torchOn = enabled
        settings.cameraTorch = enabled
        if isRunning || isStarting { await restart() }
    }

    func switchFacing(_ newFacing: CameraFacing) async {
        guard newFacing != facing else { return }
        let wasActive = isRunning || isStarting
        facing = newFacing
        if wasActive { await restart() }
    }

    private func restart() async {
        stop(restoreAwake: false)
        try? await Task.sleep(nanoseconds: 220_000_000)
        await start()
    }

    func start() async {
        guard !isRunning, !isStarting else { return }
        generation += 1
        let token = generation
        isStarting = true
        errorMessage = nil
        statusMessage = "正在打开手机相机…"
        decoder.reset()
        latestPixelBuffer = nil
        preview?.clear()
        resolution = .zero
        do {
            _ = try? await ADB.shared.shell("input keyevent KEYCODE_WAKEUP", serial: serial, timeout: 8)
            try? await Task.sleep(nanoseconds: 250_000_000)
            if await isPhoneLocked() == true {
                isStarting = false
                await DeviceAwakeController.shared.restore()
                flashError("请先解锁手机，再开启相机")
                return
            }
            await DeviceAwakeController.shared.activate(serial: serial)
            let bitrate = resolutionSetting == .p4k ? 20_000_000 : (resolutionSetting == .p1080 ? 10_000_000 : 6_000_000)
            try await video.start(
                maxSize: resolutionSetting.maxSize,
                bitrate: bitrate,
                cameraFacing: facing.rawValue,
                cameraAspectRatio: "16:9",
                cameraFps: 30,
                cameraTorch: effectiveTorchOn,
                control: false
            )
            guard token == generation else { return }
            isRunning = true
            isStarting = false
            flashStatus("相机已开启 · \(facing.shortTitle) · \(resolutionSetting.title)")
            AppLog.write("camera start serial=\(serial) facing=\(facing.rawValue) resolution=\(resolutionSetting.title) mirrored=\(mirrored) torch=\(effectiveTorchOn)")
        } catch {
            guard token == generation else { return }
            isRunning = false
            isStarting = false
            video.stop()
            decoder.reset()
            await DeviceAwakeController.shared.restore()
            flashError("无法打开手机相机：\(error.localizedDescription)")
            AppLog.write("camera start failed: \(error.localizedDescription)")
        }
    }

    private func isPhoneLocked() async -> Bool? {
        guard let result = try? await ADB.shared.shell(
            "dumpsys window | grep -m1 mDreamingLockscreen=; dumpsys power | grep -m1 mWakefulness=",
            serial: serial,
            timeout: 10
        ), result.succeeded else { return nil }
        if result.output.contains("mDreamingLockscreen=true") { return true }
        if result.output.contains("mWakefulness=Dozing") || result.output.contains("mWakefulness=Asleep") { return true }
        return false
    }

    func stop(restoreAwake: Bool = true) {
        if isRecording {
            Task { await stopRecording() }
        }
        generation += 1
        video.stop()
        decoder.reset()
        isRunning = false
        isStarting = false
        latestPixelBuffer = nil
        resolution = .zero
        preview?.clear()
        statusMessage = nil
        if restoreAwake {
            Task { await DeviceAwakeController.shared.restore() }
        }
    }

    // MARK: - Photo

    func capture() {
        guard !isCapturing else { return }
        guard let pixelBuffer = latestPixelBuffer else {
            flashError("相机画面还没有准备好，请稍等片刻")
            return
        }
        isCapturing = true
        defer { isCapturing = false }
        guard let cgImage = renderCGImage(from: pixelBuffer, mirrored: mirrored) else {
            flashError("无法生成照片")
            return
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            flashError("无法编码照片")
            return
        }
        let folder = settings.url(for: settings.photoSaveFolder)
        let url = folder.appendingPathComponent(Formatters.timestampedName(prefix: "camera", ext: "png"))
        do {
            try data.write(to: url, options: .atomic)
            lastCaptureURL = url
            flashStatus("已保存照片：\(url.lastPathComponent)")
            AppLog.write("camera capture saved=\(url.path) size=\(data.count)")
        } catch {
            flashError("保存照片失败：\(error.localizedDescription)")
        }
    }

    private func renderCGImage(from buffer: CVPixelBuffer, mirrored: Bool) -> CGImage? {
        var image = CIImage(cvPixelBuffer: buffer)
        if mirrored {
            image = image.transformed(by: CGAffineTransform(translationX: image.extent.width, y: 0).scaledBy(x: -1, y: 1))
        }
        return ciContext.createCGImage(image, from: CGRect(origin: .zero, size: image.extent.size))
    }

    func revealLastCapture() {
        guard let lastCaptureURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([lastCaptureURL])
    }

    func revealLastVideo() {
        guard let lastVideoURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([lastVideoURL])
    }

    // MARK: - Video recording

    func toggleRecording() async {
        if isRecording {
            await stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        guard isRunning, !isRecording, resolution.width > 0, resolution.height > 0 else {
            flashError("相机画面还没有准备好，无法开始录像")
            return
        }
        let size = CGSize(width: Int(resolution.width), height: Int(resolution.height))
        let folder = settings.url(for: settings.videoSaveFolder)
        let url = folder.appendingPathComponent(Formatters.timestampedName(prefix: "camera-video", ext: "mp4"))
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
            flashError("无法创建录像文件")
            return
        }
        let bitrate = resolutionSetting == .p4k ? 24_000_000 : (resolutionSetting == .p1080 ? 12_000_000 : 6_000_000)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: 30
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height)
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)
        guard writer.canAdd(input) else {
            flashError("无法初始化录像编码器")
            return
        }
        writer.add(input)
        guard writer.startWriting() else {
            flashError("无法开始录像：\(writer.error?.localizedDescription ?? "未知错误")")
            return
        }
        let start = CMClockGetTime(CMClockGetHostTimeClock())
        writer.startSession(atSourceTime: start)
        assetWriter = writer
        writerInput = input
        pixelAdaptor = adaptor
        recordingStart = start
        recordingURL = url
        recordingSize = size
        recordingMirrored = mirrored
        recordingDuration = 0
        isRecording = true
        flashStatus("开始录像")
        AppLog.write("camera record start=\(url.path) size=\(Int(size.width))x\(Int(size.height)) mirrored=\(mirrored)")
        recordingTimer?.cancel()
        recordingTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, self.isRecording, let start = self.recordingStart else { return }
                let now = CMClockGetTime(CMClockGetHostTimeClock())
                self.recordingDuration = max(0, CMTimeGetSeconds(CMTimeSubtract(now, start)))
            }
        }
    }

    private func appendRecordingFrame(_ buffer: CVPixelBuffer) {
        guard isRecording,
              let input = writerInput,
              input.isReadyForMoreMediaData,
              let adaptor = pixelAdaptor,
              let pool = adaptor.pixelBufferPool,
              let start = recordingStart,
              recordingSize.width > 0 else { return }
        var output: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == kCVReturnSuccess,
              let output else { return }
        var image = CIImage(cvPixelBuffer: buffer)
        if recordingMirrored {
            image = image.transformed(by: CGAffineTransform(translationX: image.extent.width, y: 0).scaledBy(x: -1, y: 1))
        }
        ciContext.render(
            image,
            to: output,
            bounds: CGRect(origin: .zero, size: recordingSize),
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        let presentation = CMTimeSubtract(now, start)
        adaptor.append(output, withPresentationTime: presentation)
    }

    func stopRecording() async {
        guard isRecording else { return }
        isRecording = false
        recordingTimer?.cancel()
        recordingTimer = nil
        writerInput?.markAsFinished()
        let writer = assetWriter
        let url = recordingURL
        assetWriter = nil
        writerInput = nil
        pixelAdaptor = nil
        recordingStart = nil
        recordingURL = nil
        if let writer {
            if writer.status == .writing {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    writer.finishWriting { continuation.resume() }
                }
            }
            if writer.status == .completed, let url {
                lastVideoURL = url
                flashStatus("录像已保存：\(url.lastPathComponent)")
                AppLog.write("camera record saved=\(url.path) duration=\(String(format: "%.1f", recordingDuration))s")
            } else {
                flashError("录像保存失败：\(writer.error?.localizedDescription ?? "未知错误")")
                AppLog.write("camera record failed status=\(writer.status.rawValue) error=\(writer.error?.localizedDescription ?? "nil")")
            }
        }
        recordingDuration = 0
    }

    #if DEBUG
    func loadPreview() {
        isRunning = true
        isStarting = false
        facing = .back
        resolutionSetting = .p1080
        resolution = CGSize(width: 1280, height: 720)
        let width = 1280, height = 720
        var buffer: CVPixelBuffer?
        let attrs = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs, &buffer) == kCVReturnSuccess,
              let buffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            if let ctx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: colorSpace, bitmapInfo: info) {
                let colors = [CGColor(red: 0.05, green: 0.24, blue: 0.34, alpha: 1),
                              CGColor(red: 0.15, green: 0.55, blue: 0.55, alpha: 1),
                              CGColor(red: 0.94, green: 0.55, blue: 0.32, alpha: 1)] as CFArray
                if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 0.55, 1]) {
                    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(height)),
                                           end: CGPoint(x: CGFloat(width), y: 0), options: [])
                }
                ctx.setFillColor(CGColor(red: 1, green: 0.86, blue: 0.58, alpha: 0.82))
                ctx.fillEllipse(in: CGRect(x: 910, y: 410, width: 170, height: 170))
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        latestPixelBuffer = buffer
        let ciImage = CIImage(cvPixelBuffer: buffer)
        if let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) {
            previewStill = NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
        }
        preview?.display(buffer, size: resolution)
    }
    #endif

    private func flashStatus(_ text: String) {
        statusTask?.cancel()
        errorMessage = nil
        statusMessage = text
        statusTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.statusMessage == text { self.statusMessage = nil }
        }
    }

    private func flashError(_ text: String) {
        statusTask?.cancel()
        statusMessage = nil
        errorMessage = text
        let shown = text
        statusTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.errorMessage == shown { self.errorMessage = nil }
        }
    }
}
