import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ClipboardView: View {
    @ObservedObject var store: ClipboardStore
    @EnvironmentObject private var model: AppModel

    @StateObject private var ui = ClipboardUIState()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header

                HStack(alignment: .top, spacing: 16) {
                    outgoingCard
                    incomingCard
                }

                filesCard
                linksCard
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .background(Color.clear)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.accent.opacity(ui.dropTargeted ? 0.8 : 0), lineWidth: 2)
                .padding(10)
        )
        .animation(.easeOut(duration: 0.15), value: ui.dropTargeted)
        .onDrop(of: [UTType.fileURL.identifier, UTType.image.identifier], isTargeted: $ui.dropTargeted) { providers in
            handleDrop(providers)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("剪贴板与链接")
                    .font(Theme.font(size: 24, weight: .bold, design: .rounded))
                Text("在 Mac 与 \(model.device?.displayName ?? "手机") 之间接力文本、图片与文件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            SettingToggle(title: "自动发送 Mac 剪贴板", isOn: $store.autoSync)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.callout)
        }
    }

    private var outgoingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(title: "Mac → 手机", subtitle: "发送到当前输入框")
                Spacer()
                Button {
                    store.copyOutgoingFromMac()
                } label: {
                    Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
            }

            TextEditor(text: $store.outgoingText)
                .font(Theme.font(size: 12.5))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 150)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                )

            HStack {
                Text("\(store.outgoingText.count) 个字符 · 中文与 emoji 通过控制通道粘贴")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button {
                    Task { await store.send() }
                } label: {
                    Label("发送到手机", systemImage: "paperplane.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(store.outgoingText.trimmed.isEmpty)
            }

            if !store.history.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("最近发送")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(store.history, id: \.self) { item in
                        Button {
                            store.outgoingText = item
                        } label: {
                            Text(item)
                                .font(Theme.font(size: 11))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.035)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var incomingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(title: "手机 → Mac", subtitle: "读取手机剪贴板")
                Spacer()
                Button {
                    Task { await store.fetchIncoming() }
                } label: {
                    Label("读取", systemImage: "arrow.down.doc")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
            }

            ScrollView {
                Text(store.incomingText.isEmpty ? "尚未读取。控制通道会自动同步手机复制的内容；也可点击“读取”。" : store.incomingText)
                    .font(Theme.font(size: 12.5))
                    .foregroundStyle(store.incomingText.isEmpty ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(8)
            }
            .frame(minHeight: 150)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )

            HStack {
                Text("提示：手机复制后会自动同步到 Mac；无需在手机输入框里手动回传")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button {
                    store.copyIncomingToMac()
                } label: {
                    Label("复制到 Mac", systemImage: "doc.on.doc")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(store.incomingText.isEmpty)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var filesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(title: "文件与图片", subtitle: "发送到手机 Download，也可以直接拖入窗口")
                Spacer()
                Button {
                    chooseFiles()
                } label: {
                    Label("选择文件", systemImage: "folder.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                Button {
                    _ = store.addPastedImage()
                } label: {
                    Label("从剪贴板添加", systemImage: "photo.on.rectangle")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
            }

            dropZone

            if !store.attachments.isEmpty {
                VStack(spacing: 6) {
                    ForEach(store.attachments, id: \.self) { url in
                        attachmentRow(url)
                    }
                }
            }

            HStack {
                Text(store.transferStatus ?? "支持图片、文档、压缩包等单个文件；多选会依次发送。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                if !store.attachments.isEmpty {
                    Button("清空") { store.clearAttachments() }
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await store.sendAttachments() }
                    } label: {
                        Label("发送到手机", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(store.isTransferring)
                }
            }
        }
        .card()
    }

    private var dropZone: some View {
        HStack(spacing: 10) {
            Image(systemName: store.isTransferring ? "arrow.up.circle" : "arrow.down.doc")
                .font(Theme.font(size: 18, weight: .medium))
                .foregroundStyle(ui.dropTargeted ? Theme.accent : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.isTransferring ? (store.transferStatus ?? "正在发送…") : "拖入文件或图片，松手即发送")
                    .font(.callout.weight(.medium))
                Text("也可以点击“选择文件”或从剪贴板取图，稍后统一发送")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if store.isTransferring { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ui.dropTargeted ? Theme.accent.opacity(0.09) : Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .foregroundStyle(ui.dropTargeted ? Theme.accent.opacity(0.8) : Color.primary.opacity(0.14))
        )
    }

    private func attachmentRow(_ url: URL) -> some View {
        HStack(spacing: 9) {
            attachmentThumbnail(url)
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent)
                    .font(Theme.font(size: 11.5, weight: .medium))
                    .lineLimit(1)
                if let size = fileSize(url) {
                    Text(size)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
            Button {
                store.removeAttachment(url)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .disabled(store.isTransferring)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.035)))
    }

    @ViewBuilder
    private func attachmentThumbnail(_ url: URL) -> some View {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .image) == true, let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 5))
        } else {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 30, height: 30)
        }
    }

    private func fileSize(_ url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let bytes = values.fileSize else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.item]
        panel.prompt = "加入"
        guard panel.runModal() == .OK else { return }
        store.addAttachments(panel.urls)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        final class Box {
            var urls: [URL] = []
            var images: [Data] = []
            let lock = NSLock()
        }
        let box = Box()
        let group = DispatchGroup()

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    var url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let value = item as? URL {
                        url = value
                    }
                    if let url {
                        box.lock.lock(); box.urls.append(url); box.lock.unlock()
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                group.enter()
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    defer { group.leave() }
                    if let data {
                        box.lock.lock(); box.images.append(data); box.lock.unlock()
                    }
                }
            }
        }

        group.notify(queue: .main) {
            guard !box.urls.isEmpty || !box.images.isEmpty else { return }
            for data in box.images { _ = store.addImageData(data) }
            if !box.urls.isEmpty { store.addAttachments(box.urls) }
            Task { await store.sendAttachments() }
        }
        return true
    }

    private var linksCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "链接接力", subtitle: "在手机上打开 Mac 里的网址")

            if store.detectedLinks.isEmpty {
                Text("在 Mac 或手机剪贴板中复制链接后，会自动显示在这里。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(store.detectedLinks, id: \.self) { link in
                    HStack(spacing: 9) {
                        Image(systemName: "link")
                            .font(Theme.font(size: 11))
                            .foregroundStyle(Theme.accent)
                        Text(link)
                            .font(Theme.font(size: 11.5, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("在手机打开") {
                            Task { await store.openLinkOnPhone(link) }
                        }
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.035)))
                }
            }
        }
        .card()
    }

}

@MainActor
final class ClipboardUIState: ObservableObject {
    @Published var dropTargeted = false
}
