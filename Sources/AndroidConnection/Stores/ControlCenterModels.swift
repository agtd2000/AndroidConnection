import Foundation

enum RingerMode: String, CaseIterable, Identifiable {
    case normal
    case vibrate
    case silent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: return "响铃"
        case .vibrate: return "振动"
        case .silent: return "静音"
        }
    }

    var icon: String {
        switch self {
        case .normal: return "bell.fill"
        case .vibrate: return "iphone.radiowaves.left.and.right"
        case .silent: return "bell.slash.fill"
        }
    }
}

struct PhoneNotification: Identifiable, Equatable {
    let id: String
    let package: String
    let title: String
    let message: String
    let postTime: Date?
    let isOngoing: Bool

    var appName: String {
        let known: [String: String] = [
            "com.tencent.mm": "微信",
            "com.tencent.mobileqq": "QQ",
            "com.ss.android.ugc.aweme": "抖音",
            "com.xingin.xhs": "小红书",
            "com.taobao.taobao": "淘宝",
            "com.jingdong.app.mall": "京东",
            "com.eg.android.AlipayGphone": "支付宝",
            "com.tencent.tim": "TIM",
            "com.netease.cloudmusic": "网易云音乐",
            "com.tencent.qqmusic": "QQ 音乐",
            "com.google.android.gm": "Gmail",
            "com.android.systemui": "系统界面",
            "com.android.settings": "设置",
            "com.miui.securitycenter": "手机管家",
            "com.android.deskclock": "时钟",
            "com.miui.weather2": "天气",
            "com.android.smspush": "短信"
        ]
        if let name = known[package] { return name }
        if package == "android" { return "Android" }
        let tail = package.split(separator: ".").last.map(String.init) ?? package
        return tail.count <= 3 ? tail.uppercased() : tail.prefix(1).uppercased() + tail.dropFirst()
    }

    var timeText: String {
        guard let postTime else { return "" }
        let delta = max(0, Date().timeIntervalSince(postTime))
        if delta < 60 { return "刚刚" }
        if delta < 3600 { return "\(Int(delta / 60)) 分钟前" }
        if delta < 86400 { return "\(Int(delta / 3600)) 小时前" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = Calendar.current.isDate(postTime, equalTo: Date(), toGranularity: .year) ? "M月d日 HH:mm" : "yyyy年M月d日"
        return formatter.string(from: postTime)
    }
}

struct NowPlaying: Equatable {
    let package: String
    let title: String
    let subtitle: String
    let isPlaying: Bool
}

enum ControlCenterParser {
    static func parseZenModeOptional(_ output: String) -> Bool? {
        let value = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = Int(value) else { return nil }
        return raw != 0
    }

    static func parseZenMode(_ output: String) -> Bool {
        parseZenModeOptional(output) ?? false
    }

    static func parseRingerModeOptional(_ output: String) -> RingerMode? {
        switch output.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "2": return .normal
        case "1": return .vibrate
        case "0": return .silent
        default: return nil
        }
    }

    static func parseRingerMode(_ output: String) -> RingerMode {
        parseRingerModeOptional(output) ?? .normal
    }

