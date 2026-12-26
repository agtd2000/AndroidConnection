import Foundation
import SwiftUI

@MainActor
final class ControlCenterStore: ObservableObject {
    let serial: String
    private let adb = ADB.shared

    @Published private(set) var isRefreshing = false
    @Published private(set) var isLoaded = false
    @Published private(set) var activeAction: String?
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    @Published private(set) var dndEnabled = false
    @Published private(set) var ringerMode: RingerMode = .normal
    @Published private(set) var flashlightOn = false
    @Published var brightnessPercent: Double = 50
    @Published var mediaVolume: Double = 8
    @Published private(set) var mediaVolumeMaximum: Double = 15
    @Published private(set) var volumeAvailable = false
    @Published private(set) var nowPlaying: NowPlaying?
    @Published private(set) var notifications: [PhoneNotification] = []

    private var refreshTask: Task<Void, Never>?
    private var statusTask: Task<Void, Never>?
    #if DEBUG
    private var isPreview = false
    #endif

    init(serial: String) {
        self.serial = serial
    }

    var isBusy: Bool { isRefreshing || activeAction != nil }

    // MARK: - Refresh

    func startAutoRefresh() {
        #if DEBUG
        if isPreview { return }
        #endif
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            guard let self else { return }
            await self.refreshAll()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if Task.isCancelled { break }
                await self.refreshLight()
            }
        }
    }

    func stopAutoRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    func refreshAll() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            isLoaded = true
        }
        await refreshQuickState()
        await refreshMedia()
        await refreshNotifications()
    }

    private func refreshLight() async {
        guard !isRefreshing, activeAction == nil else { return }
        await refreshMedia()
        await refreshNotifications()
    }

    private func refreshQuickState() async {
        if let zen = try? await adb.shell("settings get global zen_mode", serial: serial, timeout: 8),
           let parsed = ControlCenterParser.parseZenModeOptional(zen.messages) {
            dndEnabled = parsed
        }
        if let ringer = try? await adb.shell("settings get global mode_ringer", serial: serial, timeout: 8),
           let parsed = ControlCenterParser.parseRingerModeOptional(ringer.messages) {
            ringerMode = parsed
        }
        if let brightness = try? await adb.shell("settings get system screen_brightness", serial: serial, timeout: 8),
           let percent = ControlCenterParser.parseBrightness(brightness.messages) {
            brightnessPercent = percent
        }
        if let state = await readFlashlightState() {
            flashlightOn = state
        }
        await refreshVolume()
    }

    private func refreshVolume() async {
        let commands = [
            "cmd media_session volume --stream 3 --get",
            "media volume --stream 3 --get"
        ]
        for command in commands {
            guard let result = try? await adb.shell(command, serial: serial, timeout: 8),
                  let parsed = ControlCenterParser.parseVolume(result.messages) else { continue }
            mediaVolumeMaximum = Double(parsed.maximum)
            mediaVolume = Double(parsed.current)
            volumeAvailable = true
            return
        }
        volumeAvailable = false
    }

    private func refreshMedia() async {
        guard let result = try? await adb.shell("dumpsys media_session", serial: serial, timeout: 15) else { return }
        nowPlaying = ControlCenterParser.parseNowPlaying(result.output)
    }

    private func refreshNotifications() async {
        guard let result = try? await adb.shell("dumpsys notification --noredact", serial: serial, timeout: 25) else { return }
        var parsed = ControlCenterParser.parseNotifications(result.output)
        if parsed.isEmpty {
            if let fallback = try? await adb.shell("dumpsys notification", serial: serial, timeout: 25) {
                parsed = ControlCenterParser.parseNotifications(fallback.output)
            }
        }
        notifications = parsed
    }

    // MARK: - Quick controls

    func setDND(_ enabled: Bool) async {
        guard activeAction == nil else { return }
        activeAction = "dnd"
        let previous = dndEnabled
        dndEnabled = enabled
        defer { activeAction = nil }
        do {
            let result = try await adb.shell("cmd notification set_dnd \(enabled ? "on" : "off")", serial: serial, timeout: 12)
            guard result.succeeded, !looksLikeFailure(result.messages) else {
                throw ControlError.message(result.messages)
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let check = try? await adb.shell("settings get global zen_mode", serial: serial, timeout: 8),
               let parsed = ControlCenterParser.parseZenModeOptional(check.messages) {
                dndEnabled = parsed
                if dndEnabled != enabled {
                    throw ControlError.message("手机没有接受勿扰模式切换")
                }
            } else {
                dndEnabled = enabled
            }
            flashStatus(enabled ? "已开启勿扰模式" : "已关闭勿扰模式")
        } catch {
            dndEnabled = previous
            flashError(error.localizedDescription)
        }
    }

    func setRinger(_ mode: RingerMode) async {
        guard activeAction == nil, mode != ringerMode else { return }
        activeAction = "ringer"
        let previous = ringerMode
        ringerMode = mode
        defer { activeAction = nil }
        do {
            let audioMode: String
            switch mode {
            case .normal: audioMode = "NORMAL"
            case .vibrate: audioMode = "VIBRATE"
            case .silent: audioMode = "SILENT"
            }
            let result = try await adb.shell("cmd audio set-ringer-mode \(audioMode)", serial: serial, timeout: 12)
            guard result.succeeded, !looksLikeFailure(result.messages) else {
                throw ControlError.message(result.messages)
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let check = try? await adb.shell("settings get global mode_ringer", serial: serial, timeout: 8),
               let parsed = ControlCenterParser.parseRingerModeOptional(check.messages) {
                ringerMode = parsed
                if ringerMode != mode {
                    throw ControlError.message("手机没有接受铃声模式修改")
                }
            } else {
                ringerMode = mode
            }
            flashStatus("铃声模式：\(mode.title)")
        } catch {
            ringerMode = previous
            flashError(error.localizedDescription)
        }
    }

    func toggleFlashlight() async {
        guard activeAction == nil else { return }
        activeAction = "flashlight"
        defer { activeAction = nil }
        if let state = await readFlashlightState() { flashlightOn = state }
        let target = !flashlightOn
        do {
            var verified = false

            // 1. Standard Android flashlight shell service.
            let direct = try await adb.shell("cmd flashlight \(target ? "on" : "off")", serial: serial, timeout: 10)
            if direct.succeeded, !looksLikeFailure(direct.messages) {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if let state = await readFlashlightState() {
                    verified = state == target
                } else {
                    verified = true
                }
            }

            // 2. AOSP quick-settings tile (also used by some vendor ROMs).
            if !verified {
                let tile = try await adb.shell(
                    "cmd statusbar click-tile com.android.systemui/.qs.tiles.FlashlightTile",
                    serial: serial,
                    timeout: 10
                )
                if tile.succeeded, !looksLikeFailure(tile.messages) {
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    if let state = await readFlashlightState() {
                        verified = state == target
                    } else {
                        verified = true
                    }
                }
            }

            // 3. Xiaomi/HyperOS: the flashlight is a built-in MIUI tile and
            // does not expose a shell service. If the user configured the
            // double-press power shortcut for torch, emulate that shortcut.
            if !verified {
                let systemSetting = try? await adb.shell("settings get system double_click_power_key", serial: serial, timeout: 8)
                let secureSetting = try? await adb.shell("settings get secure double_click_power_key", serial: serial, timeout: 8)
                let shortcut = ((systemSetting?.messages ?? "") + " " + (secureSetting?.messages ?? "")).lowercased()
                if shortcut.contains("torch") {
                    _ = try? await adb.shell(
                        "input keyevent 26; sleep 0.12; input keyevent 26",
                        serial: serial,
                        timeout: 10
                    )
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    if let state = await readFlashlightState(), state == target {
                        verified = true
                    }
                }
            }

            guard verified else {
                throw ControlError.message("此系统不支持通过 ADB 控制手电筒；可在手机设置中把双击电源键设为手电筒")
            }
            flashlightOn = target
            flashStatus(target ? "手电筒已打开" : "手电筒已关闭")
        } catch {
            flashError(error.localizedDescription)
        }
    }

    private func readFlashlightState() async -> Bool? {
        if let setting = try? await adb.shell("settings get secure flashlight_enabled", serial: serial, timeout: 8) {
            let value = setting.messages.trimmingCharacters(in: .whitespacesAndNewlines)
            if value == "1" { return true }
            if value == "0" { return false }
        }
        if let dump = try? await adb.shell(
            "dumpsys activity service com.android.systemui 2>/dev/null | grep -m1 mFlashlightEnabled=",
            serial: serial,
            timeout: 10
        ) {
            if dump.output.contains("mFlashlightEnabled=true") { return true }
            if dump.output.contains("mFlashlightEnabled=false") { return false }
        }
        return nil
    }

    func setBrightness(_ percent: Double) async {
        guard activeAction == nil else { return }
        activeAction = "brightness"
        defer { activeAction = nil }
        let clamped = min(100, max(0, percent))
        let raw = Int((clamped / 100.0 * 255.0).rounded())
        do {
            let result = try await adb.shell(
                "settings put system screen_brightness_mode 0; settings put system screen_brightness \(raw)",
                serial: serial,
                timeout: 10
            )
            guard result.succeeded, !looksLikeFailure(result.messages) else {
                throw ControlError.message(result.messages)
            }
            brightnessPercent = clamped
            flashStatus("屏幕亮度 \(Int(clamped.rounded()))%")
        } catch {
            flashError(error.localizedDescription)
        }
    }

    func setMediaVolume(_ value: Double) async {
        guard activeAction == nil, volumeAvailable else { return }
        let maximum = max(1, mediaVolumeMaximum)
        let clamped = min(maximum, max(0, value))
        let level = Int(clamped.rounded())
        activeAction = "volume"
        defer { activeAction = nil }
        do {
            let result = try await adb.shell("cmd media_session volume --stream 3 --set \(level)", serial: serial, timeout: 10)
            if !result.succeeded || looksLikeFailure(result.messages) {
                let legacy = try await adb.shell("media volume --stream 3 --set \(level)", serial: serial, timeout: 10)
                guard legacy.succeeded, !looksLikeFailure(legacy.messages) else {
                    throw ControlError.message(result.messages.isEmpty ? legacy.messages : result.messages)
                }
            }
            mediaVolume = clamped
            flashStatus("媒体音量 \(level) / \(Int(maximum))")
        } catch {
            flashError(error.localizedDescription)
        }
    }

    func findPhone() async {
        guard activeAction == nil else { return }
        activeAction = "find"
        defer { activeAction = nil }
        do {
            _ = try await adb.shell("input keyevent KEYCODE_WAKEUP", serial: serial, timeout: 8)
            let candidates = [
                "cmd vibrator_manager synced oneshot 1500",
                "cmd vibrator synced oneshot 1500",
                "cmd vibrator vibrate -d 1500"
            ]
            var supported: String?
            for command in candidates {
                let probe = try await adb.shell(command, serial: serial, timeout: 8)
                if probe.succeeded, !looksLikeFailure(probe.messages) {
                    supported = command
                    break
                }
            }
            guard let command = supported else {
                throw ControlError.message("此系统不支持通过 ADB 振动找手机")
            }
            for _ in 0..<2 {
                try? await Task.sleep(nanoseconds: 300_000_000)
                _ = try? await adb.shell(command, serial: serial, timeout: 8)
            }
            flashStatus("已唤醒手机并振动提醒")
        } catch {
            flashError(error.localizedDescription)
        }
    }

    // MARK: - Media

    func mediaPlayPause() async {
        guard activeAction == nil else { return }
        activeAction = "media"
        defer { activeAction = nil }
        if let result = try? await adb.shell("cmd media_session dispatch play-pause", serial: serial, timeout: 10),
           result.succeeded, !looksLikeFailure(result.messages) {
            try? await Task.sleep(nanoseconds: 300_000_000)
            await refreshMedia()
        } else {
            _ = try? await adb.shell("input keyevent KEYCODE_MEDIA_PLAY_PAUSE", serial: serial, timeout: 8)
            try? await Task.sleep(nanoseconds: 300_000_000)
            await refreshMedia()
        }
    }

    func mediaNext() async {
        guard activeAction == nil else { return }
        activeAction = "media"
        defer { activeAction = nil }
        if let result = try? await adb.shell("cmd media_session dispatch next", serial: serial, timeout: 10),
           result.succeeded, !looksLikeFailure(result.messages) {
            try? await Task.sleep(nanoseconds: 300_000_000)
            await refreshMedia()
        } else {
            _ = try? await adb.shell("input keyevent KEYCODE_MEDIA_NEXT", serial: serial, timeout: 8)
            try? await Task.sleep(nanoseconds: 300_000_000)
            await refreshMedia()
        }
    }

    func mediaPrevious() async {
        guard activeAction == nil else { return }
        activeAction = "media"
        defer { activeAction = nil }
        if let result = try? await adb.shell("cmd media_session dispatch previous", serial: serial, timeout: 10),
           result.succeeded, !looksLikeFailure(result.messages) {
            try? await Task.sleep(nanoseconds: 300_000_000)
            await refreshMedia()
        } else {
            _ = try? await adb.shell("input keyevent KEYCODE_MEDIA_PREVIOUS", serial: serial, timeout: 8)
            try? await Task.sleep(nanoseconds: 300_000_000)
            await refreshMedia()
        }
    }

    // MARK: - Notification shade

    func openNotificationShade() async {
        guard activeAction == nil else { return }
        activeAction = "shade"
        defer { activeAction = nil }
        do {
            let result = try await adb.shell("cmd statusbar expand-notifications", serial: serial, timeout: 10)
            guard result.succeeded, !looksLikeFailure(result.messages) else {
                throw ControlError.message(result.messages)
            }
            flashStatus("已在手机上展开通知栏")
        } catch {
            flashError(error.localizedDescription)
        }
    }

    #if DEBUG
    func loadPreview() {
        isPreview = true
        isLoaded = true
        dndEnabled = false
        ringerMode = .vibrate
        flashlightOn = false
        brightnessPercent = 62
        mediaVolume = 9
        mediaVolumeMaximum = 15
        volumeAvailable = true
        nowPlaying = NowPlaying(
            package: "com.netease.cloudmusic",
            title: "晴天",
            subtitle: "周杰伦 · 叶惠美",
            isPlaying: true
        )
        let now = Date()
        notifications = [
            PhoneNotification(id: "preview-music", package: "com.netease.cloudmusic", title: "晴天", message: "周杰伦 · 叶惠美", postTime: now.addingTimeInterval(-90), isOngoing: true),
            PhoneNotification(id: "preview-wechat", package: "com.tencent.mm", title: "张三", message: "晚上吃啥？老地方见，我大概七点到。", postTime: now.addingTimeInterval(-320), isOngoing: false),
            PhoneNotification(id: "preview-taobao", package: "com.taobao.taobao", title: "物流更新", message: "你的包裹已到达杭州转运中心，预计明天送达。", postTime: now.addingTimeInterval(-1900), isOngoing: false),
            PhoneNotification(id: "preview-charge", package: "com.android.systemui", title: "正在充电", message: "80% · 约 25 分钟充满", postTime: now.addingTimeInterval(-7200), isOngoing: true)
        ]
    }
    #endif

    // MARK: - Helpers

    private func looksLikeFailure(_ text: String) -> Bool {
        let lower = text.lowercased()
        let needles = [
            "unknown command", "unknown service", "usage:", "error:", "exception",
            "not found", "doesn't exist", "permission denial", "securityexception",
            "no shell command implementation", "unknown option", "can't find service", "failed"
        ]
        return needles.contains(where: { lower.contains($0) })
    }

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
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        errorMessage = cleaned.isEmpty ? "操作失败，请确认手机仍处于解锁状态" : cleaned
        let shown = errorMessage
        statusTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.errorMessage == shown { self.errorMessage = nil }
        }
    }
}

private enum ControlError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text):
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "手机没有返回结果" : cleaned
        }
    }
}
