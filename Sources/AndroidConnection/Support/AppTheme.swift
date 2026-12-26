import SwiftUI
import AppKit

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

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aurora: return "极光"
        case .bloom: return "花漾"
        case .ocean: return "深海"
        case .amber: return "琥珀"
        case .graphite: return "石墨"
        }
    }

    var subtitle: String {
        switch self {
        case .aurora: return "青绿与海蓝"
        case .bloom: return "玫瑰与紫罗兰"
        case .ocean: return "清澈钴蓝"
        case .amber: return "暖橙与金色"
        case .graphite: return "冷灰与石板蓝"
        }
    }

    var icon: String {
        switch self {
        case .aurora: return "sparkles"
        case .bloom: return "camera.macro"
        case .ocean: return "water.waves"
        case .amber: return "sun.horizon.fill"
        case .graphite: return "square.stack.3d.up.fill"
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

final class ThemeRuntime {
    static let shared = ThemeRuntime()
    var palette: ThemePalette = AppTheme.aurora.palette
    private init() {}
}
