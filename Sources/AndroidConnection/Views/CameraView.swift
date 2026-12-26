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
                VStack(spacing: 14) {
                    previewStage
                        .frame(height: max(260, proxy.size.height - 156))
                    controls
                    note
                }
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 14)
            }
        }
        .background(Color.clear)
        .onAppear {
            Task { await store.loadCameras() }
        }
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
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                Text("\(model.device?.displayName ?? "设备") · 手机相机实时取景与拍照（应用内）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if store.isStarting {
                ProgressView().controlSize(.small)
            }
            cameraSelector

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

    @ViewBuilder
    private var cameraSelector: some View {
        if !store.cameras.isEmpty {
            Menu {
                ForEach(store.cameras) { camera in
                    Button {
                        Task { await store.selectCamera(camera) }
                    } label: {
                        if camera.id == store.selectedCameraID {
                            Label(camera.title, systemImage: "checkmark")
                        } else {
                            Text(camera.title)
                        }
                    }
                }
                Divider()
                Button {
                    Task { await store.loadCameras() }
                } label: {
                    Label("重新扫描摄像头", systemImage: "arrow.clockwise")
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: store.selectedCamera?.facing == .front ? "person.crop.square.fill" : "camera.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text(store.selectedCamera?.title ?? "选择摄像头")
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(store.isStarting)
            .help("手机上报的摄像头列表（后置 \(store.cameras.filter { $0.facing == .back }.count) 个，前置 \(store.cameras.filter { $0.facing == .front }.count) 个）")
        } else {
            HStack(spacing: 6) {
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
                .disabled(store.isStarting)

                Button {
                    Task { await store.loadCameras() }
                } label: {
                    if store.isLoadingCameras {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(store.isLoadingCameras || store.isRunning || store.isStarting)
                .help("扫描手机摄像头")
            }
        }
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

            #if DEBUG
            if let still = store.previewStill {
                Image(nsImage: still)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(2)
            } else {
                CameraPreviewRepresentable(store: store)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(2)
            }
            #else
            CameraPreviewRepresentable(store: store)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(2)
            #endif

            if !store.isRunning {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Theme.accent.opacity(0.16))
                        Image(systemName: store.isStarting ? "camera.fill" : "camera.viewfinder")
                            .font(.system(size: 30, weight: .medium))
                            .foregroundStyle(Theme.accent)
                    }
                    .frame(width: 78, height: 78)
                    Text(store.isStarting ? "正在打开手机相机…" : "手机相机未开启")
                        .font(.system(size: 15, weight: .semibold))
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
                                .fill(Color.green)
                                .frame(width: 7, height: 7)
                            Text(store.selectedCamera?.shortTitle ?? store.facing.title)
                            if store.resolution != .zero {
                                Text("·")
                                Text("\(Int(store.resolution.width))×\(Int(store.resolution.height))")
                            }
                        }
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.86))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(.black.opacity(0.38)))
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

    private var controls: some View {
        HStack(spacing: 14) {
            Button {
                store.capture()
            } label: {
                HStack(spacing: 8) {
                    if store.isCapturing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "camera.shutter.button.fill")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    Text(store.isCapturing ? "保存中…" : "拍照")
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .background(
                    Capsule().fill(
                        LinearGradient(colors: [Theme.accentDeep, Theme.accent], startPoint: .leading, endPoint: .trailing)
                    )
                )
                .opacity(store.isRunning && store.resolution != .zero ? 1 : 0.45)
            }
            .buttonStyle(.plain)
            .disabled(!store.isRunning || store.resolution == .zero || store.isCapturing)
            .help("保存当前相机画面为 PNG 到下载文件夹")

            if let url = store.lastCaptureURL {
                HStack(spacing: 8) {
                    if let image = NSImage(contentsOf: url) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("最近拍摄")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(url.lastPathComponent)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Button("显示") {
                        store.revealLastCapture()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .controlSize(.small)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                )
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("照片保存到下载文件夹")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("PNG · 当前取景画面")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var note: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text("应用内相机使用 scrcpy 相机流预览与拍照，支持切换手机上报的多个后置 / 前置摄像头；相机开启期间会临时延长手机自动锁屏，停止后恢复。若要把手机注册为 Zoom / 腾讯会议等应用可选的系统虚拟摄像头，需要 Apple 签名的 CoreMediaIO 系统扩展；当前 ad-hoc 签名构建无法安装该扩展。")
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
        }
    }
}

final class CameraPreviewView: NSView {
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

    func display(_ pixelBuffer: CVPixelBuffer, size: CGSize) {
        layer?.contents = pixelBuffer
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    func clear() {
        layer?.contents = nil
    }
}

