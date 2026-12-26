import Foundation
import AppKit
import CoreImage
import CoreVideo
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

@MainActor
final class CameraStore: ObservableObject {
    let serial: String
    private let settings: SettingsStore
    private let video: ScrcpyVideo
    private let decoder = H264StreamDecoder()

    @Published private(set) var isRunning = false
    @Published private(set) var isStarting = false
    @Published var facing: CameraFacing = .back
    @Published private(set) var resolution: CGSize = .zero
    @Published private(set) var lastCaptureURL: URL?
    @Published private(set) var isCapturing = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    weak var preview: CameraPreviewView?
    #if DEBUG
    @Published var previewStill: NSImage?
    #endif
    private var latestPixelBuffer: CVPixelBuffer?
    private var generation = 0
    private var statusTask: Task<Void, Never>?

    init(serial: String, settings: SettingsStore) {
        self.serial = serial
        self.settings = settings
        self.video = ScrcpyVideo(serial: serial)
        configureCallbacks()
    }

    private func configureCallbacks() {
        video.onData = { [weak self] data in
            self?.decoder.append(data)
        }
        video.onExit = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isRunning else { return }
                self.isRunning = false
                self.isStarting = false
                self.latestPixelBuffer = nil
                self.preview?.clear()
                self.flashError("相机流已断开，请重试")
            }
        }
        decoder.onFrame = { [weak self] buffer, size in
            DispatchQueue.main.async {
                guard let self, self.isRunning else { return }
                self.latestPixelBuffer = buffer
                if self.resolution != size { self.resolution = size }
                self.preview?.display(buffer, size: size)
            }
        }
        decoder.onError = { [weak self] message in
            DispatchQueue.main.async {
                self?.flashError(message)
            }
        }
    }

    func attachPreview(_ view: CameraPreviewView) {
        preview = view
        if let latestPixelBuffer {
            view.display(latestPixelBuffer, size: resolution)
        }
    }

    func detachPreview(_ view: CameraPreviewView) {
        if preview === view { preview = nil }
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
            try await video.start(
                maxSize: 1280,
                bitrate: 8_000_000,
                cameraFacing: facing.rawValue,
                cameraFps: 30,
                cameraTorch: false,
                control: false
            )
            guard token == generation else { return }
            isRunning = true
            isStarting = false
            flashStatus("相机已开启 · \(facing.shortTitle)")
            AppLog.write("camera start serial=\(serial) facing=\(facing.rawValue)")
        } catch {
            guard token == generation else { return }
            isRunning = false
            isStarting = false
            video.stop()
            decoder.reset()
            flashError("无法打开手机相机：\(error.localizedDescription)")
            AppLog.write("camera start failed: \(error.localizedDescription)")
        }
    }

    func stop() {
        generation += 1
        video.stop()
        decoder.reset()
        isRunning = false
        isStarting = false
        latestPixelBuffer = nil
        resolution = .zero
        preview?.clear()
        statusMessage = nil
    }

    func switchFacing(_ newFacing: CameraFacing) async {
        guard newFacing != facing else { return }
        let wasActive = isRunning || isStarting
        facing = newFacing
        if wasActive {
            stop()
            try? await Task.sleep(nanoseconds: 180_000_000)
            await start()
        }
    }

    func capture() {
        guard !isCapturing else { return }
        guard let pixelBuffer = latestPixelBuffer else {
            flashError("相机画面还没有准备好，请稍等片刻")
            return
        }
        isCapturing = true
        defer { isCapturing = false }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let context = CIContext()
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else {
            flashError("无法生成照片")
            return
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            flashError("无法编码照片")
            return
        }
        let folder = settings.ensureDownloadFolder()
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

    func revealLastCapture() {
        guard let lastCaptureURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([lastCaptureURL])
    }

    #if DEBUG
    func loadPreview() {
        isRunning = true
        isStarting = false
        facing = .back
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
            if let ctx = CGContext(
                data: base,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: colorSpace,
                bitmapInfo: info
            ) {
                let colors = [
                    CGColor(red: 0.05, green: 0.24, blue: 0.34, alpha: 1),
                    CGColor(red: 0.15, green: 0.55, blue: 0.55, alpha: 1),
                    CGColor(red: 0.94, green: 0.55, blue: 0.32, alpha: 1)
                ] as CFArray
                if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 0.55, 1]) {
                    ctx.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: 0, y: CGFloat(height)),
                        end: CGPoint(x: CGFloat(width), y: 0),
                        options: []
                    )
                }
                ctx.setFillColor(CGColor(red: 1, green: 0.86, blue: 0.58, alpha: 0.82))
                ctx.fillEllipse(in: CGRect(x: 910, y: 410, width: 170, height: 170))
                ctx.setFillColor(CGColor(red: 0.03, green: 0.10, blue: 0.14, alpha: 0.78))
                let hill = CGMutablePath()
                hill.move(to: CGPoint(x: 0, y: 0))
                hill.addLine(to: CGPoint(x: 300, y: 300))
                hill.addLine(to: CGPoint(x: 560, y: 130))
                hill.addLine(to: CGPoint(x: 840, y: 360))
                hill.addLine(to: CGPoint(x: 1080, y: 190))
                hill.addLine(to: CGPoint(x: 1280, y: 330))
                hill.addLine(to: CGPoint(x: 1280, y: 0))
                hill.closeSubpath()
                ctx.addPath(hill)
                ctx.fillPath()
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        latestPixelBuffer = buffer
        let ciImage = CIImage(cvPixelBuffer: buffer)
        if let cgImage = CIContext().createCGImage(ciImage, from: ciImage.extent) {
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
