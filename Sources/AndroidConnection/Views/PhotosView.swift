import SwiftUI
import AppKit

struct PhotosView: View {
    @ObservedObject var store: PhotosStore
    @EnvironmentObject private var model: AppModel

    private let columns = [GridItem(.adaptive(minimum: 172, maximum: 230), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            if !store.isLoaded {
                Task { await store.load() }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("照片")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("\(model.device?.displayName ?? "设备") · \(store.photos.count) 张照片 · 点击预览，可下载或增量备份到「照片备份」")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if store.isLoading {
                    ProgressView().controlSize(.small)
                }
                Button {
                    Task { await store.load() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(store.isLoading || store.isBackingUp)

                Button {
                    Task { await store.backupAll() }
                } label: {
                    Label(store.isBackingUp ? "正在备份…" : "备份新照片", systemImage: "square.and.arrow.down.on.square")
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(store.isLoading || store.isBackingUp || store.photos.isEmpty)
                .help("按年和月把新照片复制到下载文件夹的「照片备份」，已有照片会跳过，不会删除任何文件")
            }

            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("搜索文件名、相册或日期", text: $store.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .frame(maxWidth: 340)

                if store.isBackingUp, let progress = store.backupProgress {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(progress)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Theme.accent.opacity(0.10)))
                }
                Spacer()
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var content: some View {
        ZStack {
            if store.isLoading && store.photos.isEmpty {
                ProgressView("正在读取手机相册…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.filteredPhotos.isEmpty {
                EmptyStateView(
                    icon: "photo.on.rectangle.angled",
                    title: store.photos.isEmpty ? "没有找到照片" : "没有匹配的照片",
                    message: store.photos.isEmpty
                        ? "手机相册中暂时没有图片。拍张照片后再点刷新试试。"
                        : "换一个关键词，或清空搜索条件。",
                    actionTitle: store.photos.isEmpty ? "刷新" : nil,
                    action: store.photos.isEmpty ? { Task { await store.load() } } : nil
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(store.filteredPhotos) { photo in
                            PhotoCard(store: store, photo: photo)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 4)
                    .padding(.bottom, 26)
                }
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
}

private struct PhotoCard: View {
    @ObservedObject var store: PhotosStore
    let photo: AndroidPhoto
    @StateObject private var hover = HoverState()

    private var image: NSImage? { store.thumbnails[photo.id] }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [Color.primary.opacity(0.07), Color.primary.opacity(0.035)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Image(systemName: "photo")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(.secondary.opacity(0.65))
                    }
                }

                if hover.isHovered {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.55)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                }

                if store.previewingID == photo.id {
                    ProgressView()
                        .controlSize(.small)
                        .padding(9)
                        .background(.regularMaterial, in: Circle())
                }

                if hover.isHovered {
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            if !photo.dimensionsText.isEmpty {
                                Text(photo.dimensionsText)
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(.black.opacity(0.34)))
                            }
                            Spacer()
                            Button {
                                Task { await store.saveToDownloadFolder(photo) }
                            } label: {
                                if store.downloadingID == photo.id {
                                    ProgressView()
                                        .controlSize(.small)
                                        .frame(width: 24, height: 24)
                                } else {
                                    Image(systemName: "arrow.down.circle.fill")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
                                        .frame(width: 24, height: 24)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(store.downloadingID != nil)
                            .help("下载到下载文件夹")
                        }
                        .padding(10)
                    }
                }
            }
            .frame(height: 148)
            .frame(maxWidth: .infinity)
            .clipped()

            VStack(alignment: .leading, spacing: 3) {
                Text(photo.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    Text(shortDate)
                    Text("·")
                    Text(photo.sizeText)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(hover.isHovered ? 0.18 : 0.07), lineWidth: 1)
        )
        .shadow(color: .black.opacity(hover.isHovered ? 0.10 : 0.03), radius: hover.isHovered ? 10 : 4, y: hover.isHovered ? 4 : 2)
        .scaleEffect(hover.isHovered ? 1.012 : 1)
        .animation(.easeOut(duration: 0.14), value: hover.isHovered)
        .onHover { hover.isHovered = $0 }
        .onTapGesture {
            Task { await store.preview(photo) }
        }
        .onAppear {
            store.requestThumbnail(for: photo)
        }
        .contextMenu {
            Button("预览") { Task { await store.preview(photo) } }
            Button("下载到下载文件夹") { Task { await store.saveToDownloadFolder(photo) } }
            Divider()
            Button("复制文件名") { copy(photo.name) }
            Button("复制手机路径") { copy(photo.remotePath) }
        }
        .help("\(photo.remotePath)\n\(photo.dateText)")
    }

    private var shortDate: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = Calendar.current.isDate(photo.dateAdded, equalTo: Date(), toGranularity: .year) ? "M月d日" : "yyyy年M月"
        return formatter.string(from: photo.dateAdded)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
