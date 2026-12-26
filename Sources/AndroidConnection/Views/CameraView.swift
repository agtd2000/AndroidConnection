import SwiftUI
import AppKit
import CoreVideo

struct CameraView: View {
    @ObservedObject var store: CameraStore
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            GeometryReader { proxy in
                VStack(spacing: 12) {
                    previewStage
                        .frame(height: max(260, proxy.size.height - 162))
                    controls
                    note
                }
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .padding(.bottom, 12)
            }
        }
        .background(Color.clear)
        .overlay(alignment: .bottom) {
            if let message = store.statusMessage ?? store.errorMessage {
                ToastBanner(text: message, color: store.errorMessage == nil ? Theme.accent : Theme.danger)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                    .allowsHitTesting(false)
            }
        }
        .onDisappear {
            store.stop()
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("相机")
                    .font(Theme.font(size: 24, weight: .bold, design: .rounded))
                Text("\(model.device?.displayName ?? "设备") · 手机相机取景、拍照与录像")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if store.isStarting {
                ProgressView().controlSize(.small)
            }
            Picker(
                "摄像头",
                selection: Binding(
                    get: { store.facing },
                    set: { newValue in
                        guard newValue != store.facing else { return }
                        Task { await store.switchFacing(newValue) }
                    }
                )
            ) {
                ForEach(CameraFacing.allCases) { facing in
                    Text(facing.shortTitle).tag(facing)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 124)
            .disabled(store.isStarting || store.isRecording)

            Button {
                if store.isRunning || store.isStarting {
                    store.stop()
                } else {
                    Task { await store.start() }
                }
            } label: {
                Label(store.isRunning || store.isStarting ? "关闭相机" : "开启相机",
                      systemImage: store.isRunning || store.isStarting ? "stop.fill" : "camera.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(store.isRunning || store.isStarting ? Theme.danger : Theme.accent)
            .disabled(store.isStarting)
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var previewStage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.black.opacity(0.96), Color(red: 0.06, green: 0.07, blue: 0.09)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            CameraPreviewRepresentable(store: store)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(2)

            if !store.isRunning {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Theme.accent.opacity(0.16))
                        Image(systemName: store.isStarting ? "camera.fill" : "camera.viewfinder")
                            .font(Theme.font(size: 30, weight: .medium))
                            .foregroundStyle(Theme.accent)
                    }
                    .frame(width: 78, height: 78)
                    Text(store.isStarting ? "正在打开手机相机…" : "手机相机未开启")
                        .font(Theme.font(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                    Text(store.isStarting ? "首次连接需要推送相机服务，请稍候" : "点击右上角「开启相机」，把手机镜头作为 Mac 上的取景画面")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                    if !store.isStarting {
                        Button {
                            Task { await store.start() }
                        } label: {
                            Label("开启相机", systemImage: "camera.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                    }
                }
                .padding(20)
            } else if store.resolution == .zero {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("正在等待相机画面…")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.8))
                }
                .padding(18)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if store.isRunning {
                VStack {
                    HStack {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(store.isRecording ? Color.red : Color.green)
                                .frame(width: 7, height: 7)
                            Text(store.facing.shortTitle)
                            if store.resolution != .zero {
                                Text("·")
                                Text("\(Int(store.resolution.width))×\(Int(store.resolution.height))")
                            }
                            if store.mirrored {
                                Image(systemName: "arrow.left.and.right")
                                    .font(Theme.font(size: 9, weight: .bold))
                            }
                            if store.effectiveTorchOn {
                                Image(systemName: "flashlight.on.fill")
                                    .font(Theme.font(size: 9, weight: .bold))
                                    .foregroundStyle(.yellow)
                            }
                        }
                        .font(Theme.font(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.86))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(.black.opacity(0.38)))

                        if store.isRecording {
                            HStack(spacing: 6) {
                                Circle().fill(Color.red).frame(width: 7, height: 7)
                                Text("REC \(formattedDuration(store.recordingDuration))")
                                    .font(Theme.font(size: 11, weight: .bold, design: .monospaced))
                                Image(systemName: store.recordingIncludesAudio ? "mic.fill" : "mic.slash.fill")
                                    .font(Theme.font(size: 9, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.red.opacity(0.72)))
                        }
                        Spacer()
                    }
                    Spacer()
                }
                .padding(14)
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private func formattedDuration(_ value: TimeInterval) -> String {
        let total = Int(value)
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button {
                store.capture()
            } label: {
                HStack(spacing: 7) {
                    if store.isCapturing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "camera.shutter.button.fill")
                            .font(Theme.font(size: 15, weight: .semibold))
                    }
                    Text(store.isCapturing ? "保存中…" : "拍照")
                        .font(Theme.font(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(
                    Capsule().fill(
                        LinearGradient(colors: [Theme.accentDeep, Theme.accent], startPoint: .leading, endPoint: .trailing)
                    )
                )
                .opacity(store.isRunning && store.resolution != .zero ? 1 : 0.45)
            }
            .buttonStyle(.plain)
            .disabled(!store.isRunning || store.resolution == .zero || store.isCapturing)
            .help("保存当前画面为 PNG 到「\(store.photoFolderHint)」")

            Button {
                Task { await store.toggleRecording() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: store.isRecording ? "stop.fill" : "record.circle")
                        .font(Theme.font(size: 14, weight: .semibold))
                    Text(store.isRecording ? "停止录像" : "录像")
                        .font(Theme.font(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(
                    Capsule().fill(store.isRecording ? Color.red : Color.red.opacity(0.72))
                )
                .opacity(store.isRunning && store.resolution != .zero ? 1 : 0.45)
            }
            .buttonStyle(.plain)
            .disabled(!store.isRunning || store.resolution == .zero)
            .help(store.isRecording ? "停止并保存 MP4 录像" : "录制 MP4 视频（\(model.settings.cameraRecordAudio ? "含手机麦克风声音" : "仅画面")）到「\(store.videoFolderHint)」")

            Divider().frame(height: 22)

            Button {
                store.setMirrored(!store.mirrored)
            } label: {
                Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                    .font(Theme.font(size: 13, weight: .semibold))
                    .foregroundStyle(store.mirrored ? Color.white : Color.secondary)
                    .frame(width: 32, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(store.mirrored ? Theme.accent : Color.primary.opacity(0.055))
                    )
            }
            .buttonStyle(.plain)
            .disabled(store.isRecording)
            .help(store.mirrored ? "关闭镜像" : "开启镜像")

            Button {
                store.rotateCounterClockwise()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "rotate.left")
                        .font(Theme.font(size: 13, weight: .semibold))
                    Text("\(store.rotationDegrees)°")
                        .font(Theme.font(size: 10.5, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(store.rotationDegrees == 0 ? Color.secondary : Color.white)
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(store.rotationDegrees == 0 ? Color.primary.opacity(0.055) : Theme.accent)
                )
            }
            .buttonStyle(.plain)
            .disabled(store.isRecording)
            .help("逆时针旋转画面 90°（可多次点击：0° / 90° / 180° / 270°）")

            Menu {
                ForEach(CameraResolution.allCases) { resolution in
                    Button {
                        Task { await store.setResolution(resolution) }
                    } label: {
                        if resolution == store.resolutionSetting {
                            Label("\(resolution.title) · \(resolution.detail)", systemImage: "checkmark")
                        } else {
                            Text("\(resolution.title) · \(resolution.detail)")
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "rectangle.dashed")
                        .font(Theme.font(size: 11, weight: .semibold))
                    Text(store.resolutionSetting.title)
                        .font(Theme.font(size: 12.5, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(Theme.font(size: 8, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.55))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(store.isStarting || store.isRecording)
            .help("选择相机分辨率（720P / 1080P / 4K）")

            Button {
                Task { await store.setTorch(!store.torchOn) }
            } label: {
                Image(systemName: store.torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                    .font(Theme.font(size: 13, weight: .semibold))
                    .foregroundStyle(store.torchOn ? Color.yellow : Color.secondary)
                    .frame(width: 32, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(store.torchOn ? Color.yellow.opacity(0.18) : Color.primary.opacity(0.055))
                    )
            }
            .buttonStyle(.plain)
            .disabled(store.facing != .back || store.isStarting || store.isRecording)
            .help(store.facing == .back ? (store.torchOn ? "关闭后置闪光灯" : "开启后置闪光灯（手电筒常亮）") : "前置摄像头不支持闪光灯")

            Button {
                model.settings.cameraRecordAudio.toggle()
            } label: {
                Image(systemName: model.settings.cameraRecordAudio ? "mic.fill" : "mic.slash.fill")
                    .font(Theme.font(size: 13, weight: .semibold))
                    .foregroundStyle(model.settings.cameraRecordAudio ? Theme.accent : Color.secondary)
                    .frame(width: 32, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(model.settings.cameraRecordAudio ? Theme.accent.opacity(0.16) : Color.primary.opacity(0.055))
                    )
            }
            .buttonStyle(.plain)
            .disabled(store.isRecording || store.isStarting)
            .help(model.settings.cameraRecordAudio ? "录像时同时录制手机麦克风声音（点击关闭）" : "录像时不录音（点击开启手机麦克风声音）")

            Spacer(minLength: 4)

            if let url = store.lastCaptureURL {
                Button {
                    store.revealLastCapture()
                } label: {
                    Label("最近照片", systemImage: "photo")
                        .font(.caption)
                }
                .buttonStyle(SecondaryButtonStyle())
                .controlSize(.small)
                .help(url.path)
            }
            if let url = store.lastVideoURL {
                Button {
                    store.revealLastVideo()
                } label: {
                    Label("最近录像", systemImage: "video")
                        .font(.caption)
                }
                .buttonStyle(SecondaryButtonStyle())
                .controlSize(.small)
                .help(url.path)
            }
        }
    }

    private var note: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(Theme.font(size: 11))
                .foregroundStyle(.secondary)
            Text("相机使用 scrcpy 相机流预览、拍照与录像（PNG / MP4）；支持前置/后置、720P / 1080P / 4K、镜像、逆时针 90° 多次旋转（预览、照片与录像保持一致）、后置闪光灯、录像时可选是否同时录制手机麦克风声音，以及自定义照片和录像保存位置。录像中不能旋转、切换摄像头或分辨率。相机开启期间会临时延长手机自动锁屏，停止后恢复。系统级虚拟摄像头需 Apple 签名的 CoreMediaIO 扩展，当前 ad-hoc 签名构建无法安装。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }
}

struct CameraPreviewRepresentable: NSViewRepresentable {
    @ObservedObject var store: CameraStore

    func makeNSView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        store.attachPreview(view)
        return view
    }

    func updateNSView(_ nsView: CameraPreviewView, context: Context) {
        if store.preview !== nsView {
            store.attachPreview(nsView)
        } else {
            nsView.setMirrored(store.mirrored)
        }
    }
}

final class CameraPreviewView: NSView {
    private var mirrored = false
    private var quarterTurns = 0
    private var contentSize = CGSize.zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.contentsGravity = .resizeAspect
        layer?.magnificationFilter = .linear
        layer?.minificationFilter = .linear
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        updateLayerGeometry()
    }

    func display(_ pixelBuffer: CVPixelBuffer, size: CGSize) {
        contentSize = size
        layer?.contents = pixelBuffer
        layer?.backgroundColor = NSColor.clear.cgColor
        updateLayerGeometry()
    }

    func setMirrored(_ mirrored: Bool) {
        self.mirrored = mirrored
        updateLayerGeometry()
    }

    func setQuarterTurnsCCW(_ turns: Int) {
        quarterTurns = ((turns % 4) + 4) % 4
        updateLayerGeometry()
    }

    func clear() {
        layer?.contents = nil
    }

    private func updateLayerGeometry() {
        guard let layer, bounds.width > 0, bounds.height > 0 else { return }
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        layer.bounds = CGRect(origin: .zero, size: bounds.size)

        let odd = quarterTurns % 2 == 1
        var fitScale: CGFloat = 1
        if odd {
            if contentSize.width > 0, contentSize.height > 0 {
                let baseScale = min(bounds.width / contentSize.width, bounds.height / contentSize.height)
                let displayed = CGSize(width: contentSize.width * baseScale, height: contentSize.height * baseScale)
                fitScale = min(bounds.width / max(1, displayed.height), bounds.height / max(1, displayed.width))
            } else {
                fitScale = min(bounds.width / max(1, bounds.height), bounds.height / max(1, bounds.width))
            }
        }
        var transform = CATransform3DMakeRotation(CGFloat(quarterTurns) * .pi / 2, 0, 0, 1)
        transform = CATransform3DScale(transform, fitScale, fitScale, 1)
        if mirrored {
            transform = CATransform3DConcat(CATransform3DMakeScale(-1, 1, 1), transform)
        }
        layer.transform = transform
    }
}
