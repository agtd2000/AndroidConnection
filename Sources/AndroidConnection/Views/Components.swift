import SwiftUI
import AppKit

enum Theme {
    static var accent: Color { ThemeRuntime.shared.palette.accent }
    static var accentDeep: Color { ThemeRuntime.shared.palette.accentDeep }
    static var highlight: Color { ThemeRuntime.shared.palette.highlight }
    static var soft: Color { ThemeRuntime.shared.palette.soft }
    static var warning = Color(red: 0.95, green: 0.62, blue: 0.24)
    static var danger = Color(red: 0.91, green: 0.36, blue: 0.36)
    static let cardRadius: CGFloat = 16

    static func font(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        let runtime = ThemeRuntime.shared
        let scaled = max(7, size * runtime.textScale * runtime.uiScale)
        if runtime.fontChoice == .custom, let name = runtime.customFontName, !name.isEmpty {
            return .custom(name, size: scaled).weight(weight)
        }
        if runtime.fontChoice == .system {
            return .system(size: scaled, weight: weight)
        }
        return .system(size: scaled, weight: weight, design: design)
    }
}

struct AmbientBackground: View {
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            GeometryReader { proxy in
                let span = max(proxy.size.width, proxy.size.height)
                let strength = ThemeRuntime.shared.theme == .amoled ? 0.0 : 1.0
                ZStack {
                    RadialGradient(
                        colors: [ThemeRuntime.shared.palette.ambientA.opacity(0.17 * strength), .clear],
                        center: .topLeading,
                        startRadius: 20,
                        endRadius: span * 0.78
                    )
                    RadialGradient(
                        colors: [ThemeRuntime.shared.palette.ambientB.opacity(0.13 * strength), .clear],
                        center: .bottomTrailing,
                        startRadius: 20,
                        endRadius: span * 0.82
                    )
                }
            }
        }
        .ignoresSafeArea()
    }
}

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct CardModifier: ViewModifier {
    var padding: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                            .fill(Theme.accent.opacity(0.035))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.10), lineWidth: 1)
            )
    }
}

extension View {
    func card(padding: CGFloat = 18) -> some View {
        modifier(CardModifier(padding: padding))
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.headline)
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct StatusPill: View {
    let text: String
    var color: Color = Theme.accent
    var icon: String?

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).font(Theme.font(size: 10, weight: .semibold))
            } else {
                Circle().fill(color).frame(width: 6, height: 6)
            }
            Text(text).font(Theme.font(size: 11, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.13)))
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Theme.accent.opacity(0.10))
                    .frame(width: 92, height: 92)
                Image(systemName: icon)
                    .font(Theme.font(size: 38, weight: .light))
                    .foregroundStyle(Theme.accent)
            }
            VStack(spacing: 6) {
                Text(title).font(.title3.weight(.semibold))
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(
                LinearGradient(
                    colors: [
                        Theme.accentDeep.opacity(configuration.isPressed ? 0.82 : 1),
                        Theme.accent.opacity(configuration.isPressed ? 0.82 : 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .clipShape(Capsule())
            .shadow(color: Theme.accent.opacity(0.25), radius: 8, y: 3)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(size: 13, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.10 : 0.06))
            )
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    var icon: String?

    var body: some View {
        HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon)
                    .font(Theme.font(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
            }
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 16)
            Text(value)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

struct BatteryRing: View {
    let level: Int
    var charging: Bool

    private var tint: Color {
        if level <= 15 { return Theme.danger }
        if level <= 35 { return Theme.warning }
        return Theme.accent
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.18), lineWidth: 7)
            Circle()
                .trim(from: 0, to: CGFloat(max(0, min(100, level))) / 100)
                .stroke(tint, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(Theme.font(size: 9, weight: .bold))
                        .foregroundStyle(tint)
                }
                Text("\(level)%")
                    .font(Theme.font(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 64, height: 64)
    }
}

struct StorageBar: View {
    let used: Int64
    let total: Int64
    var tint: Color = .white

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule()
                        .fill(tint)
                        .frame(width: proxy.size.width * CGFloat(total > 0 ? min(1, Double(used) / Double(total)) : 0))
                }
            }
            .frame(height: 7)
            HStack {
                Text("\(Formatters.fileSize(used)) 已用")
                Spacer()
                Text("共 \(Formatters.fileSize(total))")
            }
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.75))
        }
    }
}

