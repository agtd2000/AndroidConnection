import Foundation
import AppKit
import ImageIO
import SwiftUI

struct AndroidPhoto: Identifiable, Hashable {
    let id: Int64
    let name: String
    let dateAdded: Date
    let width: Int
    let height: Int
    let relativePath: String
    let size: Int64
    let mimeType: String

    var remotePath: String {
        var relative = relativePath
        while relative.hasPrefix("/") { relative.removeFirst() }
        if !relative.isEmpty && !relative.hasSuffix("/") { relative += "/" }
        return "/storage/emulated/0/\(relative)\(name)"
    }

    var dimensionsText: String {
        width > 0 && height > 0 ? "\(width) × \(height)" : ""
    }

    var sizeText: String { Formatters.fileSize(size) }

    var dateText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter.string(from: dateAdded)
    }
}

@MainActor
final class PhotosStore: ObservableObject {
    let serial: String
    private let adb = ADB.shared
    private let settings: SettingsStore

    @Published private(set) var photos: [AndroidPhoto] = []
    @Published var query = ""
    @Published private(set) var thumbnails: [Int64: NSImage] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var isLoaded = false
    @Published private(set) var isBackingUp = false
    @Published private(set) var backupProgress: String?
    @Published private(set) var downloadingID: Int64?
    @Published private(set) var previewingID: Int64?
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private var activeThumbnails = 0
    private var thumbnailQueue: [AndroidPhoto] = []
    private var queuedThumbnailIDs = Set<Int64>()
    private var failedThumbnailIDs = Set<Int64>()
    private var statusTask: Task<Void, Never>?
    #if DEBUG
    private var isPreview = false
    #endif

    private let thumbnailCache: URL
    private let quickLookCache: URL

    init(serial: String, settings: SettingsStore) {
        self.serial = serial
        self.settings = settings
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AndroidConnection", isDirectory: true)
        let safeSerial = serial.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        self.thumbnailCache = caches.appendingPathComponent("PhotoThumbnails/\(safeSerial)", isDirectory: true)
        self.quickLookCache = caches.appendingPathComponent("PhotoQuickLook/\(safeSerial)", isDirectory: true)
        try? FileManager.default.createDirectory(at: thumbnailCache, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: quickLookCache, withIntermediateDirectories: true)
    }

