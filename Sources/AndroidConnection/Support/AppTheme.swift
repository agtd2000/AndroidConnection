import SwiftUI
import AppKit
import Combine
import CoreText

struct ThemePalette: Equatable {
    let accent: Color
    let accentDeep: Color
    let highlight: Color
    let soft: Color
    let ambientA: Color
    let ambientB: Color
}

enum AppTheme: String, CaseIterable, Identifiable {
    case aurora
    case bloom
    case ocean
    case amber
    case graphite
    case hive
    case glass
    case fluent
    case amoled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aurora: return "极光"
        case .bloom: return "花漾"
        case .ocean: return "深海"
        case .amber: return "琥珀"
        case .graphite: return "石墨"
        case .hive: return "蜂巢"
        case .glass: return "玻璃"
        case .fluent: return "Fluent"
        case .amoled: return "纯黑"
        }
    }

    var subtitle: String {
        switch self {
        case .aurora: return "青绿与海蓝"
        case .bloom: return "玫瑰与紫罗兰"
        case .ocean: return "清澈钴蓝"
        case .amber: return "暖橙与金色"
        case .graphite: return "冷灰与石板蓝"
        case .hive: return "蜂蜜与炭黑"
        case .glass: return "通透蓝紫渐变"
        case .fluent: return "Windows 11 蓝"
        case .amoled: return "纯黑 OLED"
        }
    }

    var icon: String {
        switch self {
        case .aurora: return "sparkles"
        case .bloom: return "camera.macro"
        case .ocean: return "water.waves"
        case .amber: return "sun.horizon.fill"
        case .graphite: return "square.stack.3d.up.fill"
        case .hive: return "hexagon.fill"
        case .glass: return "rectangle.on.rectangle.angled"
        case .fluent: return "square.grid.2x2.fill"
        case .amoled: return "circle.inset.filled"
        }
    }

    var palette: ThemePalette {
        switch self {
        case .aurora:
            return ThemePalette(
                accent: Color(red: 0.18, green: 0.68, blue: 0.61),
                accentDeep: Color(red: 0.09, green: 0.42, blue: 0.60),
                highlight: Color(red: 0.42, green: 0.84, blue: 0.78),
                soft: Color(red: 0.82, green: 0.95, blue: 0.93),
                ambientA: Color(red: 0.18, green: 0.68, blue: 0.61),
                ambientB: Color(red: 0.09, green: 0.42, blue: 0.60)
            )
        case .bloom:
            return ThemePalette(
                accent: Color(red: 0.88, green: 0.31, blue: 0.53),
                accentDeep: Color(red: 0.54, green: 0.22, blue: 0.68),
                highlight: Color(red: 0.98, green: 0.58, blue: 0.71),
                soft: Color(red: 0.99, green: 0.87, blue: 0.92),
                ambientA: Color(red: 0.92, green: 0.36, blue: 0.56),
                ambientB: Color(red: 0.55, green: 0.28, blue: 0.78)
            )
        case .ocean:
            return ThemePalette(
                accent: Color(red: 0.15, green: 0.48, blue: 0.88),
                accentDeep: Color(red: 0.10, green: 0.25, blue: 0.64),
                highlight: Color(red: 0.34, green: 0.71, blue: 0.96),
                soft: Color(red: 0.85, green: 0.92, blue: 1.00),
                ambientA: Color(red: 0.18, green: 0.52, blue: 0.94),
                ambientB: Color(red: 0.14, green: 0.23, blue: 0.68)
            )
        case .amber:
            return ThemePalette(
                accent: Color(red: 0.92, green: 0.53, blue: 0.16),
                accentDeep: Color(red: 0.74, green: 0.31, blue: 0.11),
                highlight: Color(red: 0.99, green: 0.76, blue: 0.36),
                soft: Color(red: 1.00, green: 0.93, blue: 0.84),
                ambientA: Color(red: 0.95, green: 0.58, blue: 0.20),
                ambientB: Color(red: 0.78, green: 0.28, blue: 0.18)
            )
        case .graphite:
            return ThemePalette(
                accent: Color(red: 0.40, green: 0.46, blue: 0.58),
                accentDeep: Color(red: 0.19, green: 0.23, blue: 0.34),
                highlight: Color(red: 0.62, green: 0.68, blue: 0.78),
                soft: Color(red: 0.89, green: 0.91, blue: 0.95),
                ambientA: Color(red: 0.43, green: 0.49, blue: 0.60),
                ambientB: Color(red: 0.20, green: 0.24, blue: 0.35)
            )
        case .hive:
            return ThemePalette(
                accent: Color(red: 0.95, green: 0.68, blue: 0.12),
                accentDeep: Color(red: 0.56, green: 0.36, blue: 0.04),
                highlight: Color(red: 1.00, green: 0.83, blue: 0.38),
                soft: Color(red: 1.00, green: 0.95, blue: 0.82),
                ambientA: Color(red: 0.96, green: 0.70, blue: 0.16),
                ambientB: Color(red: 0.42, green: 0.26, blue: 0.06)
            )
        case .glass:
            return ThemePalette(
                accent: Color(red: 0.25, green: 0.63, blue: 0.96),
                accentDeep: Color(red: 0.38, green: 0.38, blue: 0.88),
                highlight: Color(red: 0.58, green: 0.86, blue: 1.00),
                soft: Color(red: 0.88, green: 0.95, blue: 1.00),
                ambientA: Color(red: 0.30, green: 0.72, blue: 0.98),
                ambientB: Color(red: 0.48, green: 0.35, blue: 0.92)
            )
        case .fluent:
            return ThemePalette(
                accent: Color(red: 0.00, green: 0.47, blue: 0.83),
                accentDeep: Color(red: 0.00, green: 0.28, blue: 0.60),
                highlight: Color(red: 0.30, green: 0.70, blue: 1.00),
                soft: Color(red: 0.86, green: 0.93, blue: 1.00),
                ambientA: Color(red: 0.05, green: 0.52, blue: 0.90),
                ambientB: Color(red: 0.03, green: 0.25, blue: 0.62)
            )
        case .amoled:
            return ThemePalette(
                accent: Color(red: 0.33, green: 0.64, blue: 1.00),
                accentDeep: Color(red: 0.16, green: 0.30, blue: 0.72),
                highlight: Color(red: 0.55, green: 0.82, blue: 1.00),
                soft: Color(red: 0.86, green: 0.92, blue: 1.00),
                ambientA: Color.black,
                ambientB: Color.black
            )
        }
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var nsAppearanceName: NSAppearance.Name? {
        switch self {
        case .system: return nil
        case .light: return .aqua
        case .dark: return .darkAqua
        }
    }
}

