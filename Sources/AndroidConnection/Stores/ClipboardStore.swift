import Foundation
import AppKit

@MainActor
final class ClipboardStore: ObservableObject {
    let serial: String
    @Published var outgoingText = ""
    @Published private(set) var incomingText = ""
    @Published var statusMessage: String?
    @Published var autoSync = false {
        didSet {
            autoSync ? startMonitor() : stopMonitor()
            if autoSync { statusMessage = "已开启 Mac → 手机自动发送（仅在手机有输入焦点时生效）" }
        }
    }
    @Published private(set) var history: [String] = []
    @Published private(set) var attachments: [URL] = []
    @Published private(set) var isTransferring = false
    @Published var transferStatus: String?

    private var temporaryAttachments: Set<URL> = []
    private let adb = ADB.shared
    private let settings: SettingsStore
    private let control: ScrcpyControl?
    private var monitorTask: Task<Void, Never>?
    private var lastChangeCount = NSPasteboard.general.changeCount

    init(serial: String, settings: SettingsStore, control: ScrcpyControl? = nil) {
        self.serial = serial
        self.settings = settings
        self.control = control
        control?.onClipboard = { [weak self] text in
            self?.handleIncomingClipboard(text)
        }
        control?.onStatus = { [weak self] text in
            self?.statusMessage = text
        }
    }

    deinit {
        monitorTask?.cancel()
    }

