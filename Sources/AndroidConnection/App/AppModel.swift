import Foundation
import SwiftUI
import Combine

@MainActor
final class AppModel: ObservableObject {
    let settings: SettingsStore
    let devices: DeviceStore

    @Published var section: SidebarSection = .dashboard
    @Published var showConnectSheet = false
    @Published var mirrorFullscreen = false
    @Published var mirrorMini = false
    @Published var sidebarVisibility: NavigationSplitViewVisibility = .all
    @Published private(set) var controls: ControlCenterStore?
    @Published private(set) var files: FilesStore?
    @Published private(set) var photos: PhotosStore?
    @Published private(set) var apps: AppsStore?
    @Published private(set) var camera: CameraStore?
    @Published private(set) var phoneHub: PhoneHubStore?
    @Published private(set) var phoneStorage: PhoneStorageStore?
    @Published private(set) var clipboard: ClipboardStore?
    @Published private(set) var mirror: MirrorSession?
    private(set) var control: ScrcpyControl?

    private var cancellables = Set<AnyCancellable>()
    private var currentSerial: String?
    #if DEBUG
    private var previewMode = false
    #endif

    init() {
        let settings = SettingsStore()
        self.settings = settings
        self.devices = DeviceStore(settings: settings)

        devices.$selectedSerial
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] serial in
                #if DEBUG
                if self?.previewMode == true { return }
                #endif
                self?.attach(serial: serial)
            }
            .store(in: &cancellables)

        devices.$devices
            .receive(on: RunLoop.main)
            .sink { [weak self] list in
                #if DEBUG
                if self?.previewMode == true { return }
                #endif
                guard let self, let serial = self.currentSerial,
                      self.control?.isRunning == false,
                      list.contains(where: { $0.serial == serial && $0.isReady }) else { return }
                Task { await self.control?.start() }
            }
            .store(in: &cancellables)

        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains(where: { $0.hasPrefix("--feature-preview") }) {
            previewMode = true
            if let arg = arguments.first(where: { $0.hasPrefix("--preview-theme=") }),
               let theme = AppTheme(rawValue: String(arg.dropFirst("--preview-theme=".count))) {
                settings.appTheme = theme
            }
            if let arg = arguments.first(where: { $0.hasPrefix("--preview-mode=") }),
               let mode = AppearanceMode(rawValue: String(arg.dropFirst("--preview-mode=".count))) {
                settings.appearanceMode = mode
            }
            devices.injectPreviewDevice()
            let previewControls = ControlCenterStore(serial: "preview")
            previewControls.loadPreview()
            self.controls = previewControls
            let previewPhotos = PhotosStore(serial: "preview", settings: settings)
            previewPhotos.loadPreview()
            self.photos = previewPhotos
            let previewCamera = CameraStore(serial: "preview", settings: settings)
            self.camera = previewCamera
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                previewCamera.loadPreview()
            }
            let previewPhone = PhoneHubStore(serial: "preview", settings: settings)
            previewPhone.loadPreview()
            self.phoneHub = previewPhone
            if arguments.contains("--feature-preview=photos") {
                section = .photos
            } else if arguments.contains("--feature-preview=camera") {
                section = .camera
            } else if arguments.contains("--feature-preview=phone") {
                section = .phoneHub
            } else if arguments.contains("--feature-preview=settings") {
                section = .settings
            } else {
                section = .controls
            }
            return
        }
        #endif
        if ProcessInfo.processInfo.arguments.contains("--mirror-ui-test") {
            section = .mirror
        }
        attach(serial: devices.selectedSerial)
    }

    var device: AndroidDevice? { devices.selectedDevice }
    var hasDevice: Bool { device?.isReady == true }

    func attach(serial: String?) {
        guard serial != currentSerial else { return }
        mirror?.stop()
        control?.stop()
        control = nil
        currentSerial = serial

        guard let serial else {
            controls = nil
            files = nil
            photos = nil
            apps = nil
            camera = nil
            phoneHub = nil
            phoneStorage?.stop()
            phoneStorage = nil
            clipboard = nil
            mirror = nil
            return
        }

        let control = ScrcpyControl(serial: serial)
        self.control = control
        let filesStore = FilesStore(serial: serial, settings: settings)
        let photosStore = PhotosStore(serial: serial, settings: settings)
        let appsStore = AppsStore(serial: serial)
        self.controls = ControlCenterStore(serial: serial)
        self.files = filesStore
        self.photos = photosStore
        self.apps = appsStore
        let cameraStore = CameraStore(serial: serial, settings: settings)
        self.camera = cameraStore
        self.phoneHub = PhoneHubStore(serial: serial, settings: settings)
        phoneStorage?.stop()
        self.phoneStorage = PhoneStorageStore(serial: serial)
        self.clipboard = ClipboardStore(serial: serial, settings: settings, control: control)
        let mirror = MirrorSession(serial: serial, settings: settings, control: control)
        mirror.onStopped = { [weak self] in
            guard let self, self.section == .mirror else { return }
            // A stopped mirror must not leave the last decoded frame behind.
            // Leave the mirror page; the session has already cleared the view.
            self.section = .dashboard
        }
        self.mirror = mirror

        Task {
            await control.start()
            await filesStore.load()
            await appsStore.load()
        }
    }

    func choose(_ section: SidebarSection) {
        self.section = section
        if section == .files, let files {
            Task { await files.load() }
        }
        if section == .photos, let photos {
            Task { await photos.load() }
        }
        if section == .apps, let apps {
            Task { await apps.load() }
        }
    }

    func showConnect() {
        showConnectSheet = true
    }

    func startMirror() {
        section = .mirror
        Task { await mirror?.start() }
    }

    func takeScreenshot() async -> URL? {
        if let mirror { return await mirror.screenshot() }
        if let data = await devices.takeScreenshot() {
            let folder = settings.ensureDownloadFolder()
            let url = folder.appendingPathComponent(Formatters.timestampedName(prefix: "screenshot", ext: "png"))
            try? data.write(to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return url
        }
        return nil
    }
}
