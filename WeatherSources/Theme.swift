import SwiftUI

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

struct ThemeOption: Identifiable {
    let id: String
    let name: String
}

struct Palette {
    var bg: [Color]
    var card: Color
    var inner: Color
    var chip: Color
    var ink: Color
    var muted: Color
    var accent: Color
    var edge: Color
    var shadow: Color
    var solid: Color

    static let lilac = Palette(
        bg: [Color(hex: 0xCBB6F3), Color(hex: 0xA98CE6)],
        card: Color(hex: 0xF0E8FD, alpha: 0.82), inner: Color.white.opacity(0.62),
        chip: Color(hex: 0xD8C7F5), ink: Color(hex: 0x2A174F), muted: Color(hex: 0x533D7E),
        accent: Color(hex: 0x7140D1), edge: Color.white.opacity(0.85),
        shadow: Color(hex: 0x3C1E78, alpha: 0.22), solid: Color(hex: 0xF4EFFD))

    static let mint = Palette(
        bg: [Color(hex: 0xB4E4D4), Color(hex: 0x7FC7B2)],
        card: Color(hex: 0xE3F6EF, alpha: 0.82), inner: Color.white.opacity(0.62),
        chip: Color(hex: 0xBFE5D8), ink: Color(hex: 0x0F362B), muted: Color(hex: 0x2F574A),
        accent: Color(hex: 0x157A60), edge: Color.white.opacity(0.85),
        shadow: Color(hex: 0x0A503C, alpha: 0.2), solid: Color(hex: 0xEEF9F5))

    static let peach = Palette(
        bg: [Color(hex: 0xF8CBB4), Color(hex: 0xE99F86)],
        card: Color(hex: 0xFDEAE1, alpha: 0.82), inner: Color.white.opacity(0.62),
        chip: Color(hex: 0xF5CCB9), ink: Color(hex: 0x47200F), muted: Color(hex: 0x6C3D2A),
        accent: Color(hex: 0xB84A22), edge: Color.white.opacity(0.85),
        shadow: Color(hex: 0x783214, alpha: 0.2), solid: Color(hex: 0xFEF3ED))

    static let dark = Palette(
        bg: [Color(hex: 0x251B42), Color(hex: 0x0E0A18)],
        card: Color(hex: 0x352956, alpha: 0.72), inner: Color.white.opacity(0.08),
        chip: Color(hex: 0x46356F), ink: Color(hex: 0xF4EFFF), muted: Color(hex: 0xC3B6E4),
        accent: Color(hex: 0xB497FF), edge: Color.white.opacity(0.16),
        shadow: Color.black.opacity(0.45), solid: Color(hex: 0x1D1630))

    static let themes: [ThemeOption] = [
        ThemeOption(id: "auto", name: "Авто, по погоде"), ThemeOption(id: "lilac", name: "Сиреневая"),
        ThemeOption(id: "mint", name: "Мятная"), ThemeOption(id: "peach", name: "Персиковая"),
        ThemeOption(id: "dark", name: "Тёмная")
    ]

    static func make(theme: String = "auto", code: Int, isDay: Bool) -> Palette {
        switch theme {
        case "lilac": return .lilac
        case "mint": return .mint
        case "peach": return .peach
        case "dark": return .dark
        default: break
        }
        if !isDay { return .dark }
        if Condition.isSnow(code) { return .mint }
        if code >= 95 { return .peach }
        return .lilac
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette.lilac
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

struct Glass: ViewModifier {
    @Environment(\.palette) private var p
    var radius: CGFloat = 34

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(p.card)
                    .shadow(color: p.shadow, radius: 16, y: 8)
            }
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(p.edge, lineWidth: 1))
    }
}

struct Inner: ViewModifier {
    @Environment(\.palette) private var p
    var radius: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .background(p.inner, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(p.edge, lineWidth: 1))
    }
}

extension View {
    func glass(radius: CGFloat = 34) -> some View { modifier(Glass(radius: radius)) }
    func inner(radius: CGFloat = 24) -> some View { modifier(Inner(radius: radius)) }
}

struct Chip: View {
    @Environment(\.palette) private var p
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .bold))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(p.chip, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

struct Label13: View {
    @Environment(\.palette) private var p
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(p.muted)
    }
}

struct FillBar: View {
    @Environment(\.palette) private var p
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(p.chip)
                Capsule().fill(p.accent).frame(width: geo.size.width * min(1, max(0.04, fraction)))
            }
        }
        .frame(height: 8)
    }
}
