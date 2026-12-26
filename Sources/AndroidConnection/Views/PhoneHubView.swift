import SwiftUI
import AppKit

struct PhoneHubView: View {
    @ObservedObject var store: PhoneHubStore
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            tabBar
            Divider()
            content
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
        .overlay(alignment: .top) {
            if store.callState == 1 {
                HStack(spacing: 12) {
                    Image(systemName: "phone.arrow.down.left.circle.fill")
                        .font(Theme.font(size: 24))
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("来电响铃")
                            .font(Theme.font(size: 13, weight: .bold))
                        Text(store.incomingNumber.isEmpty ? "手机正在响铃，可在应用内接听" : "来电：\(store.incomingNumber)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("接听") {
                        Task { await store.answerCall() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    Button("挂断") {
                        Task { await store.hangUpCall() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.danger)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.regularMaterial)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.green.opacity(0.4), lineWidth: 1))
                )
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
            }
        }
        .onAppear {
            if store.lastLoadedAt == nil {
                Task { await store.refreshAll() }
            }
            if store.tab == .notifications { store.startNotificationPolling() }
            store.startCallPolling()
        }
        .onDisappear {
            store.stopNotificationPolling()
            store.stopCallPolling()
        }
        .onChange(of: store.tab) { tab in
            if tab == .notifications {
                store.startNotificationPolling()
                Task { await store.loadNotifications() }
            } else {
                store.stopNotificationPolling()
            }

        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("手机助手")
                    .font(Theme.font(size: 24, weight: .bold, design: .rounded))
                Text("\(model.device?.displayName ?? "设备") · 联系人、短信、应用通知、通话与手机录音")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if store.isLoading {
                ProgressView().controlSize(.small)
            }
            Button {
                Task { await store.refreshAll() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(store.isLoading)
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PhoneHubTab.allCases) { tab in
                    Button {
                        store.tab = tab
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.icon)
                                .font(Theme.font(size: 11.5, weight: .semibold))
                            Text(tab.title)
                                .font(Theme.font(size: 12.5, weight: .semibold))
                            if tab == .contacts && !store.contacts.isEmpty {
                                Text("\(store.contacts.count)")
                                    .font(Theme.font(size: 10, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.white.opacity(0.16)))
                            }
                        }
                        .foregroundStyle(store.tab == tab ? Color.white : Color.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            Capsule().fill(store.tab == tab ? Theme.accent : Color.primary.opacity(0.055))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch store.tab {
        case .contacts: contactsTab
        case .messages: messagesTab
        case .notifications: notificationsTab
        case .calls: callsTab
        case .recorder: recorderTab
        }
    }

    // MARK: - Contacts

    private var contactsTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索姓名或号码", text: $store.contactQuery)
                    .textFieldStyle(.plain)
                    .font(Theme.font(size: 13))
                if !store.contactQuery.isEmpty {
                    Button {
                        store.contactQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Text("\(store.filteredContacts.count) 位联系人")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
            .padding(.horizontal, 24)
            .padding(.top, 14)

            ScrollView {
                if store.filteredContacts.isEmpty {
                    emptyState(
                        icon: "person.crop.circle.badge.questionmark",
                        title: store.isLoading ? "正在读取联系人…" : "没有联系人",
                        detail: "点击右上角「刷新」重新读取；部分系统会限制 adb shell 访问联系人数据库。"
                    )
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(store.filteredContacts) { contact in
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle().fill(Theme.accent.opacity(0.16))
                                    Text(String(contact.name.prefix(1)))
                                        .font(Theme.font(size: 14, weight: .bold, design: .rounded))
                                        .foregroundStyle(Theme.accent)
                                }
                                .frame(width: 36, height: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(contact.name)
                                        .font(Theme.font(size: 13.5, weight: .semibold))
                                    Text(contact.number)
                                        .font(Theme.font(size: 11.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    Task { await store.dial(contact.number) }
                                } label: {
                                    Label("拨打", systemImage: "phone.fill")
                                }
                                .buttonStyle(SecondaryButtonStyle())
                                .controlSize(.small)
                                Button {
                                    Task { await store.openSMSComposer(to: contact.number, body: "") }
                                } label: {
                                    Label("短信", systemImage: "message.fill")
                                }
                                .buttonStyle(SecondaryButtonStyle())
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                }
            }
        }
    }

    // MARK: - Messages

    private var messagesTab: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("回复短信")
                        .font(Theme.font(size: 12, weight: .semibold))
                    TextField("收件人号码", text: $store.replyNumber)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.font(size: 12, design: .monospaced))
                        .frame(width: 170)
                    TextField("输入短信内容…", text: $store.replyText)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.font(size: 12.5))
                    Button {
                        Task { await store.openSMSComposer() }
                    } label: {
                        Label("打开短信应用", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(store.replyNumber.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("受 Android 权限限制，ADB 无法静默发送短信；点击后会在手机上打开系统短信应用并预填号码与内容，请确认后点击发送。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ScrollView {
                if store.messages.isEmpty {
                    emptyState(
                        icon: "message.badge",
                        title: store.isLoading ? "正在读取短信…" : "没有短信",
                        detail: "点击右上角「刷新」重新读取。Android 对 adb shell 读取短信数据库有权限限制，部分机型可能返回空或拒绝访问。"
                    )
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(store.messages) { message in
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(spacing: 8) {
                                    Image(systemName: message.isSent ? "arrow.up.message.fill" : "message.fill")
                                        .font(Theme.font(size: 11))
                                        .foregroundStyle(message.isSent ? Theme.accent : Color.secondary)
                                    Text(message.isSent ? "发送给 \(message.address)" : message.address)
                                        .font(Theme.font(size: 12, weight: .semibold, design: .monospaced))
                                    Spacer()
                                    Text(formattedDate(message.date))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    if !message.isSent {
                                        Button("回复") {
                                            store.replyNumber = message.address
                                        }
                                        .buttonStyle(.plain)
                                        .font(Theme.font(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.accent)
                                    }
                                }
                                Text(message.body)
                                    .font(Theme.font(size: 13))
                                    .foregroundStyle(.primary.opacity(0.9))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(13)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(message.isSent ? Theme.accent.opacity(0.08) : Color.primary.opacity(0.035))
                            )
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 18)
                }
            }
        }
    }

    // MARK: - Notifications

    private var notificationsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "bell.badge")
                        .foregroundStyle(Theme.accent)
                    Text("自动轮询手机通知（每 5 秒），可捕获微信、企业微信及其他应用当前展示的通知。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        Task { await store.loadNotifications() }
                    } label: {
                        Label("立即刷新", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .controlSize(.small)
                }
                .padding(.horizontal, 24)
                .padding(.top, 14)

                if store.notifications.isEmpty {
                    emptyState(
                        icon: "bell.slash",
                        title: store.isLoading ? "正在读取通知…" : "当前没有捕获到通知",
                        detail: "保持手机解锁并通过 USB / Wi-Fi 连接；收到新的微信、企业微信等通知后会自动出现在这里。通知被清除后将从列表消失。"
                    )
                } else {
                    LazyVStack(spacing: 9) {
                        ForEach(store.notifications) { note in
                            HStack(alignment: .top, spacing: 11) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(Theme.accent.opacity(0.14))
                                    Image(systemName: note.package == "com.tencent.mm" || note.package == "com.tencent.wework" ? "bubble.left.and.bubble.right.fill" : "app.badge")
                                        .font(Theme.font(size: 13))
                                        .foregroundStyle(Theme.accent)
                                }
                                .frame(width: 34, height: 34)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(note.appName)
                                            .font(Theme.font(size: 11, weight: .semibold))
                                            .foregroundStyle(Theme.accent)
                                        Text(note.title)
                                            .font(Theme.font(size: 13, weight: .semibold))
                                            .lineLimit(1)
                                    }
                                    if !note.text.isEmpty {
                                        Text(note.text)
                                            .font(Theme.font(size: 12.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(3)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Text(note.package)
                                        .font(Theme.font(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
                        }
                    }
                    .padding(.horizontal, 24)
                }

                Text("说明：本应用通过 adb 读取系统通知快照，不安装通知监听服务；手机断开连接或通知被清除后无法保留历史内容。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 18)
            }
        }
    }

    // MARK: - Calls

    private var callsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(callStateColor.opacity(0.16))
                            Image(systemName: callStateIcon)
                                .font(Theme.font(size: 20, weight: .semibold))
                                .foregroundStyle(callStateColor)
                        }
                        .frame(width: 50, height: 50)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(callStateTitle)
                                .font(Theme.font(size: 17, weight: .bold, design: .rounded))
                            if !store.incomingNumber.isEmpty {
                                Text("来电号码：\(store.incomingNumber)")
                                    .font(Theme.font(size: 12, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("通过 adb 读取手机通话状态")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button {
                            Task { await store.refreshCallState() }
                        } label: {
                            Label("刷新状态", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                    HStack(spacing: 10) {
                        Button {
                            Task { await store.answerCall() }
                        } label: {
                            Label("接听", systemImage: "phone.arrow.down.left")
                                .frame(maxWidth: 120)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.green)
                        Button {
                            Task { await store.hangUpCall() }
                        } label: {
                            Label("挂断", systemImage: "phone.down.fill")
                                .frame(maxWidth: 120)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.danger)
                    }
                    .controlSize(.large)
                }
                .card()

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "拨号盘", subtitle: "点击数字键输入号码，不使用手动文本输入")
                    HStack {
                        Spacer(minLength: 0)
                        VStack(spacing: 10) {
                            HStack(spacing: 8) {
                                Text(store.dialNumber.isEmpty ? "请输入号码" : store.dialNumber)
                                    .font(Theme.font(size: 20, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(store.dialNumber.isEmpty ? Color.secondary.opacity(0.6) : Color.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.6)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                if !store.dialNumber.isEmpty {
                                    Button {
                                        store.clearDialNumber()
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("清空号码")
                                }
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 42)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                            )

                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 56), spacing: 8), count: 3), spacing: 8) {
                                ForEach(Self.dialKeys, id: \.self) { key in
                                    Button {
                                        store.appendDialDigit(key)
                                    } label: {
                                        Text(key)
                                            .font(Theme.font(size: 20, weight: .semibold, design: .rounded))
                                            .foregroundStyle(.primary)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 42)
                                            .background(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .fill(Color.primary.opacity(0.06))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            HStack(spacing: 8) {
                                Button {
                                    store.deleteDialDigit()
                                } label: {
                                    Image(systemName: "delete.left.fill")
                                        .frame(width: 36, height: 30)
                                }
                                .buttonStyle(SecondaryButtonStyle())
                                .disabled(store.dialNumber.isEmpty)
                                .help("删除最后一位")

                                Button {
                                    Task { await store.dial(store.dialNumber) }
                                } label: {
                                    Label("呼叫", systemImage: "phone.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                                .disabled(store.dialNumber.trimmingCharacters(in: .whitespaces).isEmpty)

                                Button {
                                    Task { await store.hangUpCall() }
                                } label: {
                                    Label("挂断", systemImage: "phone.down.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Theme.danger)
                                .help("挂断当前通话")
                            }
                        }
                        .frame(width: 300)
                        Spacer(minLength: 0)
                    }
                    Text("使用拨号盘输入号码；点击「呼叫」调用系统 CALL Intent（若系统限制 shell 直接拨号，将自动回退打开拨号盘）。来电或通话中可点击「挂断」结束通话。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .card()

                VStack(alignment: .leading, spacing: 8) {
                    Label("关于「通过 Mac 通话」的限制", systemImage: "exclamationmark.triangle.fill")
                        .font(Theme.font(size: 12.5, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text("接听、挂断、来电状态与联系人已通过 adb 实现。但 Android 与 scrcpy 不提供向蜂窝通话上行注入 Mac 麦克风音频的接口——没有 root 或系统级配套 App 时，无法把 Mac 麦克风作为手机通话麦克风；投屏音频只能单向采集手机声音。因此当前版本支持响铃提示、接听/挂断、拨号与联系人查看，暂不支持用 Mac 麦克风双向通话。来电铃声可通过投屏「转发手机播放声音到 Mac」听到。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .card()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
    }

    private var callStateTitle: String {
        switch store.callState {
        case 1: return "来电响铃中"
        case 2: return "通话中"
        default: return "当前无通话"
        }
    }

    private var callStateIcon: String {
        switch store.callState {
        case 1: return "phone.arrow.down.left"
        case 2: return "phone.fill"
        default: return "phone"
        }
    }

    private var callStateColor: Color {
        switch store.callState {
        case 1: return .green
        case 2: return Theme.accent
        default: return .secondary
        }
    }

    // MARK: - Recorder

    private var recorderTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(store.isRecordingAudio ? Color.red.opacity(0.14) : Theme.accent.opacity(0.12))
                        Image(systemName: store.isRecordingAudio ? "waveform.circle.fill" : "mic.circle")
                            .font(Theme.font(size: 42))
                            .foregroundStyle(store.isRecordingAudio ? Color.red : Theme.accent)
                    }
                    .frame(width: 88, height: 88)
                    Text(formattedDuration(store.recordingDuration))
                        .font(Theme.font(size: 34, weight: .bold, design: .monospaced))
                    Text(store.isRecordingAudio ? "正在录制手机麦克风（WAV · 48 kHz · 立体声）" : "录制手机麦克风音频到 Mac")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button {
                            Task { await store.toggleAudioRecording() }
                        } label: {
                            Label(store.isRecordingAudio ? "停止并保存" : "开始录音",
                                  systemImage: store.isRecordingAudio ? "stop.fill" : "record.circle")
                                .frame(minWidth: 130)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(store.isRecordingAudio ? Theme.danger : Theme.accent)
                        .controlSize(.large)
                        if let url = store.lastRecordingURL {
                            Button {
                                store.revealLastRecording()
                            } label: {
                                Label("最近录音", systemImage: "waveform.badge.magnifyingglass")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                            .help(url.path)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .card()

                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "保存位置", subtitle: "手机录音将保存为 WAV 文件")
                    HStack(spacing: 10) {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(store.recordingFolderPath)
                            .font(Theme.font(size: 11.5, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("打开文件夹") {
                            store.openRecordingFolder()
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                    Text("可在「设置 → 文件与传输 → 手机录音保存位置」中修改保存目录。录音通过 scrcpy 采集手机麦克风原始 PCM 并写入标准 WAV 文件；录制时不会再从 Mac 扬声器播放，避免啸叫。若手机麦克风被电话或其他应用占用，系统可能返回静音。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .card()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
    }

    private func emptyState(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(Theme.font(size: 32))
                .foregroundStyle(.secondary.opacity(0.7))
            Text(title)
                .font(Theme.font(size: 14, weight: .semibold))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }

    private static let dialKeys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]

    private func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private func formattedDuration(_ value: TimeInterval) -> String {
        let total = Int(value)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
