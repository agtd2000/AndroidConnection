import SwiftUI
import AppKit

/// Drives `adb pair --qr`. adb renders its QR payload as Unicode half blocks;
/// the view model reconstructs that module matrix into a crisp NSImage while
/// the same adb process waits for the phone to scan it.
@MainActor
final class QRPairingViewModel: ObservableObject {
    @Published private(set) var qrImage: NSImage?
    @Published private(set) var status = "正在生成二维码…"
    @Published private(set) var isRunning = false
    @Published private(set) var didPair = false

    var onPaired: ((String) -> Void)?

    func updateStatus(_ text: String) { status = text }

    private var process: Process?
    private var output = Data()
    private var stopped = false
    private static weak var activeSession: QRPairingViewModel?

    func start() {
        stop(clearCallback: false)
        Self.activeSession = self
        stopped = false
        output = Data()
        qrImage = nil
        didPair = false
        status = "正在生成二维码…"
        guard let executable = ADB.shared.executableURL else {
            status = "找不到 adb，可执行文件缺失"
            return
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = ["pair", "--qr"]
        process.environment = ADB.environment()
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            DispatchQueue.main.async { self?.ingest(data) }
        }
        process.terminationHandler = { [weak self] finished in
            DispatchQueue.main.async {
                self?.processFinished(status: finished.terminationStatus)
            }
        }
        self.process = process
        do {
            try process.run()
            isRunning = true
            AppLog.write("qr pair process started")
        } catch {
            status = "无法启动 adb 配对：\(error.localizedDescription)"
            isRunning = false
            self.process = nil
        }
    }

    func stop(clearCallback: Bool = true) {
        stopped = true
        if let process {
            process.terminationHandler = nil
            process.standardOutput = nil
            process.standardError = nil
            process.terminate()
        }
        process = nil
        isRunning = false
        if clearCallback { onPaired = nil }
        if Self.activeSession === self { Self.activeSession = nil }
    }

    /// Dismissing the parent sheet can bypass the child sheet's onDisappear
    /// in some SwiftUI presentation paths; this keeps `adb pair --qr` from
    /// becoming an orphan process.
    static func stopActive() {
        activeSession?.stop()
        activeSession = nil
    }

    private func ingest(_ data: Data) {
        guard !stopped else { return }
        output.append(data)
        let text = String(decoding: output, as: UTF8.self)
        let clean = Self.strippingANSI(text)
        if qrImage == nil, clean.contains("Waiting for device to scan QR code") || clean.contains("Waiting for device to scan") {
            if let matrix = Self.matrix(from: clean) {
                qrImage = Self.image(from: matrix)
                status = "等待手机扫描二维码…"
                AppLog.write("qr matrix ready \(matrix.first?.count ?? 0)x\(matrix.count)")
            }
        }
        if clean.contains("Timed out waiting for QR code scan") {
            status = "二维码已超时，请点击“重新生成”"
        }
    }

    private func processFinished(status code: Int32) {
        guard !stopped else { return }
        isRunning = false
        let text = Self.strippingANSI(String(decoding: output, as: UTF8.self))
        let lower = text.lowercased()
        if lower.contains("successfully paired") || lower.contains("paired to ") {
            didPair = true
            status = "配对成功，正在连接无线调试…"
            AppLog.write("qr pair success")
            let callback = onPaired
            onPaired = nil
            callback?(text)
        } else if lower.contains("timed out") {
            status = "二维码已超时，请点击“重新生成”"
            AppLog.write("qr pair timeout")
        } else if code != 0 {
            let detail = text.trimmed.isEmpty ? "退出码 \(code)" : text.trimmed
            status = "配对失败：\(detail.suffix(180))"
            AppLog.write("qr pair failed code=\(code) output=\(detail.suffix(220))")
        } else {
            status = "配对进程已结束，请重试"
        }
    }

    private static func strippingANSI(_ value: String) -> String {
        value.replacingOccurrences(
            of: "\u{001B}\\[[0-9;]*m",
            with: "",
            options: .regularExpression
        )
    }