    func send(_ text: String? = nil) async {
        let value = (text ?? outgoingText).trimmed
        guard !value.isEmpty else { return }

        // Unicode (Chinese, emoji) cannot be sent by `input text`; use the
        // scrcpy controller to place it on the device clipboard and paste it
        // into the focused field. ASCII keeps the lighter key-event path.
        if value.unicodeScalars.contains(where: { $0.value > 127 }) {
            guard let control, control.setClipboard(value, paste: true) else {
                statusMessage = "控制通道尚未就绪，暂时无法发送中文或 emoji"
                return
            }
            statusMessage = "已通过控制通道粘贴到手机（支持中文与 emoji）"
            remember(value)
            return
        }

        do {
            let escaped = ADB.escapeInputText(value)
            let result = try await adb.shell("input text \(ADB.quote(escaped))", serial: serial, timeout: 20)
            if result.succeeded {
                statusMessage = "已发送到手机输入框"
                remember(value)
            } else {
                statusMessage = result.messages.trimmed
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }


    /// Add files chosen by the user. Directories are intentionally ignored:
    /// the clipboard hand-off is for single files and images, while the file
    /// manager keeps folder upload semantics.
    func addAttachments(_ urls: [URL], temporary: Bool = false) {
        var added = 0
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else { continue }
            if !attachments.contains(url) {
                attachments.append(url)
                added += 1
            }
            if temporary { temporaryAttachments.insert(url) }
        }
        if added > 0 {
            transferStatus = "已加入 \(added) 个文件，点击“发送到手机”"
        }
    }

    func removeAttachment(_ url: URL) {
        attachments.removeAll { $0 == url }
        if temporaryAttachments.remove(url) != nil {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func clearAttachments() {
        for url in temporaryAttachments {
            try? FileManager.default.removeItem(at: url)
        }
        temporaryAttachments.removeAll()
        attachments.removeAll()
        transferStatus = nil
    }

    /// Read an image (PNG/TIFF) from the Mac pasteboard, write it to a temp
    /// PNG and queue it for transfer.
    @discardableResult
    func addPastedImage() -> Bool {
        let pasteboard = NSPasteboard.general
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [NSURL],
           !urls.isEmpty {
            addAttachments(urls.map { $0 as URL })
            return true
        }
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
           addImageData(data) {
            return true
        }
        if let image = pasteboard.readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage {
            return addImage(image: image)
        }
        transferStatus = "Mac 剪贴板中没有图片或文件"
        return false
    }

    @discardableResult
    func addImageData(_ data: Data, suggestedName: String? = nil) -> Bool {
        guard let image = NSImage(data: data) else { return false }
        return addImage(image: image, suggestedName: suggestedName)
    }

    @discardableResult
    func addImage(image: NSImage, suggestedName: String? = nil) -> Bool {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            transferStatus = "无法读取这张图片"
            return false
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AndroidConnectionClipboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = suggestedName ?? "Clipboard-\(formatter.string(from: Date())).png"
        let url = folder.appendingPathComponent(name)
        do {
            try png.write(to: url, options: .atomic)
        } catch {
            transferStatus = "保存临时图片失败：\(error.localizedDescription)"
            return false
        }
        addAttachments([url], temporary: true)
        return true
    }

    /// Files dropped onto the clipboard window are sent immediately, matching
    /// the file manager's drag-and-drop behaviour.
    func sendDropped(_ urls: [URL]) async {
        addAttachments(urls)
        await sendAttachments()
    }

    /// Send an explicit set of files without touching the clipboard queue.
    /// Used by the mirror's compact composer, which has its own attachment
    /// list and must not unexpectedly send items queued on the clipboard page.
    @discardableResult
    func sendFiles(_ urls: [URL]) async -> Bool {
        guard !urls.isEmpty, !isTransferring else { return false }
        isTransferring = true
        let result = await pushFiles(urls)
        isTransferring = false
        transferStatus = result.failures.isEmpty
            ? "已发送 \(result.sent) 个文件到手机 Download"
            : "部分文件发送失败：\(result.failures.prefix(2).joined(separator: "；"))"
        if result.failures.isEmpty {
            AppLog.write("clipboard files sent count=\(result.sent) source=mirror")
        } else {
            AppLog.write("clipboard files failed: \(result.failures.joined(separator: " | "))")
        }
        return result.failures.isEmpty
    }

    func sendAttachments() async {
        guard !attachments.isEmpty, !isTransferring else { return }
        isTransferring = true
        let urls = attachments
        let result = await pushFiles(urls)
        isTransferring = false
        if result.failures.isEmpty {
            transferStatus = "已发送 \(result.sent) 个文件到手机 Download"
            for url in urls where temporaryAttachments.contains(url) {
                try? FileManager.default.removeItem(at: url)
            }
            temporaryAttachments.removeAll()
            attachments.removeAll()
            AppLog.write("clipboard files sent count=\(result.sent)")
        } else {
            transferStatus = "部分文件发送失败：\(result.failures.prefix(2).joined(separator: "；"))"
            AppLog.write("clipboard files failed: \(result.failures.joined(separator: " | "))")
        }
    }

    private func pushFiles(_ urls: [URL]) async -> (sent: Int, failures: [String]) {
        let folder = "/sdcard/Download"
        _ = try? await adb.shell("mkdir -p \(ADB.quote(folder))", serial: serial, timeout: 15)

        var failures: [String] = []
        var sent = 0
        for (index, url) in urls.enumerated() {
            if settings.hideDSStore, url.lastPathComponent == ".DS_Store" { continue }
            transferStatus = "正在发送 \(index + 1)/\(urls.count)：\(url.lastPathComponent)"
            do {
                let result = try await adb.run(
                    ["push", url.path, folder + "/"],
                    serial: serial,
                    timeout: 900
                )
                if result.succeeded {
                    let remote = "\(folder)/\(url.lastPathComponent)"
                    // `adb push` can return success while the destination is
                    // not writable; verify the file is actually present before
                    // reporting it as sent.
                    let check = try? await adb.shell("ls -l \(ADB.quote(remote))", serial: serial, timeout: 15)
                    if check?.succeeded == true {
                        sent += 1
                        let scan = "am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d \(ADB.quote("file://" + remote)) >/dev/null 2>&1"
                        _ = try? await adb.shell(scan, serial: serial, timeout: 10)
                        AppLog.write("clipboard pushed \(url.lastPathComponent) -> \(remote)")
                    } else {
                        failures.append("\(url.lastPathComponent)：adb push 成功但手机 Download 中未找到文件")
                    }
                } else {
                    let message = result.messages.trimmed
                    if !message.lowercased().contains("skipped") {
                        failures.append("\(url.lastPathComponent)：\(message.isEmpty ? "adb push 失败" : message)")
                    }
                }
            } catch {
                failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        return (sent, failures)
    }

    func fetchIncoming() async {
        if let control, control.isRunning {
            control.requestClipboard()
            statusMessage = "正在通过控制通道读取手机剪贴板…"
            return
        }
        let commands = ["cmd clipboard get", "dumpsys clipboard"]
        for command in commands {
            guard let result = try? await adb.shell(command, serial: serial, timeout: 15) else { continue }
            let output = result.output.trimmed
            guard result.succeeded, !output.isEmpty else { continue }
            if output.contains("No shell command implementation") || output.contains("Unknown command") {
                continue
            }
            incomingText = output
            statusMessage = "已读取手机剪贴板"
            return
        }
        statusMessage = "Android 10 及以上限制后台读取剪贴板。可先在手机端复制，再粘贴到任意输入框后使用“发送到 Mac”。"
    }

    func copyIncomingToMac() {
        guard !incomingText.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(incomingText, forType: .string)
        statusMessage = "已复制到 Mac 剪贴板"
    }

    func copyOutgoingFromMac() {
        if let string = NSPasteboard.general.string(forType: .string), !string.isEmpty {
            outgoingText = string
            statusMessage = "已从 Mac 剪贴板粘贴"
        }
    }

    func openLinkOnPhone(_ link: String) async {
        let trimmed = link.trimmed
        guard URL(string: trimmed) != nil else { return }
        let command = "am start -a android.intent.action.VIEW -d \(ADB.quote(trimmed))"
        do {
            let result = try await adb.shell(command, serial: serial, timeout: 30)
            statusMessage = result.succeeded ? "已在手机上打开链接" : result.messages.trimmed
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    var detectedLinks: [String] {
        let sources = [outgoingText, incomingText, NSPasteboard.general.string(forType: .string) ?? ""]
        var seen = Set<String>()
        var links: [String] = []
        let pattern = #"https?://[^\s"'<>]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        for source in sources {
            let range = NSRange(source.startIndex..<source.endIndex, in: source)
            for match in regex.matches(in: source, range: range) {
                guard let matchRange = Range(match.range, in: source) else { continue }
                let link = String(source[matchRange])
                if seen.insert(link).inserted {
                    links.append(link)
                }
            }
        }
        return links
    }

    private func handleIncomingClipboard(_ text: String) {
        guard !text.isEmpty, text != incomingText else { return }
        incomingText = text
        remember(text)
        if settings.syncDeviceClipboard {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            statusMessage = "已同步手机剪贴板到 Mac"
        } else {
            statusMessage = "已读取手机剪贴板"
        }
    }

    private func remember(_ value: String) {
        history.removeAll { $0 == value }
        history.insert(value, at: 0)
        if history.count > 8 { history.removeLast(history.count - 8) }
    }

    private func startMonitor() {
        stopMonitor()
        lastChangeCount = NSPasteboard.general.changeCount
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard let self, self.autoSync else { continue }
                let pasteboard = NSPasteboard.general
                if pasteboard.changeCount != self.lastChangeCount {
                    self.lastChangeCount = pasteboard.changeCount
                    if let value = pasteboard.string(forType: .string), !value.isEmpty {
                        await self.send(value)
                    }
                }
            }
        }
    }

    private func stopMonitor() {
        monitorTask?.cancel()
        monitorTask = nil
    }
}
