import Foundation
import SwiftUI

enum PhoneHubTab: String, CaseIterable, Identifiable {
    case contacts, messages, notifications, calls, recorder

    var id: String { rawValue }

    var title: String {
        switch self {
        case .contacts: return "联系人"
        case .messages: return "短信"
        case .notifications: return "通知"
        case .calls: return "通话"
        case .recorder: return "录音"
        }
    }

    var icon: String {
        switch self {
        case .contacts: return "person.crop.circle"
        case .messages: return "message"
        case .notifications: return "bell.badge"
        case .calls: return "phone"
        case .recorder: return "waveform"
        }
    }
}

struct PhoneContact: Identifiable, Hashable {
    let id: String
    let name: String
    let number: String
}

struct PhoneMessage: Identifiable, Hashable {
    let id: String
    let address: String
    let body: String
    let date: Date
    let isSent: Bool
}

struct PhoneNotificationItem: Identifiable, Hashable {
    let id: String
    let package: String
    let appName: String
    let title: String
    let text: String
}

@MainActor
final class PhoneHubStore: ObservableObject {
    let serial: String
    let settings: SettingsStore

    @Published var tab: PhoneHubTab = .contacts
    @Published private(set) var contacts: [PhoneContact] = []
    @Published private(set) var messages: [PhoneMessage] = []
    @Published private(set) var notifications: [PhoneNotificationItem] = []
    @Published var contactQuery = ""
    @Published var replyNumber = ""
    @Published var replyText = ""
    @Published var dialNumber = ""
    @Published private(set) var callState = 0
    @Published private(set) var incomingNumber = ""
    @Published private(set) var isLoading = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    @Published private(set) var isRecordingAudio = false
    @Published private(set) var recordingDuration: TimeInterval = 0
    @Published private(set) var lastRecordingURL: URL?
    @Published var lastLoadedAt: Date?

    private var audioForwarder: AudioForwarder?
    private var recordingTimer: Task<Void, Never>?
    private var recordingStartedAt: Date?
    private var notificationTimer: Task<Void, Never>?
    private var callTimer: Task<Void, Never>?
    private var statusTask: Task<Void, Never>?

    init(serial: String, settings: SettingsStore) {
        self.serial = serial
        self.settings = settings
    }

    deinit {
        notificationTimer?.cancel()
        callTimer?.cancel()
        recordingTimer?.cancel()
    }