    /// Each terminal cell holds two vertical modules. A white pixel is drawn
    /// with a block character; black is the terminal background. Rebuild the
    /// square matrix and let Canvas/NSImage draw it without font distortion.
    private static func matrix(from text: String) -> [[Bool]]? {
        let lines = text.components(separatedBy: .newlines)
        let qrLines = lines.filter { line in
            line.contains("█") || line.contains("▀") || line.contains("▄")
        }
        guard let width = qrLines.map(\.count).max(), width >= 21 else { return nil }
        var pixels: [[Bool]] = []
        for line in qrLines {
            let chars = Array(line.padding(toLength: width, withPad: " ", startingAt: 0))
            var top: [Bool] = []
            var bottom: [Bool] = []
            top.reserveCapacity(width)
            bottom.reserveCapacity(width)
            for char in chars {
                switch char {
                case "█": top.append(true); bottom.append(true)
                case "▀": top.append(true); bottom.append(false)
                case "▄": top.append(false); bottom.append(true)
                default: top.append(false); bottom.append(false)
                }
            }
            pixels.append(top)
            pixels.append(bottom)
        }
        guard pixels.count >= width else { return nil }
        return Array(pixels.prefix(width))
    }

    private static func image(from matrix: [[Bool]]) -> NSImage? {
        let modules = matrix.count
        guard modules > 0, matrix.allSatisfy({ $0.count == modules }) else { return nil }
        let scale = 10
        let size = modules * scale
        guard let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setShouldAntialias(false)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.setFillColor(NSColor.black.cgColor)
        for (row, line) in matrix.enumerated() {
            for (column, white) in line.enumerated() where !white {
                context.fill(CGRect(
                    x: column * scale,
                    y: (modules - row - 1) * scale,
                    width: scale,
                    height: scale
                ))
            }
        }
        guard let image = context.makeImage() else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: size, height: size))
    }
}

struct QRPairingView: View {
    @EnvironmentObject private var devices: DeviceStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm = QRPairingViewModel()

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(spacing: 14) {
                    instructions
                    qrCard
                    Text(vm.status)
                        .font(.caption)
                        .foregroundStyle(vm.didPair ? Theme.accent : .secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                    HStack(spacing: 10) {
                        Button("重新生成") { vm.start() }
                            .buttonStyle(SecondaryButtonStyle())
                            .disabled(vm.isRunning && vm.qrImage != nil)
                        Spacer()
                        Button("关闭") {
                            vm.stop()
                            dismiss()
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                }
                .padding(22)
            }
        }
        .frame(width: 430, height: 590)
        .onAppear {
            devices.beginQRCodePairing()
            vm.start()
            // `start()` resets the previous session, so install the success
            // callback after it begins.
            vm.onPaired = { report in
                Task {
                    let result = await devices.connectAfterQRCodePairing(pairingReport: report)
                    vm.updateStatus(result)
                    devices.endQRCodePairing()
                }
            }
        }
        .onDisappear {
            vm.onPaired = nil
            vm.stop()
            devices.endQRCodePairing()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "qrcode")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Theme.accent.opacity(0.12)))
            VStack(alignment: .leading, spacing: 1) {
                Text("二维码配对")
                    .font(.headline)
                Text("无需数据线，用手机扫描二维码")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                vm.stop()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("手机上操作")
                .font(.callout.weight(.semibold))
            Text("设置 → 开发者选项 → 无线调试 → 使用二维码配对设备，然后扫描下方二维码。手机和 Mac 需要连接同一 Wi-Fi。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("配对成功后会自动连接；如果手机锁屏，请先解锁再重试。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accent.opacity(0.07)))
    }

    private var qrCard: some View {
        VStack(spacing: 8) {
            if let image = vm.qrImage {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 300, height: 300)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white))
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在生成二维码…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(width: 300, height: 300)
            }
            Text("二维码包含本次配对凭据，关闭窗口后失效")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}
