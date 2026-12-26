import SwiftUI
import AppKit

struct ControlCenterView: View {
    @ObservedObject var store: ControlCenterStore
    @EnvironmentObject private var model: AppModel

    private let quickColumns = [GridItem(.adaptive(minimum: 160, maximum: 280), spacing: 12)]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .background(Color.clear)
        .onAppear {
            store.startAutoRefresh()
        }
        .onDisappear {
            store.stopAutoRefresh()
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("控制中心")
                    .font(Theme.font(size: 24, weight: .bold, design: .rounded))
                Text("\(model.device?.displayName ?? "设备") · 快捷控制、媒体播放与系统通知")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if store.isRefreshing {
                ProgressView().controlSize(.small)
            }
            Button {
                Task { await store.refreshAll() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(store.isBusy)

            Button {
                Task { await store.openNotificationShade() }
            } label: {
                Label("打开通知栏", systemImage: "bell.badge")
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .disabled(store.isBusy)
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var content: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    quickControls
                    slidersCard
                    mediaCard
                    notificationsCard
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, 28)
            }

            if !store.isLoaded && store.isRefreshing {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在读取手机状态…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(22)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
            }

            if let message = store.statusMessage ?? store.errorMessage {
                VStack {
                    Spacer()
                    ToastBanner(text: message, color: store.errorMessage == nil ? Theme.accent : Theme.danger)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 18)
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Quick controls

    private var quickControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "快捷控制", subtitle: "直接操作手机，无需解锁手机逐项点击")
            LazyVGrid(columns: quickColumns, spacing: 12) {
                QuickControlCard(
                    title: "勿扰模式",
                    subtitle: store.dndEnabled ? "已开启" : "已关闭",
                    icon: "moon.fill",
                    tint: Color(red: 0.39, green: 0.40, blue: 0.86),
                    isActive: store.dndEnabled,
                    isBusy: store.activeAction == "dnd" || store.isRefreshing,
                    action: { Task { await store.setDND(!store.dndEnabled) } }
                )
                QuickControlCard(
                    title: "手电筒",
                    subtitle: store.flashlightOn ? "已打开" : "已关闭",
                    icon: store.flashlightOn ? "flashlight.on.fill" : "flashlight.off.fill",
                    tint: Theme.warning,
                    isActive: store.flashlightOn,
                    isBusy: store.activeAction == "flashlight" || store.isRefreshing,
                    action: { Task { await store.toggleFlashlight() } }
                )
                QuickControlCard(
                    title: "找手机",
                    subtitle: "唤醒并振动提醒",
                    icon: "iphone.radiowaves.left.and.right",
                    tint: Color(red: 0.85, green: 0.35, blue: 0.55),
                    isActive: false,
                    isBusy: store.activeAction == "find",
                    action: { Task { await store.findPhone() } }
                )
                RingerControlCard(store: store)
            }
        }
    }