struct IconBubble: View {
    let icon: String
    var tint: Color = Theme.accent
    var size: CGFloat = 38

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(tint.opacity(0.13))
            Image(systemName: icon)
                .font(Theme.font(size: size * 0.42, weight: .medium))
                .foregroundStyle(tint)
        }
        .frame(width: size, height: size)
    }
}

struct SettingToggle: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isOn ? Theme.accent : Color.primary.opacity(0.09))
                    if isOn {
                        Image(systemName: "checkmark")
                            .font(Theme.font(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 16, height: 16)
                Text(title)
                    .font(Theme.font(size: 12.5))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

final class ThemeSliderState: ObservableObject {
    var isDragging = false
}

struct ThemeSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0
    var onEditingChanged: (Bool) -> Void = { _ in }
    @StateObject private var state = ThemeSliderState()

    var body: some View {
        GeometryReader { geo in
            let span = max(0.0001, range.upperBound - range.lowerBound)
            let fraction = min(1, max(0, (value - range.lowerBound) / span))
            let width = max(1, geo.size.width)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                    .frame(height: 4)
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: width * fraction, height: 4)
                Circle()
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(Circle().strokeBorder(Theme.accent, lineWidth: 2))
                    .frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.16), radius: 1, y: 1)
                    .offset(x: max(0, min(width - 14, width * fraction - 7)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !state.isDragging {
                            state.isDragging = true
                            onEditingChanged(true)
                        }
                        let f = min(1, max(0, drag.location.x / width))
                        var next = range.lowerBound + f * span
                        if step > 0 { next = (next / step).rounded() * step }
                        value = min(range.upperBound, max(range.lowerBound, next))
                    }
                    .onEnded { _ in
                        if state.isDragging {
                            state.isDragging = false
                            onEditingChanged(false)
                        }
                    }
            )
        }
        .frame(height: 20)
    }
}

final class ThemePickerState: ObservableObject {
    @Published var expanded = false
}

struct ThemePicker<Value: Hashable>: View {
    let title: String?
    let options: [ChoiceOption<Value>]
    @Binding var selection: Value
    var disabled: Bool = false
    @StateObject private var state = ThemePickerState()

    private var selectedTitle: String {
        options.first(where: { $0.value == selection })?.title ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                state.expanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    if let title {
                        Text(title)
                            .font(Theme.font(size: 12.5))
                    }
                    Spacer(minLength: 8)
                    Text(selectedTitle)
                        .font(Theme.font(size: 12))
                        .lineLimit(1)
                    Image(systemName: state.expanded ? "chevron.up" : "chevron.down")
                        .font(Theme.font(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.055)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if state.expanded {
                VStack(spacing: 2) {
                    ForEach(options) { option in
                        Button {
                            selection = option.value
                            state.expanded = false
                        } label: {
                            HStack(spacing: 8) {
                                Text(option.title)
                                    .font(Theme.font(size: 12))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 6)
                                if option.value == selection {
                                    Image(systemName: "checkmark")
                                        .font(Theme.font(size: 10, weight: .bold))
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(option.value == selection ? Theme.accent.opacity(0.14) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            }
        }
        .disabled(disabled)
    }
}

struct ChoiceOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var id: Value { value }
}

struct SegmentedChoiceBar<Value: Hashable>: View {
    let options: [ChoiceOption<Value>]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options) { option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.title)
                        .font(Theme.font(size: 12, weight: selection == option.value ? .semibold : .regular))
                        .foregroundStyle(selection == option.value ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selection == option.value ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                                .shadow(color: .black.opacity(selection == option.value ? 0.12 : 0), radius: 2, y: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
    }
}

struct ToastBanner: View {
    let text: String
    var color: Color = Theme.accent

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(color)
            Text(text)
                .font(.callout)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(color.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(color.opacity(0.22), lineWidth: 1)
        )
    }
}

struct ToolbarIconButton: View {
    let icon: String
    var help: String = ""
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(Theme.font(size: 13, weight: .medium))
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(disabled ? AnyShapeStyle(Color.secondary.opacity(0.5)) : AnyShapeStyle(Color.primary))
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .disabled(disabled)
        .help(help)
    }
}

struct DeviceAvatar: View {
    let name: String
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(LinearGradient(colors: [Theme.accentDeep, Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "iphone")
                .font(Theme.font(size: size * 0.45, weight: .medium))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}


@MainActor
final class HoverState: ObservableObject {
    @Published var isHovered = false
}