    var filteredPhotos: [AndroidPhoto] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return photos }
        return photos.filter {
            $0.name.lowercased().contains(needle)
                || $0.relativePath.lowercased().contains(needle)
                || $0.dateText.lowercased().contains(needle)
        }
    }

    // MARK: - Loading

    func load() async {
        #if DEBUG
        if isPreview { return }
        #endif
        guard !isLoading else { return }
        isLoading = true
        defer {
            isLoading = false
            isLoaded = true
        }
        do {
            let result = try await adb.shell(
                "content query --uri content://media/external/images/media --projection _id:_display_name:date_added:width:height:relative_path:_size:mime_type --sort 'date_added DESC'",
                serial: serial,
                timeout: 30
            )
            guard result.succeeded else {
                throw PhotosError.message(result.messages)
            }
            photos = Self.parsePhotos(result.output)
            thumbnails = thumbnails.filter { key, _ in photos.contains(where: { $0.id == key }) }
            failedThumbnailIDs.removeAll()
            if photos.isEmpty {
                statusMessage = "手机中没有找到照片"
                clearStatusSoon()
            }
        } catch {
            errorMessage = error.localizedDescription
            clearStatusSoon()
        }
    }

    static func parsePhotos(_ output: String) -> [AndroidPhoto] {
        let pattern = #"(_id|_display_name|date_added|width|height|relative_path|_size|size|mime_type)=(.*?)(?=, (?:_id|_display_name|date_added|width|height|relative_path|_size|size|mime_type)=|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var seen = Set<Int64>()
        var results: [AndroidPhoto] = []
        for rawLine in output.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("Row:") else { continue }
            let ns = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
            var fields: [String: String] = [:]
            for match in matches where match.numberOfRanges >= 3 {
                let key = ns.substring(with: match.range(at: 1))
                var value = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
                if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
                    value.removeFirst()
                    value.removeLast()
                }
                fields[key] = value
            }
            guard let idRaw = fields["_id"], let id = Int64(idRaw), !seen.contains(id) else { continue }
            let rawName = fields["_display_name"] ?? ""
            let name = (rawName.isEmpty || rawName == "null") ? "photo-\(id).jpg" : rawName
            let addedRaw = Double(fields["date_added"] ?? "") ?? 0
            let addedSeconds = addedRaw > 100_000_000_000 ? addedRaw / 1000.0 : addedRaw
            let photo = AndroidPhoto(
                id: id,
                name: name,
                dateAdded: Date(timeIntervalSince1970: addedSeconds),
                width: Int(fields["width"] ?? "") ?? 0,
                height: Int(fields["height"] ?? "") ?? 0,
                relativePath: {
                    let value = fields["relative_path"] ?? ""
                    return value.isEmpty || value == "null" ? "DCIM/Camera/" : value
                }(),
                size: Int64(fields["_size"] ?? fields["size"] ?? "") ?? 0,
                mimeType: {
                    let value = fields["mime_type"] ?? ""
                    return value == "null" ? "" : value
                }()
            )
            seen.insert(id)
            results.append(photo)
        }
        return results.sorted { $0.dateAdded > $1.dateAdded }
    }

    // MARK: - Thumbnails

    func requestThumbnail(for photo: AndroidPhoto) {
        if thumbnails[photo.id] != nil || failedThumbnailIDs.contains(photo.id) || queuedThumbnailIDs.contains(photo.id) {
            return
        }
        if let disk = diskThumbnail(for: photo.id) {
            thumbnails[photo.id] = disk
            return
        }
        queuedThumbnailIDs.insert(photo.id)
        thumbnailQueue.append(photo)
        pumpThumbnailQueue()
    }

    private func pumpThumbnailQueue() {
        while activeThumbnails < 3, !thumbnailQueue.isEmpty {
            let photo = thumbnailQueue.removeFirst()
            activeThumbnails += 1
            Task { [weak self] in
                let image = await self?.fetchThumbnail(for: photo)
                guard let self else { return }
                self.queuedThumbnailIDs.remove(photo.id)
                self.activeThumbnails = max(0, self.activeThumbnails - 1)
                if let image {
                    self.thumbnails[photo.id] = image
                    self.saveThumbnail(image, for: photo.id)
                } else {
                    self.failedThumbnailIDs.insert(photo.id)
                }
                self.pumpThumbnailQueue()
            }
        }
    }

    private nonisolated func fetchThumbnail(for photo: AndroidPhoto) async -> NSImage? {
        let data = await fetchImageData(for: photo)
        guard !data.isEmpty else { return nil }
        return Self.makeThumbnail(from: data, maxPixel: 420)
    }

    private nonisolated func fetchImageData(for photo: AndroidPhoto) async -> Data {
        let uri = "content://media/external/images/media/\(photo.id)"
        if let viaProvider = try? await adb.run(
            ["exec-out", "content", "read", "--uri", uri],
            serial: serial,
            timeout: 30
        ), !viaProvider.stdout.isEmpty, viaProvider.succeeded,
           let source = CGImageSourceCreateWithData(viaProvider.stdout as CFData, nil),
           CGImageSourceGetCount(source) > 0 {
            return viaProvider.stdout
        }
        if let viaPath = try? await adb.run(
            ["exec-out", "cat", photo.remotePath],
            serial: serial,
            timeout: 30
        ), !viaPath.stdout.isEmpty, viaPath.succeeded,
           let source = CGImageSourceCreateWithData(viaPath.stdout as CFData, nil),
           CGImageSourceGetCount(source) > 0 {
            return viaPath.stdout
        }
        return Data()
    }

    private nonisolated static func makeThumbnail(from data: Data, maxPixel: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    private func thumbnailURL(for id: Int64) -> URL {
        thumbnailCache.appendingPathComponent("\(id).jpg")
    }

    private func diskThumbnail(for id: Int64) -> NSImage? {
        let url = thumbnailURL(for: id)
        guard let image = NSImage(contentsOf: url) else { return nil }
        return image
    }

    private func saveThumbnail(_ image: NSImage, for id: Int64) {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else { return }
        try? jpeg.write(to: thumbnailURL(for: id), options: .atomic)
    }

    // MARK: - Preview and download

    func preview(_ photo: AndroidPhoto) async {
        guard previewingID == nil else { return }
        previewingID = photo.id
        defer { previewingID = nil }
        guard let url = await fetchFullImage(photo) else {
            flashError("无法读取照片 \(photo.name)")
            return
        }
        QuickLookController.shared.show([url])
    }

    func saveToDownloadFolder(_ photo: AndroidPhoto) async {
        guard downloadingID == nil else { return }
        downloadingID = photo.id
        defer { downloadingID = nil }
        let folder = settings.ensureDownloadFolder()
        let target = folder.appendingPathComponent(photo.name)
        do {
            let result = try await adb.run(["pull", photo.remotePath, target.path], serial: serial, timeout: 300)
            if result.succeeded {
                flashStatus("已下载到 \(target.path)")
                NSWorkspace.shared.activateFileViewerSelecting([target])
            } else {
                flashError("下载失败：\(result.messages.trimmed)")
            }
        } catch {
            flashError(error.localizedDescription)
        }
    }

    private func localFileSize(_ url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let number = attributes[.size] as? NSNumber else { return 0 }
        return number.int64Value
    }

    private func fetchFullImage(_ photo: AndroidPhoto) async -> URL? {
        let target = quickLookCache.appendingPathComponent("\(photo.id)-\(photo.name)")
        let cachedSize = localFileSize(target)
        if cachedSize > 0, photo.size == 0 || cachedSize == photo.size {
            return target
        }
        if let result = try? await adb.run(["pull", photo.remotePath, target.path], serial: serial, timeout: 300),
           result.succeeded, localFileSize(target) > 0 {
            return target
        }
        let uri = "content://media/external/images/media/\(photo.id)"
        if let result = try? await adb.run(["exec-out", "content", "read", "--uri", uri], serial: serial, timeout: 120),
           result.succeeded, !result.stdout.isEmpty {
            try? result.stdout.write(to: target, options: .atomic)
            return target
        }
        return nil
    }

    // MARK: - Backup

    func backupAll() async {
        guard !isBackingUp, !photos.isEmpty else { return }
        isBackingUp = true
        defer {
            isBackingUp = false
            backupProgress = nil
        }
        let root = settings.ensureDownloadFolder().appendingPathComponent("照片备份", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        var added = 0
        var skipped = 0
        var failed = 0
        let calendar = Calendar.current
        let total = photos.count
        for (index, photo) in photos.enumerated() {
            backupProgress = "正在备份 \(index + 1) / \(total)：\(photo.name)"
            let components = calendar.dateComponents([.year, .month], from: photo.dateAdded)
            let year = String(format: "%04d", components.year ?? 1970)
            let month = String(format: "%02d", components.month ?? 1)
            let folder = root.appendingPathComponent(year, isDirectory: true).appendingPathComponent(month, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var target = folder.appendingPathComponent(photo.name)
            if FileManager.default.fileExists(atPath: target.path) {
                let existingSize = localFileSize(target)
                if photo.size == 0 || existingSize == photo.size {
                    skipped += 1
                    continue
                }
                let base = target.deletingPathExtension().lastPathComponent
                let ext = target.pathExtension
                target = folder.appendingPathComponent("\(base)-\(photo.id)\(ext.isEmpty ? "" : ".\(ext)")")
                if FileManager.default.fileExists(atPath: target.path) {
                    skipped += 1
                    continue
                }
            }
            do {
                let result = try await adb.run(["pull", photo.remotePath, target.path], serial: serial, timeout: 300)
                if result.succeeded {
                    added += 1
                } else {
                    failed += 1
                }
            } catch {
                failed += 1
            }
        }
        let summary = "照片备份完成：新增 \(added)，跳过 \(skipped)" + (failed > 0 ? "，失败 \(failed)" : "")
        if failed > 0 {
            flashError(summary)
        } else {
            flashStatus(summary)
        }
        if added > 0 {
            NSWorkspace.shared.open(root)
        }
    }

    #if DEBUG
    func loadPreview() {
        isPreview = true
        isLoaded = true
        isLoading = false
        let now = Date()
        let seed: [(String, String, Int, Int, Int, Int64, TimeInterval)] = [
            ("IMG_20261206_230104.jpg", "DCIM/Camera/", 4080, 3060, 0, 3_842_120, -3600),
            ("IMG_20261205_184422.jpg", "DCIM/Camera/", 4080, 3060, 1, 2_910_450, -86_400),
            ("微信图片_20261204.jpg", "Pictures/WeiXin/", 1080, 2400, 2, 422_180, -2 * 86_400),
            ("Screenshot_2026-12-03.png", "DCIM/Screenshots/", 1440, 3200, 3, 1_204_800, -3 * 86_400),
            ("IMG_20261202_101934.jpg", "DCIM/Camera/", 3060, 4080, 4, 4_512_004, -4 * 86_400),
            ("旅行合照.jpg", "Pictures/Trips/", 4032, 3024, 5, 3_330_120, -6 * 86_400),
            ("IMG_20261128_220011.jpg", "DCIM/Camera/", 4080, 3060, 6, 2_781_950, -8 * 86_400),
            ("微信图片_20261125.jpg", "Pictures/WeiXin/", 1080, 1440, 7, 288_410, -11 * 86_400),
            ("IMG_20261120_152042.jpg", "DCIM/Camera/", 4080, 3060, 8, 3_112_801, -16 * 86_400),
            ("Screenshot_2026-11-18.png", "DCIM/Screenshots/", 1440, 3200, 9, 980_300, -18 * 86_400)
        ]
        photos = seed.enumerated().map { index, item in
            let date = now.addingTimeInterval(item.6)
            let id = Int64(9000 + index)
            let image = previewImage(index: item.4, width: item.2, height: item.3)
            thumbnails[id] = image
            return AndroidPhoto(
                id: id,
                name: item.0,
                dateAdded: date,
                width: item.2,
                height: item.3,
                relativePath: item.1,
                size: item.5,
                mimeType: item.0.hasSuffix(".png") ? "image/png" : "image/jpeg"
            )
        }
    }

    private func previewImage(index: Int, width: Int, height: Int) -> NSImage {
        let palettes: [[NSColor]] = [
            [NSColor(red: 0.99, green: 0.59, blue: 0.38, alpha: 1), NSColor(red: 0.92, green: 0.28, blue: 0.38, alpha: 1)],
            [NSColor(red: 0.22, green: 0.62, blue: 0.78, alpha: 1), NSColor(red: 0.12, green: 0.31, blue: 0.52, alpha: 1)],
            [NSColor(red: 0.34, green: 0.74, blue: 0.56, alpha: 1), NSColor(red: 0.10, green: 0.42, blue: 0.36, alpha: 1)],
            [NSColor(red: 0.58, green: 0.46, blue: 0.86, alpha: 1), NSColor(red: 0.30, green: 0.22, blue: 0.58, alpha: 1)],
            [NSColor(red: 0.95, green: 0.72, blue: 0.32, alpha: 1), NSColor(red: 0.83, green: 0.43, blue: 0.18, alpha: 1)]
        ]
        let colors = palettes[index % palettes.count]
        let size = NSSize(width: 600, height: 600 * CGFloat(height) / CGFloat(max(1, width)))
        let canvas = NSSize(width: max(320, size.width), height: max(320, size.width * 0.74))
        let image = NSImage(size: canvas)
        image.lockFocus()
        NSGradient(colors: colors)?.draw(in: NSRect(origin: .zero, size: canvas), angle: 38)
        let sun = NSBezierPath(ovalIn: NSRect(x: canvas.width * 0.68, y: canvas.height * 0.54, width: canvas.width * 0.18, height: canvas.width * 0.18))
        NSColor.white.withAlphaComponent(0.34).setFill()
        sun.fill()
        let hill = NSBezierPath()
        hill.move(to: NSPoint(x: 0, y: 0))
        hill.line(to: NSPoint(x: canvas.width * 0.28, y: canvas.height * 0.42))
        hill.line(to: NSPoint(x: canvas.width * 0.52, y: canvas.height * 0.20))
        hill.line(to: NSPoint(x: canvas.width * 0.78, y: canvas.height * 0.50))
        hill.line(to: NSPoint(x: canvas.width, y: canvas.height * 0.26))
        hill.line(to: NSPoint(x: canvas.width, y: 0))
        hill.close()
        NSColor.black.withAlphaComponent(0.18).setFill()
        hill.fill()
        image.unlockFocus()
        return image
    }
    #endif

    // MARK: - Status

    private func clearStatusSoon() {
        statusTask?.cancel()
        let message = statusMessage
        let error = errorMessage
        statusTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.statusMessage == message { self.statusMessage = nil }
            if self.errorMessage == error { self.errorMessage = nil }
        }
    }

    private func flashStatus(_ text: String) {
        statusTask?.cancel()
        errorMessage = nil
        statusMessage = text
        clearStatusSoon()
    }

    private func flashError(_ text: String) {
        statusTask?.cancel()
        statusMessage = nil
        errorMessage = text
        clearStatusSoon()
    }
}

private enum PhotosError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text):
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "读取照片失败" : cleaned
        }
    }
}