    private var slidersCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "亮度与音量", subtitle: "拖动结束后立即应用到手机")
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "sun.max.fill")
                            .font(Theme.font(size: 13))
                            .foregroundStyle(Theme.warning)
                            .frame(width: 18)
                        Text("屏幕亮度")
                            .font(.callout.weight(.medium))
                        Spacer()
                        Text("\(Int(store.brightnessPercent.rounded()))%")
                            .font(Theme.font(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $store.brightnessPercent, in: 0...100) { editing in
                        if !editing {
                            let target = store.brightnessPercent
                            Task { await store.setBrightness(target) }
                        }
                    }
                    .tint(Theme.accent)
                    .disabled(store.isRefreshing || store.activeAction != nil)
                    Text("手动调节亮度会关闭手机的自动亮度")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Divider().opacity(0.6)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: store.mediaVolume <= 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(Theme.font(size: 13))
                            .foregroundStyle(Theme.accentDeep)
                            .frame(width: 18)
                        Text("媒体音量")
                            .font(.callout.weight(.medium))
                        Spacer()
                        if store.volumeAvailable {
                            Text("\(Int(store.mediaVolume.rounded())) / \(Int(store.mediaVolumeMaximum.rounded()))")
                                .font(Theme.font(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        } else {
                            Text("暂不可用")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Slider(
                        value: $store.mediaVolume,
                        in: 0...max(1, store.mediaVolumeMaximum),
                        step: 1
                    ) { editing in
                        if !editing {
                            let target = store.mediaVolume
                            Task { await store.setMediaVolume(target) }
                        }
                    }
                    .tint(Theme.accent)
                    .disabled(!store.volumeAvailable || store.isRefreshing || store.activeAction != nil)
                }
            }
            .card(padding: 16)
        }
    }

    // MARK: - Media

    private var mediaCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "媒体播放", subtitle: "手机上正在播放的内容")
            Group {
                if let now = store.nowPlaying {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Theme.accentDeep.opacity(0.95), Theme.accent.opacity(0.85)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            Image(systemName: now.isPlaying ? "waveform" : "music.note")
                                .font(Theme.font(size: 24, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .frame(width: 58, height: 58)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(now.title)
                                .font(Theme.font(size: 15, weight: .semibold))
                                .lineLimit(1)
                            Text(now.subtitle)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(now.isPlaying ? Theme.accent : Color.secondary.opacity(0.5))
                                    .frame(width: 6, height: 6)
                                Text(now.isPlaying ? "正在播放" : "已暂停")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer(minLength: 12)

                        HStack(spacing: 8) {
                            MediaGlyphButton(icon: "backward.fill", help: "上一首") {
                                Task { await store.mediaPrevious() }
                            }
                            MediaGlyphButton(
                                icon: now.isPlaying ? "pause.fill" : "play.fill",
                                help: now.isPlaying ? "暂停" : "播放",
                                prominent: true
                            ) {
                                Task { await store.mediaPlayPause() }
                            }
                            MediaGlyphButton(icon: "forward.fill", help: "下一首") {
                                Task { await store.mediaNext() }
                            }
                        }
                        .disabled(store.activeAction != nil)
                    }
                    .card(padding: 16)
                } else {
                    HStack(spacing: 12) {
                        IconBubble(icon: "music.note", tint: .secondary, size: 42)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("没有正在播放的媒体")
                                .font(.callout.weight(.medium))
                            Text("在手机上打开音乐或视频后，这里会显示播放信息")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .card(padding: 16)
                }
            }
        }
    }

    // MARK: - Notifications

    private var notificationsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader(title: "通知", subtitle: "\(store.notifications.count) 条当前通知")
                Spacer()
                Button {
                    Task { await store.refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("刷新控制中心")
                .disabled(store.isBusy)
            }

            Group {
                if store.notifications.isEmpty {
                    HStack(spacing: 12) {
                        IconBubble(icon: "bell.slash", tint: .secondary, size: 40)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("暂时没有通知")
                                .font(.callout.weight(.medium))
                            Text("手机收到新通知后，点一下刷新即可查看")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(16)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(store.notifications.enumerated()), id: \.element.id) { index, item in
                            NotificationRow(item: item)
                            if index < store.notifications.count - 1 {
                                Divider()
                                    .padding(.leading, 62)
                                    .opacity(0.55)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
    }
}

private struct QuickControlCard: View {
    let title: String
    let subtitle: String
    let icon: String
    var tint: Color = Theme.accent
    var isActive = false
    var isBusy = false
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tint.opacity(isActive ? 0.24 : 0.13))
                    Image(systemName: icon)
                        .font(Theme.font(size: 17, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.font(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isBusy {
                    ProgressView().controlSize(.small)
                } else if isActive {
                    Image(systemName: "checkmark.circle.fill")
                        .font(Theme.font(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(
                        isActive
                            ? tint.opacity(0.10)
                            : Color(nsColor: .controlBackgroundColor).opacity(hover.isHovered ? 0.96 : 1)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(
                        isActive ? tint.opacity(0.45) : Color.primary.opacity(hover.isHovered ? 0.15 : 0.07),
                        lineWidth: 1
                    )
            )
            .scaleEffect(hover.isHovered && !isBusy ? 1.008 : 1)
            .animation(.easeOut(duration: 0.14), value: hover.isHovered)
            .opacity(isBusy ? 0.72 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .onHover { hover.isHovered = $0 }
    }
}

private struct RingerControlCard: View {
    @ObservedObject var store: ControlCenterStore

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.blue.opacity(0.13))
                    Image(systemName: store.ringerMode.icon)
                        .font(Theme.font(size: 15, weight: .semibold))
                        .foregroundStyle(Color.blue)
                }
                .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text("铃声模式")
                        .font(Theme.font(size: 13.5, weight: .semibold))
                    Text(store.ringerMode.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            Picker(
                "铃声模式",
                selection: Binding(
                    get: { store.ringerMode },
                    set: { mode in
                        guard mode != store.ringerMode else { return }
                        Task { await store.setRinger(mode) }
                    }
                )
            ) {
                ForEach(RingerMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .disabled(store.isBusy)
        }
        .padding(13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}

private struct MediaGlyphButton: View {
    let icon: String
    let help: String
    var prominent = false
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(Theme.font(size: prominent ? 15 : 12, weight: .semibold))
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .frame(width: prominent ? 38 : 32, height: prominent ? 38 : 32)
                .background(
                    Circle().fill(
                        prominent
                            ? AnyShapeStyle(LinearGradient(colors: [Theme.accentDeep, Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                            : AnyShapeStyle(Color.primary.opacity(hover.isHovered ? 0.11 : 0.06))
                    )
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover.isHovered = $0 }
    }
}

private struct NotificationRow: View {
    let item: PhoneNotification
    @StateObject private var hover = HoverState()

    private var tint: Color {
        let palette: [Color] = [
            Theme.accent, Theme.accentDeep, Color.blue, Color.indigo,
            Color.orange, Color.pink, Color.purple, Color.teal
        ]
        let scalarSum = item.package.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[abs(scalarSum) % palette.count]
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(tint.opacity(0.15))
                Text(String(item.appName.prefix(1)))
                    .font(Theme.font(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(Theme.font(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if item.isOngoing {
                        Text("常驻")
                            .font(Theme.font(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                    Spacer(minLength: 8)
                    Text(item.timeText)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                if !item.message.isEmpty {
                    Text(item.message)
                        .font(.callout)
                        .foregroundStyle(.primary.opacity(0.86))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(item.appName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(Color.primary.opacity(hover.isHovered ? 0.035 : 0))
        .contentShape(Rectangle())
        .onHover { hover.isHovered = $0 }
        .contextMenu {
            Button("复制标题") { copy(item.title) }
            if !item.message.isEmpty {
                Button("复制内容") { copy(item.message) }
            }
            Button("复制全部") {
                copy(item.message.isEmpty ? item.title : "\(item.title)\n\(item.message)")
            }
        }
        .help(item.package)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
