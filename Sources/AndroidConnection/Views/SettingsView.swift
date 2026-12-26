import SwiftUI
import AppKit

enum AppInfo {
    static let name = "AndroidConnection"
    static let version = "1.2.39"
    static let build = "1"
    static let scrcpyServerVersion = "5.0.1"
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        SettingsContent(settings: model.settings, devices: model.devices)
    }
}

@MainActor
final class KeyboardMappingUIState: ObservableObject {
    @Published var recording: MirrorKeyAction?
    @Published var message: String?
    private var monitor: Any?

    func startRecording(_ action: MirrorKeyAction, onChord: @escaping (KeyChord) -> Void) {
        stopRecording()
        recording = action
        message = "请按下要绑定的组合键（支持 ⌘ / ⌥ / ⌃ / ⇧）"
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let chord = KeyChord(
                keyCode: event.keyCode,
                modifiers: flags.rawValue,
                label: Self.keyLabel(for: event)
            )
            onChord(chord)
            self.stopRecording()
            return nil
        }
    }

    func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        recording = nil
    }

    private static func keyLabel(for event: NSEvent) -> String {
        switch event.keyCode {
        case 36: return "↩"
        case 48: return "⇥"
        case 49: return "Space"
        case 51: return "⌫"
        case 53: return "Esc"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 72: return "音量+"
        case 73: return "音量-"
        case 74: return "静音"
        default:
            let text = event.charactersIgnoringModifiers?.uppercased() ?? ""
            return text.isEmpty ? "键码 \(event.keyCode)" : text
        }
    }
}

struct KeyboardMappingEditor: View {
    @ObservedObject var settings: SettingsStore
    @StateObject private var ui = KeyboardMappingUIState()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "键盘映射", subtitle: "投屏时用 Mac 键盘操控手机")
            Text("点击“录制”后按下组合键即可绑定。绑定只在投屏画面获得焦点时生效；方向键、回车、退格等未绑定按键仍按默认方式输入。")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            SettingToggle(title: "方向键在 App 内模拟滑动", isOn: $settings.arrowKeysSwipeInApps)
                .help("桌面使用方向键导航；第三方 App 通常不响应方向键，开启后自动改为上/下/左/右滑动")
            Text("开启后，检测到当前不是桌面时，上下左右键会改为发送滑动；桌面仍使用方向键移动焦点。自定义键盘映射优先于该行为。")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            ForEach(MirrorKeyAction.allCases) { action in
                HStack(spacing: 10) {
                    Image(systemName: action.icon)
                        .font(Theme.font(size: 12, weight: .medium))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(action.title)
                            .font(.callout.weight(.medium))
                        Text(action.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(settings.keyboardMapping.chord(for: action)?.display ?? "未设置")
                        .font(Theme.font(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button(ui.recording == action ? "请按键…" : "录制") {
                        ui.startRecording(action) { chord in
                            var mapping = settings.keyboardMapping
                            mapping.set(chord, for: action)
                            settings.keyboardMapping = mapping
                            ui.message = "已绑定 \(action.title) → \(chord.display)"
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .controlSize(.small)
                }
                .padding(.vertical, 2)
            }

            HStack(spacing: 10) {
                Button("全部恢复默认") {
                    settings.keyboardMapping.resetAll()
                    ui.message = "已恢复默认键位"
                }
                .buttonStyle(SecondaryButtonStyle())
                if let message = ui.message {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(Theme.accent)
                }
                Spacer()
            }
            .padding(.top, 2)
        }
        .font(.callout)
        .card()
        .onDisappear { ui.stopRecording() }
    }
}

enum SettingsCategory: String, CaseIterable, Identifiable {
    case appearance
    case mirror
    case input
    case files
    case connection
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: return "外观"
        case .mirror: return "投屏与画质"
        case .input: return "键盘与鼠标"
        case .files: return "文件与剪贴板"
        case .connection: return "连接与诊断"
        case .about: return "关于"
        }
    }

    var subtitle: String {
        switch self {
        case .appearance: return "主题配色、浅色 / 深色与界面预览"
        case .mirror: return "画质、帧率、码率、手机麦克风与熄屏策略"
        case .input: return "投屏键盘映射、鼠标按键与滚轮"
        case .files: return "下载目录、隐藏文件与剪贴板同步"
        case .connection: return "ADB 端口、无线设备与运行时诊断"
        case .about: return "应用信息与版本"
        }
    }

    var icon: String {
        switch self {
        case .appearance: return "paintpalette.fill"
        case .mirror: return "rectangle.on.rectangle"
        case .input: return "keyboard.fill"
        case .files: return "folder.fill"
        case .connection: return "antenna.radiowaves.left.and.right"
        case .about: return "info.circle.fill"
        }
    }
}