enum UIScale: String, CaseIterable, Identifiable {
    case s60, s80, s100, s110, s125, s150

    var id: String { rawValue }

    var title: String {
        switch self {
        case .s60: return "60%"
        case .s80: return "80%"
        case .s100: return "100%"
        case .s110: return "110%"
        case .s125: return "125%"
        case .s150: return "150%"
        }
    }

    var factor: CGFloat {
        switch self {
        case .s60: return 0.60
        case .s80: return 0.80
        case .s100: return 1.00
        case .s110: return 1.10
        case .s125: return 1.25
        case .s150: return 1.50
        }
    }
}

enum TextSizeOption: String, CaseIterable, Identifiable {
    case standard
    case large
    case larger
    case small
    case smaller

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "默认"
        case .large: return "大"
        case .larger: return "更大"
        case .small: return "小"
        case .smaller: return "更小"
        }
    }

    var factor: CGFloat {
        switch self {
        case .standard: return 1.00
        case .large: return 1.14
        case .larger: return 1.28
        case .small: return 0.90
        case .smaller: return 0.82
        }
    }
}

enum FontChoice: String, CaseIterable, Identifiable {
    case standard
    case system
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "默认"
        case .system: return "跟随系统"
        case .custom: return "更多"
        }
    }
}

final class ThemeRuntime: ObservableObject {
    static let shared = ThemeRuntime()
    @Published var theme: AppTheme = .aurora
    @Published var palette: ThemePalette = AppTheme.aurora.palette
    @Published var uiScale: CGFloat = 1
    @Published var textScale: CGFloat = 1
    @Published var fontChoice: FontChoice = .standard
    @Published var customFontName: String?

    private init() {}

    func configure(theme: AppTheme, uiScale: UIScale, textSize: TextSizeOption, fontChoice: FontChoice, customFontName: String?) {
        self.theme = theme
        self.palette = theme.palette
        self.uiScale = uiScale.factor
        self.textScale = textSize.factor
        self.fontChoice = fontChoice
        self.customFontName = customFontName
    }

    static func cjkFontFamilies() -> [String] {
        NSFontManager.shared.availableFontFamilies.filter { family in
            guard let font = NSFont(name: family, size: 14) else { return false }
            var characters: [UniChar] = [0x4E2D, 0x6587, 0x6D4B, 0x8BD5, 0x8BBE, 0x7F6E]
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            return CTFontGetGlyphsForCharacters(font as CTFont, &characters, &glyphs, characters.count)
        }.sorted()
    }
}

struct AppScaleContainer<Content: View>: View {
    @ObservedObject private var runtime = ThemeRuntime.shared
    let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            let scale = max(0.3, runtime.uiScale)
            if scale > 1.001 {
                let logicalWidth = max(proxy.size.width / scale, 1020)
                let logicalHeight = max(proxy.size.height / scale, 680)
                ScrollView(.horizontal, showsIndicators: true) {
                    content()
                        .frame(width: logicalWidth, height: logicalHeight)
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: logicalWidth * scale, height: logicalHeight * scale, alignment: .topLeading)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            } else {
                content()
                    .frame(width: proxy.size.width / scale, height: proxy.size.height / scale)
                    .scaleEffect(scale, anchor: .topLeading)
            }
        }
    }
}

enum CameraResolution: String, CaseIterable, Identifiable {
    case p720
    case p1080
    case p4k

    var id: String { rawValue }

    var title: String {
        switch self {
        case .p720: return "720P"
        case .p1080: return "1080P"
        case .p4k: return "4K"
        }
    }

    var detail: String {
        switch self {
        case .p720: return "1280×720"
        case .p1080: return "1920×1080"
        case .p4k: return "3840×2160"
        }
    }

    var maxSize: Int {
        switch self {
        case .p720: return 1280
        case .p1080: return 1920
        case .p4k: return 3840
        }
    }
}

enum WindowCloseBehavior: String, CaseIterable, Identifiable {
    case keepInMenuBar
    case quit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keepInMenuBar: return "保留在菜单栏"
        case .quit: return "退出应用"
        }
    }
}
