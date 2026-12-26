import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Notification.Name {
    static let toggleMirrorMini = Notification.Name("AndroidConnection.toggleMirrorMini")
}

struct MirrorView: View {
    @ObservedObject var session: MirrorSession
    @EnvironmentObject private var model: AppModel
    @StateObject private var ui = MirrorUIState()

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if !ui.fullscreen && !ui.mini {
                    header
                    Divider()
                }
                if ui.mini {
                    GeometryReader { _ in videoStage }
                    miniBar
                } else {
                    videoStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if ui.fullscreen {
                        fullscreenBar
                    } else {
                        inputBar
                        controlBar
                        footer
                    }
                }
            }

            if ui.mini && ui.showComposer {
                composerPanel
                    .padding(.horizontal, 10)
                    .padding(.bottom, 46)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: ui.showComposer)
        .background((ui.fullscreen || ui.mini) ? Color.black : Color.clear)
        .onChange(of: model.settings.quality) { _ in
            if session.isRunning && !session.isTransitioning { Task { await session.restartVideoOnly() } }
        }
        .onChange(of: model.settings.mirrorFrameRate) { _ in
            if session.isRunning && !session.isTransitioning { Task { await session.restartVideoOnly() } }
        }
        .onChange(of: model.settings.bitrateMbps) { _ in
            if session.isRunning && !session.isTransitioning { Task { await session.restartVideoOnly() } }
        }
        .onChange(of: model.settings.audioForwarding) { enabled in
            if session.isRunning { session.setAudioEnabled(enabled) }
        }
        .onChange(of: model.settings.phoneMicrophoneEnabled) { _ in
            if session.isRunning { session.restartAudio() }
        }
        .onChange(of: model.settings.micGainPercent) { _ in
            if session.isRunning, model.settings.audioForwarding, model.settings.phoneMicrophoneEnabled { session.restartAudio() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleMirrorMini)) { _ in
            guard model.section == .mirror, session.isRunning else { return }
            toggleMini()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            guard let window = note.object as? NSWindow, window === mirrorWindow else { return }
            guard ui.fullscreen else { return }
            ui.fullscreen = false
            model.mirrorFullscreen = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
            guard let window = note.object as? NSWindow, window === mirrorWindow else { return }
            guard model.section == .mirror else { return }
            ui.fullscreen = true
            model.mirrorFullscreen = true
        }
        .onDisappear {
            if let monitor = ui.pasteMonitor {
                NSEvent.removeMonitor(monitor)
                ui.pasteMonitor = nil
            }
            model.mirrorFullscreen = false
            if ui.mini {
                leaveMiniWindow()
                ui.mini = false
                model.mirrorMini = false
            }
        }
        .onAppear {
            if let old = ui.pasteMonitor {
                NSEvent.removeMonitor(old)
                ui.pasteMonitor = nil
            }
            // A Finder file copy has no text representation the input field
            // can use; intercept ⌘V and route files/images to Download instead.
            ui.pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if event.window != nil,
                   NSApp.keyWindow === event.window,
                   ui.showComposer,
                   let responder = event.window?.firstResponder,
                   responder is NSTextView,
                   event.keyCode == 36 || event.keyCode == 76 {
                    let modifiers = event.modifierFlags.intersection([.shift, .option, .command, .control])
                    if modifiers.isEmpty, model.settings.enterToSend {
                        sendComposer()
                        return nil
                    }
                    // Shift+Enter falls through to the text view and inserts
                    // a newline; modified Enter keeps its normal behavior.
                    return event
                }
                guard event.window != nil,
                      event.modifierFlags.contains(.command),
                      event.charactersIgnoringModifiers?.lowercased() == "v" else {
                    return event
                }
                guard NSApp.keyWindow === event.window,
                      let responder = event.window?.firstResponder,
                      responder is NSTextView else { return event }
                return pasteInputFilesFromClipboard() ? nil : event
            }
            guard ProcessInfo.processInfo.arguments.contains("--mirror-ui-test") else { return }
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if !session.isRunning { await session.start() }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                ui.fullscreen = true
                model.mirrorFullscreen = true
            }
        }
        .fileImporter(
            isPresented: $ui.showFilePicker,
            allowedContentTypes: ui.pickImages ? [.image] : [.item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                addComposerAttachments(urls)
            case .failure(let error):
                ui.composerMessage = "选择文件失败：\(error.localizedDescription)"
            }
        }
    }

    private var videoStage: some View {
        ZStack {
            ((ui.fullscreen || ui.mini) ? Color.black : Color.clear)
            MirrorPlayerRepresentable(session: session)
                .aspectRatio(videoAspect, contentMode: .fit)

            if !session.isRunning && !session.isStarting && !session.isTransitioning {
                VStack(spacing: 14) {
                    ZStack {
                        Circle().fill(.white.opacity(0.08)).frame(width: 92, height: 92)
                        Image(systemName: "rectangle.on.rectangle")
                            .font(Theme.font(size: 38, weight: .light))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Text("手机屏幕将在这里显示")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("投屏后可点击、滑动操作手机，并直接使用 Mac 键盘输入。")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                    Button {
                        Task { await session.start() }
                    } label: {
                        Label("开始投屏", systemImage: "play.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 4)
                }
                .padding(24)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.black.opacity(0.72))
                )
            }

            if session.isStarting || session.isTransitioning {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.large)
                    Text("正在建立视频流…").font(.callout).foregroundStyle(.white.opacity(0.85))
                }
                .padding(18)
                .background(Capsule().fill(Color.black.opacity(0.65)))
            }

            if let notice = session.orientationNotice, !notice.isEmpty {
                VStack {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.92))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.black.opacity(0.7)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.12)))
                        .padding(.top, 14)
                        .padding(.horizontal, 16)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if let error = session.errorMessage, !error.isEmpty, !session.isRunning {
                VStack {
                    Spacer()
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(.red.opacity(0.35)))
                        .padding(.bottom, 16)
                }
            }
        }
        .overlay {
            if ui.mini {
                Rectangle()
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: (ui.fullscreen || ui.mini) ? 0 : 14, style: .continuous))
        .padding(.horizontal, (ui.fullscreen || ui.mini) ? 0 : 20)
        .padding(.top, (ui.fullscreen || ui.mini) ? 0 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .layoutPriority(1)
    }

    /// The video surface itself takes the phone's aspect ratio. The surrounding
    /// window keeps its normal background instead of drawing black pillar-box
    /// bars, which is especially visible for a portrait phone in a wide window.
    private var videoAspect: CGFloat {
        if session.videoSize.width > 0, session.videoSize.height > 0 {
            return session.videoSize.width / session.videoSize.height
        }
        return session.orientationLandscape ? 16.0 / 9.0 : 9.0 / 20.0
    }

    private var fullscreenBar: some View {
        HStack(spacing: 10) {
            fullscreenButton("chevron.backward", "返回", width: 60) { session.sendKey(4) }
            fullscreenButton("house", "主页", width: 60) { session.sendKey(3) }
            fullscreenButton("square.on.square", "多任务", width: 60) { session.sendKey(187) }
            Divider().frame(height: 18).overlay(Color.white.opacity(0.15))
            fullscreenOrientationButton()
            fullscreenButton(
                session.displayPoweredOff ? "sun.max" : "display",
                session.displayPoweredOff ? "恢复手机屏幕" : (session.screenOff ? "物理关闭手机屏幕" : "关闭手机屏幕")
            ) {
                session.toggleScreen()
            }
            Divider().frame(height: 18).overlay(Color.white.opacity(0.15))
            fullscreenButton("speaker.slash.fill", "静音") { session.sendKey(164) }
            fullscreenButton("speaker.wave.1", "音量 -") { session.sendKey(25) }
            fullscreenButton("speaker.wave.3", "音量 +") { session.sendKey(24) }
            fullscreenButton(
                session.audioEnabled ? "speaker.wave.2.fill" : "speaker.slash",
                session.audioEnabled ? "关闭声音转发" : "开启声音转发"
            ) {
                model.settings.audioForwarding.toggle()
            }

            Spacer()

            if session.audioEnabled { AudioLevelBar(level: session.audioLevel) }
            fullscreenButton("arrow.down.right.and.arrow.up.left", "退出全屏") {
                toggleFullscreen()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.92))
    }

    /// Bottom status bar used by mini mode. It is part of the window layout,
    /// below the mirrored video, so it never covers the phone screen.
    private var miniBar: some View {
        HStack(spacing: 7) {
            fullscreenButton("chevron.backward", "返回", width: 34, tint: .blue) { session.sendKey(4) }
            fullscreenButton("house", "主页", width: 34, tint: .green) { session.sendKey(3) }
            fullscreenButton("square.on.square", "多任务", width: 34, tint: .orange) { session.sendKey(187) }
            Divider().frame(height: 18).overlay(Color.white.opacity(0.14))
            fullscreenOrientationButton(tint: .teal)
            fullscreenButton(
                session.displayPoweredOff ? "sun.max" : "display",
                session.displayPoweredOff ? "恢复手机屏幕" : (session.screenOff ? "物理关闭手机屏幕" : "关闭手机屏幕"),
                tint: .yellow
            ) {
                session.toggleScreen()
            }
            fullscreenButton("speaker.slash.fill", "静音", tint: .pink) { session.sendKey(164) }
            fullscreenButton("speaker.wave.1", "音量 -", tint: .purple) { session.sendKey(25) }
            fullscreenButton("speaker.wave.3", "音量 +", tint: .purple) { session.sendKey(24) }
            fullscreenButton(
                session.audioEnabled ? "speaker.wave.2.fill" : "speaker.slash",
                session.audioEnabled ? "关闭声音转发" : "开启声音转发",
                tint: .cyan
            ) {
                model.settings.audioForwarding.toggle()
            }

            fullscreenButton("keyboard", "输入文字、表情、文件或 Mac 剪贴板内容", tint: .indigo) {
                ui.showComposer.toggle()
            }

            Spacer(minLength: 8)
            if session.audioEnabled { AudioLevelBar(level: session.audioLevel) }
            fullscreenButton("arrow.up.left.and.arrow.down.right", "退出 Mini，恢复完整界面", tint: .mint) {
                toggleMini()
            }
            fullscreenButton("stop.fill", "停止投屏", tint: .red) { session.stop() }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .frame(height: 38)
        .layoutPriority(1)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
        }
        .disabled(!session.isRunning)
        .opacity(session.isRunning ? 1 : 0.55)
    }

    private func fullscreenButton(
        _ icon: String,
        _ help: String,
        width: CGFloat = 30,
        tint: Color = .white.opacity(0.9),
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(Theme.font(size: 13, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
                .frame(width: width, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tint.opacity(0.14))
        )
        .help(help)
    }

    private func toggleFullscreen() {
        ui.fullscreen.toggle()
        model.mirrorFullscreen = ui.fullscreen
        guard let window = mirrorWindow else { return }
        // `keyWindow` can be a transient tooltip or popup. Toggle the real
        // document window so the desktop fullscreen state follows this flag.
        let nativeFullscreen = window.styleMask.contains(.fullScreen)
        if nativeFullscreen != ui.fullscreen {
            window.toggleFullScreen(nil)
        }
    }

    private var mirrorWindow: NSWindow? {
        NSApp.windows.first {
            $0.isVisible && $0.title == "AndroidConnection" && $0.contentView != nil
        } ?? NSApp.mainWindow ?? NSApp.keyWindow
    }

    private func toggleMini() {
        guard !ui.fullscreen else { return }
        ui.mini.toggle()
        model.mirrorMini = ui.mini
        if ui.mini {
            enterMiniWindow()
        } else {
            ui.showComposer = false
            leaveMiniWindow()
        }
    }

    /// Make the window match the phone's video aspect so mini mode contains
    /// only the mirrored screen. The normal frame is restored on exit.
    private func enterMiniWindow() {
        guard let window = mirrorWindow else { return }
        ui.savedWindowFrame = window.frame
        let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        let maxWidth = max(320, (visible?.width ?? 1200) - 80)
        let maxHeight = max(220, (visible?.height ?? 800) - 180)
        let aspect = max(0.2, videoAspect)
        let statusBarHeight: CGFloat = 38
        var contentWidth = maxWidth
        var videoHeight = contentWidth / aspect
        if videoHeight + statusBarHeight > maxHeight {
            videoHeight = max(120, maxHeight - statusBarHeight)
            contentWidth = videoHeight * aspect
        }
        contentWidth = max(320, contentWidth)
        let contentHeight = videoHeight + statusBarHeight
        let chrome = max(0, window.frame.height - window.contentLayoutRect.height)
        let center = NSPoint(x: window.frame.midX, y: window.frame.midY)
        var frame = NSRect(
            x: center.x - contentWidth / 2,
            y: center.y - (contentHeight + chrome) / 2,
            width: contentWidth,
            height: contentHeight + chrome
        )
        if let visible {
            frame.origin.x = min(max(frame.origin.x, visible.minX + 12), visible.maxX - frame.width - 12)
            frame.origin.y = min(max(frame.origin.y, visible.minY + 12), visible.maxY - frame.height - 12)
        }
        window.setFrame(frame, display: true, animate: true)
        // SwiftUI can grow the window a few points after the first layout
        // (titlebar chrome plus the status bar). Re-clamp once layout settles
        // so the whole mini status bar stays inside the visible screen area.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard ui.mini, let window = mirrorWindow,
                  let visible = window.screen?.visibleFrame else { return }
            var actual = window.frame
            let maxY = visible.maxY - 12
            if actual.maxY > maxY {
                actual.origin.y = maxY - actual.height
                window.setFrame(actual, display: true, animate: false)
            }
        }
    }

    private func leaveMiniWindow() {
        if let frame = ui.savedWindowFrame {
            mirrorWindow?.setFrame(frame, display: true, animate: true)
        }
        ui.savedWindowFrame = nil
    }

    private var qualityBinding: Binding<MirrorQuality> {
        Binding(
            get: { model.settings.quality },
            set: { model.settings.quality = $0 }
        )
    }

    private var bitrateBinding: Binding<Int> {
        Binding(
            get: { model.settings.bitrateMbps },
            set: { model.settings.bitrateMbps = $0 }
        )
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("投屏")
                    .font(Theme.font(size: 24, weight: .bold, design: .rounded))
                HStack(spacing: 7) {
                    Circle()
                        .fill(session.isRunning ? Theme.accent : Color.secondary.opacity(0.5))
                        .frame(width: 6, height: 6)
                    Text(session.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if session.isRunning {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(session.resolutionLabel)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .help("输出 \(session.resolutionLabel) · 源 \(Int(session.sourceSize.width))×\(Int(session.sourceSize.height))")
                    }
                }
            }

            Spacer()

            Picker("画质", selection: qualityBinding) {
                ForEach(MirrorQuality.allCases) { quality in
                    Text(quality.title).tag(quality)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 168)
            .help("投屏分辨率")

            Picker("码率", selection: bitrateBinding) {
                ForEach([4, 8, 12, 16], id: \.self) { value in
                    Text("\(value) Mbps").tag(value)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 108)
            .help("视频码率")

        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var inputBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "character.cursor.ibeam")
                    .font(Theme.font(size: 11))
                    .foregroundStyle(.secondary)
                TextField("输入中文 / emoji，回车粘贴到手机当前输入框", text: $ui.textInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout)
                    .onSubmit { sendInputText() }
                    .disabled(!session.isRunning)
                Button("发送") { sendInputText() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!session.isRunning || ui.textInput.trimmed.isEmpty)
            }
            HStack(spacing: 5) {
                if ui.inputSending {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: ui.inputDropActive ? "arrow.down.doc.fill" : "paperclip")
                        .font(Theme.font(size: 9))
                }
                Text(ui.inputNotice ?? "可把文件拖到这里，或按 ⌘V 粘贴 Mac 剪贴板中的文件 / 图片，发送到手机 Download")
                    .font(.caption2)
                    .foregroundStyle(ui.inputNotice?.contains("失败") == true ? Color.red : Color.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(ui.inputDropActive ? Theme.accent.opacity(0.10) : Color.clear)
                .padding(.horizontal, 18)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(ui.inputDropActive ? Theme.accent.opacity(0.65) : Color.clear, lineWidth: 1)
                .padding(.horizontal, 18)
        )
        .onDrop(of: [.fileURL, .image], isTargeted: $ui.inputDropActive) { providers in
            receiveInputDrop(providers)
            return true
        }
    }

    /// Files dropped on the text input (or pasted from Finder/clipboard) are
    /// pushed to the phone's Download folder through the verified file path.
    private func receiveInputDrop(_ providers: [NSItemProvider]) {
        guard session.isRunning else {
            ui.inputNotice = "投屏未运行，无法发送文件"
            return
        }
        guard !providers.isEmpty else { return }
        let collector = InputDropCollector()
        let group = DispatchGroup()
        for provider in providers {
            group.enter()
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { collector.append(url) }
                    group.leave()
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                    if let url = item as? URL {
                        collector.append(url)
                    } else if let data = item as? Data,
                              let url = URL(dataRepresentation: data, relativeTo: nil) {
                        collector.append(url)
                    }
                    group.leave()
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    if let data, let image = NSImage(data: data), let url = saveInputImage(image) {
                        collector.append(url)
                    }
                    group.leave()
                }
            } else {
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let urls = collector.urls
            if urls.isEmpty {
                ui.inputNotice = "没有识别到可发送的文件"
            } else {
                sendInputFiles(urls)
            }
        }
    }

    private func sendInputFiles(_ urls: [URL]) {
        let files = urls.filter { url in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                && !isDirectory.boolValue
        }
        guard !files.isEmpty else {
            ui.inputNotice = "没有可发送的文件（文件夹不会上传）"
            return
        }
        guard let clipboard = model.clipboard else {
            ui.inputNotice = "文件通道尚未就绪"
            return
        }
        guard !ui.inputSending else { return }
        let urls = files
        ui.inputSending = true
        ui.inputNotice = "正在发送 \(urls.count) 个文件到手机 Download…"
        AppLog.write("mirror input files send count=\(urls.count)")
        Task {
            let succeeded = await clipboard.sendFiles(urls)
            await MainActor.run {
                ui.inputSending = false
                ui.inputNotice = clipboard.transferStatus ?? (succeeded ? "文件已发送到手机 Download" : "文件发送失败")
                if succeeded {
                    for url in urls where url.path.contains("/AndroidConnectionMirror/") {
                        try? FileManager.default.removeItem(at: url)
                    }
                }
            }
        }
    }

    private func pasteInputFilesFromClipboard() -> Bool {
        let pasteboard = NSPasteboard.general
        if let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [NSURL], !objects.isEmpty {
            sendInputFiles(objects.map { $0 as URL })
            return true
        }
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
           let image = NSImage(data: data),
           let url = saveInputImage(image) {
            sendInputFiles([url])
            return true
        }
        if let image = pasteboard.readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage,
           let url = saveInputImage(image) {
            sendInputFiles([url])
            return true
        }
        return false
    }

    private func saveInputImage(_ image: NSImage) -> URL? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            return nil
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AndroidConnectionMirror", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let url = folder.appendingPathComponent("Clipboard-\(formatter.string(from: Date())).png")
        do {
            try png.write(to: url, options: .atomic)
            return url
        } catch {
            AppLog.write("mirror input image save failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func sendInputText() {
        let value = ui.textInput.trimmed
        guard !value.isEmpty else { return }
        session.sendUnicodeText(value)
        ui.textInput = ""
    }

    private let composerEmojis = [
        "😀", "😂", "🤣", "😊", "😍", "🥰", "😎", "🤔",
        "😭", "😡", "🥳", "😴", "👍", "👎", "👏", "🙏",
        "💪", "🤝", "❤️", "🔥", "🎉", "✨", "✅", "❌",
        "👀", "💡", "📌", "🚀", "🌈", "☕️", "🍻", "🎁"
    ]

    /// Composer opened from the mini status bar. Text and emoji go through the
    /// existing scrcpy clipboard/paste path; files use ClipboardStore's verified
    /// push-to-Download path.
    private var composerPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("发送到手机", systemImage: "paperplane.fill")
                    .font(.headline)
                Spacer()
                Button {
                    ui.showComposer = false
                } label: {
                    Image(systemName: "xmark")
                        .font(Theme.font(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            TextEditor(text: $ui.composerText)
                .font(Theme.font(size: 13))
                .scrollContentBackground(.hidden)
                .padding(7)
                .frame(minHeight: 70, maxHeight: 120)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    if ui.composerText.isEmpty {
                        Text("输入文字或表情…")
                            .font(Theme.font(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 14)
                            .allowsHitTesting(false)
                    }
                }

            HStack(spacing: 5) {
                composerAction("face.smiling", "表情") {
                    ui.showEmojiPicker.toggle()
                }
                composerAction("paperclip", "文件") {
                    ui.pickImages = false
                    ui.showFilePicker = true
                }
                composerAction("photo", "图片") {
                    ui.pickImages = true
                    ui.showFilePicker = true
                }
                composerAction("doc.on.clipboard", "剪贴板") {
                    pasteFromMacClipboard()
                }
                Spacer(minLength: 0)
            }

            if ui.showEmojiPicker {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 8), spacing: 2) {
                    ForEach(composerEmojis, id: \.self) { emoji in
                        Button {
                            ui.composerText.append(emoji)
                        } label: {
                            Text(emoji)
                                .font(Theme.font(size: 18))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }

            if !ui.composerAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(ui.composerAttachments, id: \.self) { url in
                            HStack(spacing: 4) {
                                Image(systemName: "doc.fill")
                                    .font(Theme.font(size: 9))
                                Text(url.lastPathComponent)
                                    .font(.caption2)
                                    .lineLimit(1)
                                Button {
                                    removeComposerAttachment(url)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(Theme.font(size: 10))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                        }
                    }
                }
            }

            if let message = ui.composerMessage, !message.isEmpty {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(message.contains("失败") ? Color.red : Color.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 8) {
                Text("文件会发送到手机 Download")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                Button {
                    sendComposer()
                } label: {
                    if ui.isSendingComposer {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.small)
                            Text("发送中…")
                        }
                    } else {
                        Label("发送", systemImage: "paperplane.fill")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(ui.isSendingComposer
                    || (ui.composerText.trimmed.isEmpty && ui.composerAttachments.isEmpty))
            }
        }
        .padding(14)
        .frame(maxWidth: 390)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }

    private func composerAction(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func addComposerAttachments(_ urls: [URL]) {
        var added = 0
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else { continue }
            if !ui.composerAttachments.contains(url) {
                ui.composerAttachments.append(url)
                added += 1
            }
        }
        if added > 0 {
            ui.composerMessage = "已加入 \(added) 个文件"
        } else if urls.isEmpty {
            ui.composerMessage = "没有选择文件"
        }
    }

    private func removeComposerAttachment(_ url: URL) {
        ui.composerAttachments.removeAll { $0 == url }
        if url.path.contains("/AndroidConnectionMirror/") {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func clearComposerAttachments() {
        for url in ui.composerAttachments where url.path.contains("/AndroidConnectionMirror/") {
            try? FileManager.default.removeItem(at: url)
        }
        ui.composerAttachments.removeAll()
    }

    private func sendComposer() {
        let text = ui.composerText.trimmed
        let files = ui.composerAttachments
        guard !text.isEmpty || !files.isEmpty else { return }

        if !text.isEmpty {
            session.sendUnicodeText(text)
            ui.composerText = ""
            ui.composerMessage = "已发送文字"
        }
        guard !files.isEmpty else { return }
        guard let clipboard = model.clipboard else {
            ui.composerMessage = "文件通道尚未就绪"
            return
        }
        ui.isSendingComposer = true
        Task {
            let succeeded = await clipboard.sendFiles(files)
            await MainActor.run {
                ui.isSendingComposer = false
                ui.composerMessage = clipboard.transferStatus ?? (succeeded ? "文件已发送" : "文件发送失败")
                if succeeded {
                    clearComposerAttachments()
                }
            }
        }
    }

    private func pasteFromMacClipboard() {
        let pasteboard = NSPasteboard.general
        if let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [NSURL], !objects.isEmpty {
            addComposerAttachments(objects.map { $0 as URL })
            return
        }
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
           let image = NSImage(data: data),
           let url = saveComposerImage(image) {
            addComposerAttachments([url])
            return
        }
        if let image = pasteboard.readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage,
           let url = saveComposerImage(image) {
            addComposerAttachments([url])
            return
        }
        if let string = pasteboard.string(forType: .string), !string.isEmpty {
            if !ui.composerText.isEmpty { ui.composerText += "\n" }
            ui.composerText += string
            ui.composerMessage = "已粘贴 Mac 剪贴板文字"
            return
        }
        ui.composerMessage = "Mac 剪贴板没有可发送的文字、图片或文件"
    }

    private func saveComposerImage(_ image: NSImage) -> URL? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            ui.composerMessage = "无法读取剪贴板图片"
            return nil
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AndroidConnectionMirror", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = folder.appendingPathComponent("Clipboard-\(formatter.string(from: Date())).png")
        do {
            try png.write(to: url, options: .atomic)
            return url
        } catch {
            ui.composerMessage = "保存剪贴板图片失败：\(error.localizedDescription)"
            return nil
        }
    }

    /// Single bottom toolbar: phone controls, screenshot, audio forwarding,
    /// window modes and the session action all sit in one row.
    private var controlBar: some View {
        HStack(spacing: 7) {
            HStack(spacing: 7) {
                controlButton("chevron.backward", "返回", width: 60) { session.sendKey(4) }
                controlButton("house", "主页", width: 60) { session.sendKey(3) }
                controlButton("square.on.square", "多任务", width: 60) { session.sendKey(187) }
                Divider().frame(height: 18)
                controlOrientationButton()
                controlButton(
                    session.displayPoweredOff ? "sun.max" : "display",
                    session.displayPoweredOff ? "恢复手机屏幕" : (session.screenOff ? "物理关闭手机屏幕" : "关闭手机屏幕")
                ) {
                    session.toggleScreen()
                }
                Divider().frame(height: 18)
                controlButton("speaker.slash.fill", "静音") { session.sendKey(164) }
                controlButton("speaker.wave.1", "音量 -") { session.sendKey(25) }
                controlButton("speaker.wave.3", "音量 +") { session.sendKey(24) }
                controlButton("power", "电源键") { session.sendKey(26) }
                Divider().frame(height: 18)
                controlButton("camera", "截图") {
                    Task {
                        if let url = await session.screenshot() {
                            ui.toast = "截图已保存：\(url.lastPathComponent)"
                        } else {
                            ui.toast = session.errorMessage ?? "截图失败"
                        }
                    }
                }
            }
            .disabled(!session.isRunning)
            .opacity(session.isRunning ? 1 : 0.5)

            Divider().frame(height: 18)
            audioForwardButton
            controlButton("rectangle.compress.vertical", "Mini 窗口") { toggleMini() }
            controlButton(
                ui.fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                ui.fullscreen ? "退出全屏" : "全屏"
            ) { toggleFullscreen() }
            sessionActionButton

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }

    /// Waveform rather than a speaker so this cannot be confused with the
    /// adjacent volume controls. Active forwarding is highlighted in accent.
    private var audioForwardButton: some View {
        Button {
            model.settings.audioForwarding.toggle()
        } label: {
            Image(systemName: "waveform")
                .font(Theme.font(size: 12, weight: .semibold))
                .foregroundStyle(session.audioEnabled ? Theme.accent : Color.secondary)
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(session.audioEnabled ? Theme.accent.opacity(0.14) : Color.primary.opacity(0.06))
        )
        .help(session.isRunning ? session.audioStatus : "是否在投屏时转发手机声音")
    }

    private var sessionActionButton: some View {
        Button {
            if session.isRunning {
                session.stop()
            } else {
                Task { await session.start() }
            }
        } label: {
            Image(systemName: session.isRunning ? "stop.fill" : "play.fill")
                .font(Theme.font(size: 12, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(session.isRunning ? Theme.danger : Theme.accent)
        )
        .help(session.isRunning ? "退出投屏" : "开始投屏")
        .disabled(session.isStarting)
    }

    @ViewBuilder
    private var footer: some View {
        if let toast = ui.toast {
            HStack(spacing: 8) {
                Text(toast)
                    .font(.caption2)
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 10)
        }
    }

    private var orientationHelp: String {
        let target = session.orientationLandscape ? "竖屏" : "横屏"
        return "切换手机为\(target)（应用自身可能锁定方向）"
    }

    private func controlOrientationButton() -> some View {
        Button(action: toggleOrientation) {
            OrientationGlyph(landscape: session.orientationLandscape, tint: .primary)
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .help(orientationHelp)
    }

    private func fullscreenOrientationButton(tint: Color = .white.opacity(0.9)) -> some View {
        Button(action: toggleOrientation) {
            OrientationGlyph(landscape: session.orientationLandscape, tint: tint)
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tint.opacity(0.14))
        )
        .help(orientationHelp)
    }

    private func toggleOrientation() {
        Task { await session.setOrientation(landscape: !session.orientationLandscape) }
    }

    private func controlButton(_ icon: String, _ help: String, width: CGFloat = 30, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(Theme.font(size: 12, weight: .medium))
                .frame(width: width, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .help(help)
    }
}


struct OrientationGlyph: View {
    let landscape: Bool
    var tint: Color = .primary

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .strokeBorder(tint, lineWidth: 1.5)
                .frame(width: landscape ? 18 : 11, height: landscape ? 11 : 18)
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(Theme.font(size: 6.5, weight: .bold))
                .foregroundStyle(tint)
                .offset(x: landscape ? 10 : 0, y: landscape ? 0 : 10)
        }
        .frame(width: 24, height: 24)
    }
}

struct AudioLevelBar: View {
    let level: Float

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<8, id: \.self) { index in
                Capsule()
                    .fill(index < Int(level * 8) ? Theme.accent : Color.secondary.opacity(0.2))
                    .frame(width: 3, height: 8)
            }
        }
        .help("音频电平")
    }
}

@MainActor
final class MirrorUIState: ObservableObject {
    @Published var toast: String?
    @Published var fullscreen = false
    @Published var mini = false
    @Published var savedWindowFrame: NSRect?
    @Published var textInput = ""
    @Published var showComposer = false
    @Published var showFilePicker = false
    @Published var pickImages = false
    @Published var composerText = ""
    @Published var composerAttachments: [URL] = []
    @Published var composerMessage: String?
    @Published var isSendingComposer = false
    @Published var showEmojiPicker = false
    @Published var inputDropActive = false
    @Published var inputNotice: String?
    @Published var inputSending = false
    var pasteMonitor: Any?
}

/// Collects provider callbacks from a drop concurrently while keeping order
/// and avoiding data races between NSItemProvider completion queues.
private final class InputDropCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        storage.append(url)
        lock.unlock()
    }

    var urls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
