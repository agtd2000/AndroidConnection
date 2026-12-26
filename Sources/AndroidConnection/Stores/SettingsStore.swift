import Foundation
import AppKit
import ServiceManagement

extension Notification.Name {
    static let appChromeSettingsChanged = Notification.Name("AndroidConnection.appChromeSettingsChanged")
}

@MainActor
final class SettingsStore: ObservableObject {
    @Published var appTheme: AppTheme {
        didSet {
            defaults.set(appTheme.rawValue, forKey: Keys.appTheme)
            applyTheme()
        }
    }
    @Published var appearanceMode: AppearanceMode {
        didSet {
            defaults.set(appearanceMode.rawValue, forKey: Keys.appearanceMode)
            applyTheme()
        }
    }
    @Published var uiScale: UIScale {
        didSet { defaults.set(uiScale.rawValue, forKey: Keys.uiScale); applyTheme() }
    }
    @Published var textSize: TextSizeOption {
        didSet { defaults.set(textSize.rawValue, forKey: Keys.textSize); applyTheme() }
    }
    @Published var fontChoice: FontChoice {
        didSet { defaults.set(fontChoice.rawValue, forKey: Keys.fontChoice); applyTheme() }
    }
    @Published var customFontName: String {
        didSet { defaults.set(customFontName, forKey: Keys.customFontName); applyTheme() }
    }
    @Published var mirrorFrameRate: Int {
        didSet { defaults.set(mirrorFrameRate, forKey: Keys.mirrorFrameRate) }
    }
    @Published var enterToSend: Bool {
        didSet { defaults.set(enterToSend, forKey: Keys.enterToSend) }
    }
    @Published var cameraResolution: CameraResolution {
        didSet { defaults.set(cameraResolution.rawValue, forKey: Keys.cameraResolution) }
    }
    @Published var cameraMirror: Bool {
        didSet { defaults.set(cameraMirror, forKey: Keys.cameraMirror) }
    }
    @Published var cameraTorch: Bool {
        didSet { defaults.set(cameraTorch, forKey: Keys.cameraTorch) }
    }
    @Published var cameraRecordAudio: Bool {
        didSet { defaults.set(cameraRecordAudio, forKey: Keys.cameraRecordAudio) }
    }
    @Published var photoSaveFolder: String {
        didSet { defaults.set(photoSaveFolder, forKey: Keys.photoSaveFolder) }
    }
    @Published var videoSaveFolder: String {
        didSet { defaults.set(videoSaveFolder, forKey: Keys.videoSaveFolder) }
    }
    @Published var audioRecordingFolder: String {
        didSet { defaults.set(audioRecordingFolder, forKey: Keys.audioRecordingFolder) }
    }
    @Published var micGainPercent: Double {
        didSet { defaults.set(micGainPercent, forKey: Keys.micGainPercent) }
    }
    @Published var phoneMicrophoneEnabled: Bool {
        didSet { defaults.set(phoneMicrophoneEnabled, forKey: Keys.phoneMicrophoneEnabled) }
    }
    @Published var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: Keys.launchAtLogin)
            applyLaunchAtLogin()
        }
    }
    @Published var closeWindowBehavior: WindowCloseBehavior {
        didSet {
            defaults.set(closeWindowBehavior.rawValue, forKey: Keys.closeWindowBehavior)
            NotificationCenter.default.post(name: .appChromeSettingsChanged, object: nil)
        }
    }
    @Published var showMenuBarIcon: Bool {
        didSet {
            defaults.set(showMenuBarIcon, forKey: Keys.showMenuBarIcon)
            NotificationCenter.default.post(name: .appChromeSettingsChanged, object: nil)
        }
    }
    @Published var quality: MirrorQuality {
        didSet { defaults.set(quality.rawValue, forKey: Keys.quality) }
    }
    @Published var bitrateMbps: Int {
        didSet { defaults.set(bitrateMbps, forKey: Keys.bitrate) }
    }
    @Published var autoConnect: Bool {
        didSet { defaults.set(autoConnect, forKey: Keys.autoConnect) }
    }
    @Published var hideDSStore: Bool {
        didSet { defaults.set(hideDSStore, forKey: Keys.hideDSStore) }
    }
    @Published var hideDotFiles: Bool {
        didSet { defaults.set(hideDotFiles, forKey: Keys.hideDotFiles) }
    }
    @Published var audioForwarding: Bool {
        didSet { defaults.set(audioForwarding, forKey: Keys.audioForwarding) }
    }
    @Published var autoScreenOff: Bool {
        didSet { defaults.set(autoScreenOff, forKey: Keys.autoScreenOff) }
    }
    @Published var connectionPreference: ConnectionPreference {
        didSet { defaults.set(connectionPreference.rawValue, forKey: Keys.connectionPreference) }
    }
    @Published var adbPort: Int {
        didSet {
            defaults.set(adbPort, forKey: Keys.adbPort)
            ADB.setServerPort(adbPort)
        }
    }
    @Published var syncDeviceClipboard: Bool {
        didSet { defaults.set(syncDeviceClipboard, forKey: Keys.syncDeviceClipboard) }
    }
    @Published var keyboardMapping: KeyboardMapping {
        didSet {
            if let data = try? JSONEncoder().encode(keyboardMapping) {
                defaults.set(data, forKey: Keys.keyboardMapping)
            }
        }
    }
    @Published var mouseMapping: MouseMapping {
        didSet {
            if let data = try? JSONEncoder().encode(mouseMapping) {
                defaults.set(data, forKey: Keys.mouseMapping)
            }
        }
    }
    @Published var scrollDirection: MouseScrollDirection {
        didSet { defaults.set(scrollDirection.rawValue, forKey: Keys.scrollDirection) }
    }
    @Published var scrollStep: Double {
        didSet { defaults.set(scrollStep, forKey: Keys.scrollStep) }
    }
    @Published var arrowKeysSwipeInApps: Bool {
        didSet { defaults.set(arrowKeysSwipeInApps, forKey: Keys.arrowKeysSwipeInApps) }
    }
    @Published var downloadFolder: String {
        didSet { defaults.set(downloadFolder, forKey: Keys.downloadFolder) }
    }
    @Published private(set) var savedDevices: [SavedWirelessDevice] {
        didSet { persistDevices() }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let quality = "mirror.quality"
        static let bitrate = "mirror.bitrate"
        static let autoConnect = "wifi.autoConnect"
        static let hideDSStore = "files.hideDSStore"
        static let hideDotFiles = "files.hideDotFiles"
        static let audioForwarding = "mirror.audioForwarding"
        static let autoScreenOff = "mirror.autoScreenOff"
        static let connectionPreference = "connection.preference"
        static let adbPort = "connection.adbPort"
        static let syncDeviceClipboard = "clipboard.syncFromDevice"
        static let keyboardMapping = "input.keyboardMapping"
        static let mouseMapping = "input.mouseMapping"
        static let scrollDirection = "input.mouseScrollDirection"
        static let scrollStep = "input.mouseScrollStep"
        static let arrowKeysSwipeInApps = "input.arrowKeysSwipeInApps"
        static let downloadFolder = "files.downloadFolder"
        static let savedDevices = "wifi.savedDevices"
        static let appTheme = "appearance.theme"
        static let appearanceMode = "appearance.mode"
        static let uiScale = "appearance.uiScale"
        static let textSize = "appearance.textSize"
        static let fontChoice = "appearance.fontChoice"
        static let customFontName = "appearance.customFontName"
        static let mirrorFrameRate = "mirror.frameRate"
        static let enterToSend = "input.enterToSend"
        static let cameraResolution = "camera.resolution"
        static let cameraMirror = "camera.mirror"
        static let cameraTorch = "camera.torch"
        static let cameraRecordAudio = "camera.recordAudio"
        static let photoSaveFolder = "camera.photoFolder"
        static let videoSaveFolder = "camera.videoFolder"
        static let audioRecordingFolder = "audio.recordingFolder"
        static let micGainPercent = "audio.micGainPercent"
        static let phoneMicrophoneEnabled = "audio.phoneMicrophoneEnabled"
        static let launchAtLogin = "app.launchAtLogin"
        static let closeWindowBehavior = "app.closeWindowBehavior"
        static let showMenuBarIcon = "app.showMenuBarIcon"
    }

    init() {
        appTheme = AppTheme(rawValue: defaults.string(forKey: Keys.appTheme) ?? "") ?? .aurora
        appearanceMode = AppearanceMode(rawValue: defaults.string(forKey: Keys.appearanceMode) ?? "") ?? .system
        uiScale = UIScale(rawValue: defaults.string(forKey: Keys.uiScale) ?? "") ?? .s100
        textSize = TextSizeOption(rawValue: defaults.string(forKey: Keys.textSize) ?? "") ?? .standard
        fontChoice = FontChoice(rawValue: defaults.string(forKey: Keys.fontChoice) ?? "") ?? .standard
        customFontName = defaults.string(forKey: Keys.customFontName) ?? "PingFang SC"
        let savedFrameRate = defaults.object(forKey: Keys.mirrorFrameRate) as? Int ?? 60
        mirrorFrameRate = [30, 60, 90, 120].contains(savedFrameRate) ? savedFrameRate : 60
        enterToSend = defaults.object(forKey: Keys.enterToSend) as? Bool ?? true
        cameraResolution = CameraResolution(rawValue: defaults.string(forKey: Keys.cameraResolution) ?? "") ?? .p1080
        cameraMirror = defaults.object(forKey: Keys.cameraMirror) as? Bool ?? false
        cameraTorch = defaults.object(forKey: Keys.cameraTorch) as? Bool ?? false
        cameraRecordAudio = defaults.object(forKey: Keys.cameraRecordAudio) as? Bool ?? true
        let defaultFolder = SettingsStore.defaultDownloadFolder
        photoSaveFolder = defaults.string(forKey: Keys.photoSaveFolder) ?? defaultFolder
        videoSaveFolder = defaults.string(forKey: Keys.videoSaveFolder) ?? defaultFolder
        audioRecordingFolder = defaults.string(forKey: Keys.audioRecordingFolder) ?? defaultFolder
        micGainPercent = min(300, max(50, defaults.object(forKey: Keys.micGainPercent) as? Double ?? 150))
        phoneMicrophoneEnabled = defaults.object(forKey: Keys.phoneMicrophoneEnabled) as? Bool ?? false
        launchAtLogin = defaults.object(forKey: Keys.launchAtLogin) as? Bool ?? false
        closeWindowBehavior = WindowCloseBehavior(rawValue: defaults.string(forKey: Keys.closeWindowBehavior) ?? "") ?? .keepInMenuBar
        showMenuBarIcon = defaults.object(forKey: Keys.showMenuBarIcon) as? Bool ?? true
        let defaultQuality = MirrorQuality(rawValue: defaults.string(forKey: Keys.quality) ?? "") ?? .balanced
        quality = defaultQuality
        bitrateMbps = defaults.object(forKey: Keys.bitrate) as? Int ?? 8
        autoConnect = defaults.object(forKey: Keys.autoConnect) as? Bool ?? true
        hideDSStore = defaults.object(forKey: Keys.hideDSStore) as? Bool ?? true
        hideDotFiles = defaults.object(forKey: Keys.hideDotFiles) as? Bool ?? false
        audioForwarding = defaults.object(forKey: Keys.audioForwarding) as? Bool ?? true
        autoScreenOff = defaults.object(forKey: Keys.autoScreenOff) as? Bool ?? true
        connectionPreference = ConnectionPreference(rawValue: defaults.string(forKey: Keys.connectionPreference) ?? "") ?? .auto
        let savedPort = defaults.object(forKey: Keys.adbPort) as? Int
        adbPort = savedPort ?? Int(ADB.serverPort) ?? 5037
        syncDeviceClipboard = defaults.object(forKey: Keys.syncDeviceClipboard) as? Bool ?? true
        if let data = defaults.data(forKey: Keys.keyboardMapping),
           let decoded = try? JSONDecoder().decode(KeyboardMapping.self, from: data) {
            keyboardMapping = decoded
        } else {
            keyboardMapping = .defaults
        }
        if let data = defaults.data(forKey: Keys.mouseMapping),
           let decoded = try? JSONDecoder().decode(MouseMapping.self, from: data) {
            mouseMapping = decoded
        } else {
            mouseMapping = .defaults
        }
        scrollDirection = MouseScrollDirection(rawValue: defaults.string(forKey: Keys.scrollDirection) ?? "") ?? .normal
        scrollStep = min(0.40, max(0.05, defaults.object(forKey: Keys.scrollStep) as? Double ?? 0.15))
        arrowKeysSwipeInApps = defaults.object(forKey: Keys.arrowKeysSwipeInApps) as? Bool ?? true
        downloadFolder = defaults.string(forKey: Keys.downloadFolder) ?? SettingsStore.defaultDownloadFolder
        if let data = defaults.data(forKey: Keys.savedDevices),
           let decoded = try? JSONDecoder().decode([SavedWirelessDevice].self, from: data) {
            savedDevices = decoded
        } else {
            savedDevices = []
        }
        ADB.setServerPort(adbPort)
        applyTheme()
        applyLaunchAtLogin()
    }

    func applyLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if launchAtLogin {
                if service.status != .enabled { try service.register() }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            AppLog.write("login item update failed: \(error.localizedDescription)")
        }
    }

    func applyTheme() {
        ThemeRuntime.shared.configure(
            theme: appTheme,
            uiScale: uiScale,
            textSize: textSize,
            fontChoice: fontChoice,
            customFontName: customFontName
        )
        if let name = appearanceMode.nsAppearanceName {
            NSApplication.shared.appearance = NSAppearance(named: name)
        } else {
            NSApplication.shared.appearance = nil
        }
    }

    static var defaultDownloadFolder: String {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return downloads.appendingPathComponent("AndroidConnection").path
    }

    func remember(address: String, name: String) {
        var list = savedDevices
        let host = address.split(separator: ":").first.map(String.init) ?? address
        list.removeAll { existing in
            existing.address != address
                && (existing.address.split(separator: ":").first.map(String.init) ?? existing.address) == host
        }
        if let index = list.firstIndex(where: { $0.address == address }) {
            list[index].name = name
            list[index].lastConnected = Date()
        } else {
            list.append(SavedWirelessDevice(address: address, name: name, lastConnected: Date()))
        }
        savedDevices = list
    }

    func forget(_ device: SavedWirelessDevice) {
        savedDevices.removeAll { $0.address == device.address }
    }

    func forget(address: String) {
        savedDevices.removeAll { $0.address == address }
    }

    private func persistDevices() {
        if let data = try? JSONEncoder().encode(savedDevices) {
            defaults.set(data, forKey: Keys.savedDevices)
        }
    }

    func ensureDownloadFolder() -> URL {
        url(for: downloadFolder)
    }

    func url(for folder: String) -> URL {
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