    static func parseBrightness(_ output: String) -> Double? {
        guard let raw = Double(output.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return min(100, max(0, raw / 255.0 * 100.0))
    }

    /// Parses `cmd media_session volume --stream 3 --get` or the legacy
    /// `media volume --stream 3 --get` output.
    static func parseVolume(_ output: String) -> (current: Int, maximum: Int)? {
        let patterns = [
            #"(?i)volume is\s+(-?\d+)\s+in range\s*\[\s*(-?\d+)\s*\.\.\s*(-?\d+)\s*\]"#,
            #"(?i)volume is\s+(-?\d+).*?range\s*\[\s*(-?\d+)\s*\.\.\s*(-?\d+)\s*\]"#
        ]
        for pattern in patterns {
            if let match = captures(pattern, in: output), match.count >= 3,
               let current = Int(match[0]), let maximum = Int(match[2]) {
                return (max(0, min(current, maximum)), max(1, maximum))
            }
        }
        if let match = captures(#"(?i)volume is\s+(-?\d+)"#, in: output),
           let first = match.first, let current = Int(first) {
            return (max(0, current), 15)
        }
        return nil
    }

    static func parseNotifications(_ output: String) -> [PhoneNotification] {
        let lines = output.components(separatedBy: "\n")
        var blocks: [String] = []
        var current: [String] = []
        var collecting = false
        let startPattern = #"^\s*NotificationRecord[\(\{: ]"#
        for line in lines {
            if line.range(of: startPattern, options: .regularExpression) != nil {
                if collecting, !current.isEmpty { blocks.append(current.joined(separator: "\n")) }
                current = [line]
                collecting = true
            } else if collecting {
                current.append(line)
            }
        }
        if collecting, !current.isEmpty { blocks.append(current.joined(separator: "\n")) }

        var byID: [String: PhoneNotification] = [:]
        for block in blocks {
            guard let notification = parseNotificationBlock(block) else { continue }
            // Newer dumpsys versions can list the same record more than once.
            byID[notification.id] = notification
        }
        let sorted = byID.values.sorted { lhs, rhs in
            switch (lhs.postTime, rhs.postTime) {
            case let (l?, r?): return l > r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
        }
        return Array(sorted.prefix(80))
    }

    private static func parseNotificationBlock(_ block: String) -> PhoneNotification? {
        let normalized = block
            .replacingOccurrences(of: ", android.", with: "\nandroid.")
            .replacingOccurrences(of: "{android.", with: "\nandroid.")
        var extras: [String: String] = [:]
        for rawLine in normalized.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("android."), let equals = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<equals]).trimmingCharacters(in: .whitespaces)
            let rawValue = String(line[line.index(after: equals)...])
            let value = cleanDumpValue(rawValue)
            if !value.isEmpty { extras[key] = value }
        }

        let title = firstNonEmpty(extras["android.title"], extras["android.subText"], extras["android.summaryText"])
        let message = firstNonEmpty(
            extras["android.bigText"],
            extras["android.text"],
            extras["android.summaryText"],
            extras["android.infoText"]
        )
        guard !title.isEmpty || !message.isEmpty else { return nil }

        guard let pkg = firstMatch(#"\bpkg=([^\s,}\)]+)"#, in: block)
            ?? firstMatch(#"\bpackage=([^\s,}\)]+)"#, in: block) else { return nil }
        let rawID = firstMatch(#"\bid=(-?\d+)"#, in: block) ?? "0"
        let tag = firstMatch(#"\btag=([^\s,}\)]+)"#, in: block) ?? "null"
        let postTime = parseTimestamp(
            firstMatch(#"\bpostTime=(\d{10,})"#, in: block)
            ?? firstMatch(#"\bpostTimeMs=(\d{10,})"#, in: block)
            ?? firstMatch(#"\bmCreationTimeMs=(\d{10,})"#, in: block)
            ?? firstMatch(#"\bmUpdateTimeMs=(\d{10,})"#, in: block)
            ?? firstMatch(#"\bwhen=(\d{10,})"#, in: block)
        )
        var ongoing = block.contains("isOngoing=true")
            || block.contains("ONGOING_EVENT")
        if let flagsRaw = firstMatch(#"\bflags=(0x[0-9a-fA-F]+)"#, in: block),
           let flags = UInt64(flagsRaw.dropFirst(2), radix: 16) {
            ongoing = ongoing || (flags & 0x2) != 0
        }
        let key = firstMatch(#"\bkey=([^\s,}]+)"#, in: block) ?? "\(pkg)|\(rawID)|\(tag)"
        let uniqueID = "\(key)|\(postTime?.timeIntervalSince1970 ?? 0)"
        return PhoneNotification(
            id: uniqueID,
            package: pkg,
            title: title.isEmpty ? message : title,
            message: title.isEmpty ? "" : message,
            postTime: postTime,
            isOngoing: ongoing
        )
    }

    static func parseNowPlaying(_ output: String) -> NowPlaying? {
        let lines = output.components(separatedBy: "\n")
        let startPatterns = [
            #"^\s*\d+:\s*SessionRecord\b"#,
            #"^\s*.*[A-Za-z0-9_.]+/[^\s/]+/[^\s/]+\s+\(userId=\d+\)\s*$"#
        ]
        func isStart(_ line: String) -> Bool {
            startPatterns.contains { line.range(of: $0, options: .regularExpression) != nil }
        }
        var starts: [Int] = []
        for (index, line) in lines.enumerated() where isStart(line) {
            starts.append(index)
        }
        var blocks: [String] = []
        for (offset, start) in starts.enumerated() {
            let end = offset + 1 < starts.count ? starts[offset + 1] : lines.count
            let leading = lines[start].prefix(while: { $0 == " " || $0 == "\t" }).count
            var slice = [lines[start]]
            if start + 1 < end {
                for line in lines[(start + 1)..<end] {
                    if line.trimmingCharacters(in: .whitespaces).isEmpty {
                        slice.append(line)
                        continue
                    }
                    let indentation = line.prefix(while: { $0 == " " || $0 == "\t" }).count
                    if indentation <= leading { break }
                    slice.append(line)
                }
            }
            blocks.append(slice.joined(separator: "\n"))
        }

        var candidates: [NowPlaying] = []
        for block in blocks {
            let inactive = block.range(
                of: #"(?m)^\s*(?:isActive|active)=false\s*$"#,
                options: .regularExpression
            ) != nil
            if inactive { continue }
            let active = block.range(
                of: #"(?m)^\s*(?:isActive|active)=true\s*$"#,
                options: .regularExpression
            ) != nil || block.contains("isActive=true")
            let stateRaw = firstMatch(#"(?s)PlaybackState\s*\{[^}]*?\bstate=(\d+)"#, in: block)
            let state = stateRaw.flatMap(Int.init)
            let playing = state == 3
            guard active || playing else { continue }
            guard let pkg = firstMatch(#"(?m)^\s*package=([A-Za-z0-9_.]+)"#, in: block)
                ?? firstMatch(#"\bpackage=([A-Za-z0-9_.]+)"#, in: block)
                ?? firstMatch(#"([A-Za-z0-9_.]+)/[^\s/]+/[^\s/]+\s+\(userId=\d+\)"#, in: block) else { continue }
            let description = firstMatch(
                #"(?s)MediaDescription\{(.*?)\}"#,
                in: block,
                options: [.dotMatchesLineSeparators]
            ) ?? ""
            let metadataText = description.isEmpty ? block : description
            var title = firstMatch(
                #"(?s)\btitle=(.*?)(?=,\s*(?:subtitle|description|iconUri|iconBitmap|artUri|extras|mediaId|isBrowsable|isPlayable)=|\}|\n|$)"#,
                in: metadataText,
                options: [.dotMatchesLineSeparators]
            ) ?? ""
            let subtitle = firstMatch(
                #"(?s)\bsubtitle=(.*?)(?=,\s*(?:title|description|iconUri|iconBitmap|artUri|extras|mediaId|isBrowsable|isPlayable)=|\}|\n|$)"#,
                in: metadataText,
                options: [.dotMatchesLineSeparators]
            ) ?? ""
            title = cleanDumpValue(title)
            let artist = cleanDumpValue(subtitle)
            if title.isEmpty && !playing { continue }
            let displayTitle = title.isEmpty ? "正在播放" : title
            candidates.append(NowPlaying(
                package: pkg,
                title: displayTitle,
                subtitle: artist.isEmpty ? pkg : artist,
                isPlaying: playing
            ))
        }
        return candidates.first(where: { $0.isPlaying }) ?? candidates.first
    }

    private static func firstNonEmpty(_ values: String?...) -> String {
        for value in values {
            if let value, !value.isEmpty { return value }
        }
        return ""
    }

    private static func parseTimestamp(_ raw: String?) -> Date? {
        guard let raw, let value = Double(raw) else { return nil }
        let seconds = value > 100_000_000_000 ? value / 1000.0 : value
        return Date(timeIntervalSince1970: seconds)
    }

    private static func cleanDumpValue(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Some dump lines are single-line bundles: trim a trailing comma.
        while value.hasSuffix(",") { value.removeLast() }
        if value == "null" || value == "String (null)" { return "" }
        if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
            value.removeFirst()
            value.removeLast()
        }
        if let open = value.firstIndex(of: "("), let close = value.lastIndex(of: ")"), open < close {
            let prefix = value[..<open].trimmingCharacters(in: .whitespaces)
            if !prefix.isEmpty, prefix.allSatisfy({ $0.isLetter || $0 == "." || $0 == "_" }) {
                value = String(value[value.index(after: open)..<close])
            }
        }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return value == "null" ? "" : value
    }

    private static func firstMatch(
        _ pattern: String,
        in text: String,
        options: NSRegularExpression.Options = []
    ) -> String? {
        captures(pattern, in: text, options: options)?.first
    }

    private static func captures(
        _ pattern: String,
        in text: String,
        options: NSRegularExpression.Options = []
    ) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        var result: [String] = []
        for group in 1..<match.numberOfRanges {
            let r = match.range(at: group)
            if r.location != NSNotFound, let swiftRange = Range(r, in: text) {
                result.append(String(text[swiftRange]))
            } else {
                result.append("")
            }
        }
        return result
    }
}