    var filteredContacts: [PhoneContact] {
        let query = contactQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return contacts }
        return contacts.filter { $0.name.lowercased().contains(query) || $0.number.contains(query) }
    }

    var recordingFolderPath: String { settings.audioRecordingFolder }

    func refreshAll() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        await loadContacts()
        await loadMessages()
        await loadNotifications()
        await refreshCallState()
        lastLoadedAt = Date()
    }

    func loadContacts() async {
        guard let result = try? await ADB.shared.shell(
            "content query --uri content://com.android.contacts/data/phones --projection display_name:number",
            serial: serial,
            timeout: 25
        ), result.succeeded else {
            errorMessage = "读取联系人失败（部分机型限制 adb shell 读取联系人）"
            return
        }
        let parsed = Self.parseRows(result.output)
        var seen = Set<String>()
        var items: [PhoneContact] = []
        for row in parsed {
            let name = (row["display_name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let number = (row["number"] ?? "").replacingOccurrences(of: " ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !number.isEmpty else { continue }
            let key = "\(name)|\(number)"
            guard seen.insert(key).inserted else { continue }
            items.append(PhoneContact(id: key, name: name.isEmpty ? number : name, number: number))
        }
        contacts = items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        AppLog.write("phone contacts loaded=\(contacts.count)")
    }

    func loadMessages() async {
        guard let result = try? await ADB.shared.shell(
            "content query --uri content://sms --projection _id:address:body:date:type --sort \"date DESC\"",
            serial: serial,
            timeout: 25
        ), result.succeeded else {
            errorMessage = "读取短信失败（Android 可能限制 adb shell 访问短信数据库）"
            return
        }
        let rows = Self.parseRows(result.output)
        var items: [PhoneMessage] = []
        for row in rows.prefix(80) {
            let address = row["address"] ?? ""
            let body = (row["body"] ?? "").replacingOccurrences(of: "\\n", with: "\n")
            let type = Int(row["type"] ?? "1") ?? 1
            let millis = Double(row["date"] ?? "0") ?? 0
            guard !address.isEmpty, !body.isEmpty else { continue }
            let id = row["_id"] ?? UUID().uuidString
            items.append(PhoneMessage(
                id: id,
                address: address,
                body: body,
                date: Date(timeIntervalSince1970: millis / 1000.0),
                isSent: type == 2 || type == 4
            ))
        }
        messages = items
        AppLog.write("phone messages loaded=\(messages.count)")
    }

    func loadNotifications() async {
        guard let result = try? await ADB.shared.shell(
            "dumpsys notification --noredact | grep -E 'NotificationRecord\\(|android\\.title=|android\\.text=' | head -500",
            serial: serial,
            timeout: 25
        ), result.succeeded else {
            errorMessage = "读取通知失败"
            return
        }
        notifications = Self.parseNotifications(result.output)
        AppLog.write("phone notifications loaded=\(notifications.count)")
    }

    func refreshCallState() async {
        guard let result = try? await ADB.shared.shell(
            "dumpsys telephony.registry | grep -E 'mCallState=|mCallIncomingNumber=' | head -6",
            serial: serial,
            timeout: 12
        ), result.succeeded else { return }
        for line in result.output.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            if let range = text.range(of: "mCallState=") {
                let value = text[range.upperBound...].prefix { $0.isNumber }
                callState = Int(value) ?? callState
            }
            if let range = text.range(of: "mCallIncomingNumber=") {
                incomingNumber = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    func answerCall() async {
        _ = try? await ADB.shared.shell("input keyevent KEYCODE_HEADSETHOOK", serial: serial, timeout: 10)
        flash("已发送接听键")
        try? await Task.sleep(nanoseconds: 600_000_000)
        await refreshCallState()
    }

    func hangUpCall() async {
        _ = try? await ADB.shared.shell("input keyevent KEYCODE_ENDCALL", serial: serial, timeout: 10)
        flash("已挂断通话")
        try? await Task.sleep(nanoseconds: 600_000_000)
        await refreshCallState()
    }

    func appendDialDigit(_ digit: String) {
        guard dialNumber.count < 32 else { return }
        dialNumber += digit
    }

    func deleteDialDigit() {
        guard !dialNumber.isEmpty else { return }
        dialNumber.removeLast()
    }

    func clearDialNumber() {
        dialNumber = ""
    }

    func dial(_ number: String) async {
        let target = number.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? target
        let call = try? await ADB.shared.shell(
            "am start -a android.intent.action.CALL -d tel:\(encoded)",
            serial: serial,
            timeout: 12
        )
        if call?.output.contains("Error") == false || call?.output.contains("Starting: Intent") == true {
            flash("正在呼叫 \(target)")
        } else {
            _ = try? await ADB.shared.shell(
                "am start -a android.intent.action.DIAL -d tel:\(encoded)",
                serial: serial,
                timeout: 12
            )
            flash("已打开拨号盘（系统限制直接拨号）")
        }
        try? await Task.sleep(nanoseconds: 600_000_000)
        await refreshCallState()
    }

    func openSMSComposer(to rawNumber: String? = nil, body: String? = nil) async {
        let number = (rawNumber ?? replyNumber).trimmingCharacters(in: .whitespacesAndNewlines)
        let text = body ?? replyText
        guard !number.isEmpty else {
            errorMessage = "请先填写收件人号码"
            return
        }
        let escapedNumber = number.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? number
        let escapedBody = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        let command = "am start -a android.intent.action.SENDTO -d sms:\(escapedNumber) --es sms_body \"\(escapedBody)\" --ez exit_on_sent true"
        let result = try? await ADB.shared.shell(command, serial: serial, timeout: 15)
        if result?.succeeded == true {
            flash("已打开手机短信应用并填入内容，请在手机上确认发送")
            if rawNumber == nil { replyText = "" }
        } else {
            errorMessage = "无法打开短信应用：\(result?.messages.trimmed ?? "未知错误")"
        }
    }

    // MARK: - Phone audio recording

    func toggleAudioRecording() async {
        if isRecordingAudio {
            stopAudioRecording()
        } else {
            await startAudioRecording()
        }
    }

    func startAudioRecording() async {
        guard !isRecordingAudio else { return }
        let folder = settings.url(for: settings.audioRecordingFolder)
        let url = folder.appendingPathComponent(Formatters.timestampedName(prefix: "phone-audio", ext: "wav"))
        let forwarder = AudioForwarder(serial: serial)
        forwarder.onStatus = { [weak self] text in
            guard let self else { return }
            if text.contains("不可用") || text.contains("断开") {
                self.isRecordingAudio = false
                self.recordingTimer?.cancel()
                self.recordingTimer = nil
                if text.contains("不可用") { self.errorMessage = text }
            }
        }
        forwarder.onRecordingSaved = { [weak self] savedURL in
            guard let self else { return }
            self.lastRecordingURL = savedURL
            self.isRecordingAudio = false
            self.recordingTimer?.cancel()
            self.recordingTimer = nil
            self.flash("录音已保存：\(savedURL.lastPathComponent)")
            AppLog.write("phone audio recording saved=\(savedURL.path) duration=\(String(format: "%.1f", self.recordingDuration))s")
        }
        audioForwarder = forwarder
        isRecordingAudio = true
        recordingDuration = 0
        recordingStartedAt = Date()
        errorMessage = nil
        flash("正在录制手机音频…")
        recordingTimer?.cancel()
        recordingTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, self.isRecordingAudio, let start = self.recordingStartedAt else { return }
                self.recordingDuration = Date().timeIntervalSince(start)
            }
        }
        await forwarder.start(source: "mic", gain: 1.0, recordURL: url, monitor: false)
    }

    func stopAudioRecording() {
        guard isRecordingAudio else { return }
        audioForwarder?.stop()
        audioForwarder = nil
        isRecordingAudio = false
        recordingTimer?.cancel()
        recordingTimer = nil
    }

    func revealLastRecording() {
        guard let lastRecordingURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([lastRecordingURL])
    }

    func openRecordingFolder() {
        NSWorkspace.shared.open(settings.url(for: settings.audioRecordingFolder))
    }

    func startNotificationPolling() {
        notificationTimer?.cancel()
        notificationTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, self.tab == .notifications, !self.isLoading else { continue }
                await self.loadNotifications()
                await self.refreshCallState()
            }
        }
    }

    func stopNotificationPolling() {
        notificationTimer?.cancel()
        notificationTimer = nil
    }

    func startCallPolling() {
        guard callTimer == nil else { return }
        callTimer = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshCallState()
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
        }
    }

    func stopCallPolling() {
        callTimer?.cancel()
        callTimer = nil
    }

    private func flash(_ text: String) {
        statusTask?.cancel()
        statusMessage = text
        statusTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, !Task.isCancelled, self.statusMessage == text else { return }
            self.statusMessage = nil
        }
    }

    // MARK: - Parsers

    private static func parseRows(_ output: String) -> [[String: String]] {
        var rows: [[String: String]] = []
        for line in output.split(separator: "\n") {
            guard line.hasPrefix("Row:") else { continue }
            let content = line.drop(while: { $0 != " " }).trimmingCharacters(in: .whitespaces)
            guard !content.isEmpty else { continue }
            let regex = try? NSRegularExpression(pattern: "([a-zA-Z_][a-zA-Z0-9_]*)=(.*?)(?=, [a-zA-Z_][a-zA-Z0-9_]*=|$)", options: [.dotMatchesLineSeparators])
            let ns = content as NSString
            var row: [String: String] = [:]
            if let regex {
                let matches = regex.matches(in: content, range: NSRange(location: 0, length: ns.length))
                for match in matches where match.numberOfRanges >= 3 {
                    let key = ns.substring(with: match.range(at: 1))
                    let value = ns.substring(with: match.range(at: 2))
                    row[key] = value
                }
            }
            if !row.isEmpty { rows.append(row) }
        }
        return rows
    }

    private static func parseNotifications(_ output: String) -> [PhoneNotificationItem] {
        var result: [PhoneNotificationItem] = []
        var currentPackage = ""
        var currentTitle = ""
        var currentText = ""
        var index = 0
        var seen = Set<String>()

        func flush() {
            guard !currentPackage.isEmpty else { return }
            let title = cleanNotificationValue(currentTitle)
            let text = cleanNotificationValue(currentText)
            guard !title.isEmpty || !text.isEmpty else {
                currentTitle = ""
                currentText = ""
                return
            }
            let key = "\(currentPackage)|\(title)|\(text)"
            if seen.insert(key).inserted {
                index += 1
                result.append(PhoneNotificationItem(
                    id: "\(currentPackage)-\(index)",
                    package: currentPackage,
                    appName: friendlyAppName(currentPackage),
                    title: title.isEmpty ? friendlyAppName(currentPackage) : title,
                    text: text
                ))
            }
            currentTitle = ""
            currentText = ""
        }

        for line in output.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.contains("NotificationRecord(") {
                flush()
                if let range = text.range(of: "pkg=") {
                    currentPackage = String(text[range.upperBound...].prefix { $0 != " " && $0 != "," && $0 != ";" })
                }
            } else if text.contains("android.title=") {
                currentTitle = text
            } else if text.contains("android.text=") {
                currentText = text
            }
        }
        flush()
        return Array(result.prefix(40))
    }

    private static func cleanNotificationValue(_ raw: String) -> String {
        guard let equals = raw.firstIndex(of: "=") else { return raw }
        var value = String(raw[raw.index(after: equals)...])
        for prefix in ["String (", "String(", "SpannableString (", "SpannableString(", "CharSequence(", "CharSequence ("] where value.hasPrefix(prefix) {
            value.removeFirst(prefix.count)
            if value.hasSuffix(")") { value.removeLast() }
            break
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func friendlyAppName(_ package: String) -> String {
        switch package {
        case "com.tencent.mm": return "微信"
        case "com.tencent.wework": return "企业微信"
        case "com.tencent.mobileqq": return "QQ"
        case "com.eg.android.AlipayGphone": return "支付宝"
        case "com.xiaomi.xmsf", "com.miui.securitycenter": return "MIUI 系统"
        default: return package.split(separator: ".").last.map(String.init) ?? package
        }
    }

    #if DEBUG
    func loadPreview() {
        contacts = [
            PhoneContact(id: "1", name: "家人", number: "13800138000"),
            PhoneContact(id: "2", name: "同事 · 王明", number: "13912345678"),
            PhoneContact(id: "3", name: "快递员", number: "10086")
        ]
        messages = [
            PhoneMessage(id: "m1", address: "10086", body: "您本月套餐流量已使用 8.6GB，剩余 21.4GB。", date: Date().addingTimeInterval(-420), isSent: false),
            PhoneMessage(id: "m2", address: "13912345678", body: "下午三点会议室见，记得带上电脑。", date: Date().addingTimeInterval(-3600), isSent: false),
            PhoneMessage(id: "m3", address: "13912345678", body: "好的，我准时到。", date: Date().addingTimeInterval(-3200), isSent: true)
        ]
        notifications = [
            PhoneNotificationItem(id: "n1", package: "com.tencent.mm", appName: "微信", title: "王明", text: "下午三点会议室见"),
            PhoneNotificationItem(id: "n2", package: "com.tencent.wework", appName: "企业微信", title: "项目群", text: "需求评审已更新，请查看")
        ]
        tab = .contacts
        lastLoadedAt = Date()
    }
    #endif
}