@MainActor
final class SettingsNavigationState: ObservableObject {
    @Published var category: SettingsCategory = .appearance
}

struct SettingsContent: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var devices: DeviceStore

    @StateObject private var vm = SettingsViewModel()
    @StateObject private var nav = SettingsNavigationState()

    var body: some View {
        HStack(spacing: 0) {
            settingsRail
            Divider().opacity(0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    categoryContent
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 20)
                .frame(maxWidth: 920, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color.clear)
        .task {
            await vm.loadDiagnostics()
        }
        .onChange(of: settings.adbPort) { port in
            Task {
                try? await ADB.shared.restartServer()
                await devices.refresh()
                await vm.loadDiagnostics()
                vm.banner = "ADB 端口已切换到 \(port)"
            }
        }
        .confirmationDialog("重启 ADB 服务？", isPresented: $vm.confirmReset, titleVisibility: .visible) {
            Button("重启", role: .destructive) {
                Task {
                    try? await ADB.shared.restartServer()
                    await vm.loadDiagnostics()
                    await devices.refresh()
                    vm.banner = "ADB 服务已重启"
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会断开当前所有 ADB 连接并自动重连。")
        }
    }

    private var settingsRail: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(colors: [Theme.accentDeep, Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "gearshape.fill")
                        .font(Theme.font(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text("设置")
                        .font(Theme.font(size: 14, weight: .bold))
                    Text("个性化与连接")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 14)

            ForEach(SettingsCategory.allCases) { category in
                SettingsCategoryRow(
                    category: category,
                    isSelected: nav.category == category
                ) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        nav.category = category
                    }
                }
            }

            Spacer(minLength: 12)

            if let banner = vm.banner {
                StatusPill(text: banner, color: Theme.accent, icon: "checkmark.circle.fill")
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
            }
            Text("AndroidConnection \(AppInfo.version)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 6)
        }
        .padding(.horizontal, 12)
        .padding(.top, 20)
        .padding(.bottom, 14)
        .frame(width: 204, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            LinearGradient(
                colors: [Theme.accent.opacity(0.07), Color.clear],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    @ViewBuilder
    private var categoryContent: some View {
        switch nav.category {
        case .appearance:
            appearanceSection
        case .mirror:
            mirrorSection
        case .input:
            VStack(alignment: .leading, spacing: 16) {
                keyboardSection
                mouseSection
            }
        case .files:
            VStack(alignment: .leading, spacing: 16) {
                fileSection
                clipboardSection
            }
        case .connection:
            VStack(alignment: .leading, spacing: 16) {
                connectionSection
                wirelessSection
                diagnosticSection
            }
        case .about:
            aboutSection
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("设置")
                    .font(Theme.font(size: 24, weight: .bold, design: .rounded))
                Text(nav.category.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "外观模式", subtitle: "跟随系统，或固定为浅色 / 深色")
                HStack(spacing: 10) {
                    ForEach(AppearanceMode.allCases) { mode in
                        AppearanceModeButton(
                            mode: mode,
                            isSelected: settings.appearanceMode == mode
                        ) {
                            settings.appearanceMode = mode
                        }
                    }
                }
            }
            .card()

            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "主题配色", subtitle: "选择强调色与背景氛围，立即应用到整个应用")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 166, maximum: 230), spacing: 12)], spacing: 12) {
                    ForEach(AppTheme.allCases) { theme in
                        ThemeOptionCard(
                            theme: theme,
                            isSelected: settings.appTheme == theme
                        ) {
                            settings.appTheme = theme
                        }
                    }
                }
                Text("主题会改变侧边栏选中态、按钮、图标与背景渐变；界面偏好保存在本机。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .card()

            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "界面缩放与文字", subtitle: "整体界面比例、字号与字体")
                SegmentedChoiceBar(
                    options: UIScale.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                    selection: $settings.uiScale
                )
                SegmentedChoiceBar(
                    options: TextSizeOption.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                    selection: $settings.textSize
                )
                SegmentedChoiceBar(
                    options: FontChoice.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                    selection: $settings.fontChoice
                )
                if settings.fontChoice == .custom {
                    Menu {
                        ForEach(ThemeRuntime.cjkFontFamilies(), id: \.self) { family in
                            Button {
                                settings.customFontName = family
                            } label: {
                                if family == settings.customFontName {
                                    Label(family, systemImage: "checkmark")
                                } else {
                                    Text(family)
                                }
                            }
                        }
                    } label: {
                        HStack {
                            Image(systemName: "textformat")
                            Text("字体：\(settings.customFontName)")
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(Theme.font(size: 9))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.055)))
                    }
                    .menuStyle(.borderlessButton)
                }
                Text("界面缩放支持 60% / 80% / 100% / 110% / 125% / 150%；文字大小独立于界面缩放；字体列表会过滤不支持中文的系统字体族。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .card()

            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "启动与窗口", subtitle: "登录时启动、关闭窗口行为与菜单栏图标")
                SettingToggle(title: "登录 macOS 时自动启动", isOn: $settings.launchAtLogin)
                ThemePicker(
                    title: "关闭主窗口时",
                    options: WindowCloseBehavior.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                    selection: $settings.closeWindowBehavior
                )
                SettingToggle(title: "在菜单栏显示图标", isOn: $settings.showMenuBarIcon)
                Text("「保留在菜单栏」时关闭窗口不会退出应用，可从菜单栏图标或 Dock 图标重新打开主窗口；隐藏菜单栏图标后仍可从 Dock 重新打开。登录启动使用系统 SMAppService 注册当前应用。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .card()

            ThemeShowcaseCard(theme: settings.appTheme)
        }
    }

    private var mirrorSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "投屏", subtitle: "基于硬件解码的实时画面")

            ThemePicker(
                title: "画质",
                options: MirrorQuality.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                selection: $settings.quality
            )
            ThemePicker(
                title: "码率",
                options: [4, 8, 12, 16].map { ChoiceOption(value: $0, title: "\($0) Mbps") },
                selection: $settings.bitrateMbps
            )
            ThemePicker(
                title: "帧率",
                options: [30, 60, 90, 120].map { ChoiceOption(value: $0, title: "\($0) fps") },
                selection: $settings.mirrorFrameRate
            )
            SettingToggle(title: "转发手机播放声音到 Mac", isOn: $settings.audioForwarding)
            SettingToggle(title: "使用手机麦克风（应用内监听）", isOn: $settings.phoneMicrophoneEnabled)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("麦克风音量")
                    Spacer()
                    Text("\(Int(settings.micGainPercent))%")
                        .font(Theme.font(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                }
                ThemeSlider(value: $settings.micGainPercent, range: 50...300, step: 5)
                    .disabled(!settings.phoneMicrophoneEnabled)
            }
            Text("开启「使用手机麦克风」后，投屏音频通道改为采集手机麦克风并实时播放到 Mac，可调节 50%～300% 增益（默认 150%）。macOS 将音频输入切换为虚拟设备需要 Apple 签名的 CoreAudio 驱动，本应用不安装系统驱动，因此提供的是应用内监听；可在「音频 MIDI 设置」中把输出环回到需要的软件。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            SettingToggle(title: "投屏时关闭手机屏幕（关闭则保持常亮）", isOn: $settings.autoScreenOff)
            Text("开启后投屏 3 秒自动熄灭手机物理屏幕；关闭后不主动熄灭手机屏幕。打开投屏时会把手机自动锁屏临时延长到 5 分钟（300 秒），停止投屏或退出应用后恢复原值。两种状态都只影响手机屏幕，投屏画面、点击和键盘操作始终可用。优先通过 scrcpy 控制通道关闭显示电源，物理屏幕熄灭但 SurfaceFlinger 继续合成；若控制通道不可用，则回退到最低亮度。音频捕获需要 Android 13 或更高版本。画质与码率修改只重启画面，不会打断音频。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .font(.callout)
        .card()
    }

    private var keyboardSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "输入框发送方式", subtitle: "投屏输入栏中的回车键行为")
                SettingToggle(title: "按 Enter 直接发送，Shift + Enter 换行", isOn: $settings.enterToSend)
                Text("开启后，在投屏输入栏中按 Enter 立即发送文字与附件；Shift + Enter 插入换行。关闭后 Enter 与 Shift + Enter 都用于换行，需要点击发送按钮发送。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .card()
            KeyboardMappingEditor(settings: settings)
        }
    }

    private var mouseSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "鼠标映射", subtitle: "投屏画面中的按键与滚轮方向")

            HStack(spacing: 12) {
                ThemePicker(
                    title: "右键短按",
                    options: MouseButtonAction.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                    selection: $settings.mouseMapping.right
                )
                .frame(maxWidth: .infinity)
                ThemePicker(
                    title: "右键长按（暂不可用）",
                    options: MouseButtonAction.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                    selection: $settings.mouseMapping.rightLong
                )
                .frame(maxWidth: .infinity)
                .disabled(true)
                .help("投屏中长按与短按目前无法可靠区分，长按映射已停用")
            }
            HStack(spacing: 12) {
                ThemePicker(
                    title: "中键短按",
                    options: MouseButtonAction.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                    selection: $settings.mouseMapping.middle
                )
                .frame(maxWidth: .infinity)
                ThemePicker(
                    title: "中键长按（暂不可用）",
                    options: MouseButtonAction.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                    selection: $settings.mouseMapping.middleLong
                )
                .frame(maxWidth: .infinity)
                .disabled(true)
                .help("投屏中长按与短按目前无法可靠区分，长按映射已停用")
            }
            HStack(spacing: 12) {
                ThemePicker(
                    title: "第 4 键",
                    options: MouseButtonAction.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                    selection: $settings.mouseMapping.fourth
                )
                .frame(maxWidth: .infinity)
                ThemePicker(
                    title: "第 5 键",
                    options: MouseButtonAction.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                    selection: $settings.mouseMapping.fifth
                )
                .frame(maxWidth: .infinity)
            }
            ThemePicker(
                title: "滚轮方向",
                options: MouseScrollDirection.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                selection: $settings.scrollDirection
            )
            HStack {
                Text("滚轮滚动幅度")
                ThemeSlider(value: $settings.scrollStep, range: 0.05...0.40, step: 0.01)
                Text("\(Int(settings.scrollStep * 100))%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .trailing)
            }
            Text("每次滚轮触发的画面滚动距离；数值越小越细腻。左键点击和拖动仍用于手机触控；右键、中键、第 4/5 键只在投屏画面获得焦点时生效。由于投屏中长按与短按目前无法可靠区分，右键/中键长按映射已置灰停用，所有右键/中键按压均按短按处理；如需长按效果，可把短按映射设为“长按”。默认：右键短按返回、中键短按多任务、第 4 键返回、第 5 键主页。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            HStack {
                Button("恢复默认鼠标映射") {
                    settings.mouseMapping = .defaults
                    settings.scrollDirection = .normal
                    settings.scrollStep = 0.15
                }
                .buttonStyle(SecondaryButtonStyle())
                Spacer()
            }
        }
        .font(.callout)
        .card()
    }

    private var fileSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "文件与传输", subtitle: "下载目录与隐藏文件策略")

            HStack(spacing: 10) {
                Image(systemName: "folder")
                    .font(Theme.font(size: 12))
                    .foregroundStyle(.secondary)
                Text(settings.downloadFolder)
                    .font(Theme.font(size: 11.5, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("选择…") {
                    chooseDownloadFolder()
                }
                .buttonStyle(SecondaryButtonStyle())
                Button("打开") {
                    NSWorkspace.shared.open(settings.ensureDownloadFolder())
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            Divider()
            folderRow(title: "照片保存位置", icon: "photo", folder: $settings.photoSaveFolder)
            folderRow(title: "视频录像保存位置", icon: "video", folder: $settings.videoSaveFolder)
            folderRow(title: "手机录音保存位置", icon: "waveform", folder: $settings.audioRecordingFolder)

            SettingToggle(title: "上传时忽略并清理 .DS_Store", isOn: $settings.hideDSStore)
            SettingToggle(title: "默认显示以 . 开头的隐藏文件", isOn: $settings.hideDotFiles)
            Text("下载的文件、相机照片与录像、手机录音分别保存到上述目录，并在 Finder 中自动定位。选择文件夹时可创建新目录。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .font(.callout)
        .card()
    }

    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "连接与 ADB", subtitle: "同时连接时选择自动、优先或仅使用某种传输")

            ThemePicker(
                title: "同时连接时优先使用",
                options: ConnectionPreference.allCases.map { ChoiceOption(value: $0, title: $0.title) },
                selection: $settings.connectionPreference
            )
            Text(settings.connectionPreference.detail)
                .font(.caption2)
                .foregroundStyle(.tertiary)

            ThemePicker(
                title: "ADB 服务端口",
                options: [5037, 5038, 5039].map { ChoiceOption(value: $0, title: $0 == 5037 ? "5037（默认）" : "\($0)（备用）") },
                selection: $settings.adbPort
            )
            Text("切换端口会重启本应用的 ADB 服务。USB 设备同一时刻只能被一个 adb server 占用；若 5037 已被 Android Studio 等程序使用，请先退出对方或将本应用切到备用端口。“仅 USB / 仅 Wi-Fi”会忽略另一种传输，不会再自动连接它。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .font(.callout)
        .card()
    }

    private var clipboardSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "剪贴板", subtitle: "Mac 与手机双向同步")
            SettingToggle(title: "手机复制的内容自动同步到 Mac 剪贴板", isOn: $settings.syncDeviceClipboard)
            Text("通过 scrcpy 控制通道以 shell 权限读取手机剪贴板，绕过 Android 10+ 的后台读取限制；中文与 emoji 可直接从 Mac 输入。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .font(.callout)
        .card()
    }

    private var wirelessSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "无线连接", subtitle: "USB 与 Wi-Fi ADB")

            SettingToggle(title: "自动重连已保存的无线设备", isOn: $settings.autoConnect)

            if devices.savedDevices.isEmpty {
                Text("还没有保存的无线设备。连接一次后会出现在这里。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(devices.savedDevices) { saved in
                    HStack(spacing: 9) {
                        Image(systemName: "wifi")
                            .font(Theme.font(size: 11))
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(saved.name)
                                .font(Theme.font(size: 12, weight: .medium))
                            Text("上次连接 \(Formatters.relative(saved.lastConnected))")
                                .font(Theme.font(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("连接") {
                            Task { await devices.connect(address: saved.address) }
                        }
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                        Button {
                            devices.forget(saved)
                        } label: {
                            Image(systemName: "xmark.circle")
                                .font(Theme.font(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("移除")
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.035)))
                }
            }

            Text("Android 11 及以上可使用“无线调试 + 配对码”；旧版本可先用 USB 连接并开启 5555 端口。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .font(.callout)
        .card()
    }

    private var diagnosticSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "诊断", subtitle: "运行时组件")

            InfoRow(label: "ADB", value: vm.adbVersion, icon: "terminal")
            InfoRow(label: "ADB 路径", value: vm.adbPath, icon: "link")
            InfoRow(label: "ADB 端口", value: "\(settings.adbPort)", icon: "number")
            InfoRow(label: "视频管线", value: "scrcpy video · H.264 · VideoToolbox", icon: "server.rack")
            InfoRow(label: "音频管线", value: "scrcpy-server \(AppInfo.scrcpyServerVersion) · PCM 48 kHz", icon: "waveform")
            InfoRow(label: "架构", value: architecture, icon: "cpu")

            HStack {
                Button("重启 ADB 服务") { vm.confirmReset = true }
                    .buttonStyle(SecondaryButtonStyle())
                Button("在 Finder 中显示应用") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                .buttonStyle(SecondaryButtonStyle())
                Spacer()
            }
        }
        .font(.callout)
        .card()
    }

    private var aboutSection: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.accentDeep, Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                    .font(Theme.font(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 3) {
                Text("\(AppInfo.name) \(AppInfo.version)")
                    .font(.callout.weight(.semibold))
                Text("本地运行的 Mac × Android 设备管理工具。通过 ADB 连接，无需账号，不上传数据。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Intel 与 Apple Silicon 通用 · 最低 macOS 13")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }

    private var architecture: String {
        #if arch(arm64)
        return "Apple Silicon (arm64)"
        #else
        return "Intel (x86_64)"
        #endif
    }

    @ViewBuilder
    private func folderRow(title: String, icon: String, folder: Binding<String>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(Theme.font(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Theme.font(size: 12))
                Text(folder.wrappedValue)
                    .font(Theme.font(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button("选择…") {
                if let path = chooseFolder(current: folder.wrappedValue) {
                    folder.wrappedValue = path
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            Button("打开") {
                NSWorkspace.shared.open(settings.url(for: folder.wrappedValue))
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    private func chooseFolder(current: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: current)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }

    private func chooseDownloadFolder() {
        if let path = chooseFolder(current: settings.downloadFolder) {
            settings.downloadFolder = path
        }
    }

}



struct SettingsCategoryRow: View {
    let category: SettingsCategory
    let isSelected: Bool
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: category.icon)
                    .font(Theme.font(size: 12.5, weight: .semibold))
                    .foregroundStyle(isSelected ? Theme.accent : .secondary)
                    .frame(width: 20)
                Text(category.title)
                    .font(Theme.font(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Theme.accent.opacity(0.14) : (hover.isHovered ? Color.primary.opacity(0.05) : Color.clear))
            )
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: 3, height: 16)
                        .offset(x: -1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.isHovered = $0 }
    }
}

private struct AppearanceModeButton: View {
    let mode: AppearanceMode
    let isSelected: Bool
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    Circle()
                        .fill(isSelected ? Theme.accent.opacity(0.16) : Color.primary.opacity(0.05))
                    Image(systemName: mode.icon)
                        .font(Theme.font(size: 16, weight: .semibold))
                        .foregroundStyle(isSelected ? Theme.accent : .secondary)
                }
                .frame(width: 38, height: 38)
                Text(mode.title)
                    .font(Theme.font(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Theme.accent.opacity(0.09) : (hover.isHovered ? Color.primary.opacity(0.035) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? Theme.accent.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 1)
            )
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(Theme.font(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.isHovered = $0 }
    }
}

private struct ThemeOptionCard: View {
    let theme: AppTheme
    let isSelected: Bool
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        let palette = theme.palette
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    LinearGradient(
                        colors: [palette.accentDeep, palette.accent, palette.highlight],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    HStack(spacing: 5) {
                        Image(systemName: theme.icon)
                            .font(Theme.font(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.95))
                        Spacer()
                        Circle().fill(palette.soft.opacity(0.9)).frame(width: 9, height: 9)
                        Circle().fill(.white.opacity(0.45)).frame(width: 9, height: 9)
                    }
                    .padding(10)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(Theme.font(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
                            .padding(8)
                    }
                }
                .frame(height: 52)

                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.title)
                        .font(Theme.font(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(theme.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(
                        isSelected ? palette.accent : Color.primary.opacity(hover.isHovered ? 0.20 : 0.08),
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .shadow(color: palette.accent.opacity(hover.isHovered ? 0.20 : 0.05), radius: hover.isHovered ? 10 : 4, y: 3)
            .scaleEffect(hover.isHovered ? 1.012 : 1)
            .animation(.easeOut(duration: 0.14), value: hover.isHovered)
        }
        .buttonStyle(.plain)
        .onHover { hover.isHovered = $0 }
    }
}

private struct ThemeShowcaseCard: View {
    let theme: AppTheme

    var body: some View {
        let palette = theme.palette
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "界面预览", subtitle: "当前主题：\(theme.title) · \(theme.subtitle)")
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(LinearGradient(colors: [palette.accentDeep, palette.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 18, height: 18)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.primary.opacity(0.16))
                            .frame(width: 48, height: 7)
                    }
                    ForEach(0..<3, id: \.self) { index in
                        HStack(spacing: 6) {
                            Circle().fill(index == 1 ? palette.accent : Color.primary.opacity(0.18)).frame(width: 8, height: 8)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(index == 1 ? palette.accent.opacity(0.45) : Color.primary.opacity(0.12))
                                .frame(width: index == 1 ? 66 : 52, height: 6)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(index == 1 ? palette.accent.opacity(0.12) : Color.clear)
                        )
                    }
                }
                .padding(10)
                .frame(width: 138)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.accent.opacity(0.055)))

                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.22)).frame(width: 96, height: 9)
                            RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.09)).frame(width: 142, height: 6)
                        }
                        Spacer()
                        Circle()
                            .fill(palette.accent.opacity(0.18))
                            .frame(width: 30, height: 30)
                            .overlay(Image(systemName: "sparkles").font(Theme.font(size: 12, weight: .semibold)).foregroundStyle(palette.accent))
                    }
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(palette.accent.opacity(0.13))
                            Image(systemName: "iphone")
                                .font(Theme.font(size: 16, weight: .semibold))
                                .foregroundStyle(palette.accent)
                        }
                        .frame(width: 34, height: 34)
                        VStack(alignment: .leading, spacing: 4) {
                            RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.17)).frame(width: 72, height: 7)
                            RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08)).frame(width: 108, height: 5)
                        }
                        Spacer()
                        Text("主按钮")
                            .font(Theme.font(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(LinearGradient(colors: [palette.accentDeep, palette.accent], startPoint: .leading, endPoint: .trailing))
                            )
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(palette.accent.opacity(0.18), lineWidth: 1))
                }
            }
        }
        .card()
    }
}

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var adbVersion = "正在读取…"
    @Published var adbPath = "—"
    @Published var confirmReset = false
    @Published var banner: String?

    func loadDiagnostics() async {
        adbPath = ADB.shared.executableURL?.path ?? "未找到"
        guard ADB.shared.executableURL != nil else {
            adbVersion = "不可用"
            return
        }
        if let result = try? await ADB.shared.run(["version"], timeout: 15) {
            adbVersion = result.output.components(separatedBy: .newlines).first ?? "已安装"
        } else {
            adbVersion = "读取失败"
        }
    }
}
