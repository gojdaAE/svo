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

/// Размеры, общие для всего интерфейса.
enum Layout {
    /// Поле карточек слева и справа.
    static let side: CGFloat = 16
    /// Высота плавающей шапки (город + переключатель) без верхнего выреза.
    static let topBar: CGFloat = 158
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
    /// Тёмная тема: нужна, чтобы системные элементы (статус-бар, шиты) были светлыми.
    var isDark = false

    // MARK: Конструкторы

    private static func light(_ bg: [UInt32], card: UInt32, chip: UInt32, ink: UInt32, muted: UInt32,
                              accent: UInt32, shadow: UInt32, solid: UInt32) -> Palette {
        Palette(bg: bg.map { Color(hex: $0) },
                card: Color(hex: card, alpha: 0.82), inner: Color.white.opacity(0.62),
                chip: Color(hex: chip), ink: Color(hex: ink), muted: Color(hex: muted),
                accent: Color(hex: accent), edge: Color.white.opacity(0.85),
                shadow: Color(hex: shadow, alpha: 0.2), solid: Color(hex: solid))
    }

    private static func night(_ bg: [UInt32], card: UInt32, chip: UInt32, ink: UInt32, muted: UInt32,
                              accent: UInt32, solid: UInt32) -> Palette {
        Palette(bg: bg.map { Color(hex: $0) },
                card: Color(hex: card, alpha: 0.72), inner: Color.white.opacity(0.08),
                chip: Color(hex: chip), ink: Color(hex: ink), muted: Color(hex: muted),
                accent: Color(hex: accent), edge: Color.white.opacity(0.16),
                shadow: Color.black.opacity(0.45), solid: Color(hex: solid), isDark: true)
    }

    // MARK: Светлые

    static let lilac = Palette.light([0xCBB6F3, 0xA98CE6], card: 0xF0E8FD, chip: 0xD8C7F5, ink: 0x2A174F,
                                     muted: 0x533D7E, accent: 0x7140D1, shadow: 0x3C1E78, solid: 0xF4EFFD)

    static let mint = Palette.light([0xB4E4D4, 0x7FC7B2], card: 0xE3F6EF, chip: 0xBFE5D8, ink: 0x0F362B,
                                    muted: 0x2F574A, accent: 0x157A60, shadow: 0x0A503C, solid: 0xEEF9F5)

    static let peach = Palette.light([0xF8CBB4, 0xE99F86], card: 0xFDEAE1, chip: 0xF5CCB9, ink: 0x47200F,
                                     muted: 0x6C3D2A, accent: 0xB84A22, shadow: 0x783214, solid: 0xFEF3ED)

    static let sky = Palette.light([0xC4E4FF, 0x7DB6F0], card: 0xE6F3FF, chip: 0xC4DFF8, ink: 0x0C2A4A,
                                   muted: 0x35557A, accent: 0x1F6FD6, shadow: 0x0F3C78, solid: 0xEFF7FF)

    static let rose = Palette.light([0xFAC9DA, 0xEE96B8], card: 0xFFE9F1, chip: 0xF8CCDD, ink: 0x4A1230,
                                    muted: 0x7A3A58, accent: 0xC2336E, shadow: 0x7A1840, solid: 0xFFF1F6)

    static let lemon = Palette.light([0xFBEBA6, 0xF0C85A], card: 0xFFF6D6, chip: 0xF8E3A0, ink: 0x3F2F05,
                                     muted: 0x6B5518, accent: 0xB07A00, shadow: 0x78560A, solid: 0xFFF9E6)

    static let sunset = Palette.light([0xFFC48A, 0xF08A9A, 0xA46BC9], card: 0xFFEBE4, chip: 0xFAC9BD, ink: 0x44182A,
                                      muted: 0x73384C, accent: 0xC23B5A, shadow: 0x7A1E3C, solid: 0xFFF2EE)

    // MARK: Тёмные

    static let dark = Palette(
        bg: [Color(hex: 0x251B42), Color(hex: 0x0E0A18)],
        card: Color(hex: 0x352956, alpha: 0.72), inner: Color.white.opacity(0.08),
        chip: Color(hex: 0x46356F), ink: Color(hex: 0xF4EFFF), muted: Color(hex: 0xC3B6E4),
        accent: Color(hex: 0xB497FF), edge: Color.white.opacity(0.16),
        shadow: Color.black.opacity(0.45), solid: Color(hex: 0x1D1630), isDark: true)

    static let forest = Palette.night([0x16352B, 0x08150F], card: 0x21493B, chip: 0x2D5D4B, ink: 0xE9F7F0,
                                      muted: 0xA9CDBD, accent: 0x5FD6A5, solid: 0x10261E)

    static let ocean = Palette.night([0x123A66, 0x061426], card: 0x1B4A80, chip: 0x255C9C, ink: 0xEAF4FF,
                                     muted: 0xA9C8EA, accent: 0x58B4FF, solid: 0x0D2A4A)

    static let berry = Palette.night([0x4A1238, 0x1A0614], card: 0x6B1F52, chip: 0x85306A, ink: 0xFFEAF6,
                                     muted: 0xE0A9CC, accent: 0xFF7AC6, solid: 0x35102A)

    static let graphite = Palette.night([0x3A3D44, 0x15161A], card: 0x4A4E57, chip: 0x5A5F6B, ink: 0xF2F3F5,
                                        muted: 0xBDC1CA, accent: 0xFF9F4A, solid: 0x24262B)

    static let amoled = Palette.night([0x000000, 0x000000], card: 0x1A1A1E, chip: 0x2A2A30, ink: 0xFFFFFF,
                                      muted: 0xA0A0AA, accent: 0x7DE3C0, solid: 0x000000)

    // MARK: Градиентные (3–4 цвета)

    static let cotton = Palette.light([0xFFDEE9, 0xE0C3FC, 0xB5FFFC], card: 0xFFF1F8, chip: 0xEBD3F7, ink: 0x2F1C4A,
                                      muted: 0x5A4378, accent: 0x7B4BD8, shadow: 0x4A2A88, solid: 0xFBF5FF)

    static let tropic = Palette.light([0xA8EDEA, 0xFFF6B7, 0xFFB38A], card: 0xFFFBEA, chip: 0xFBE6A8, ink: 0x3A2A08,
                                      muted: 0x66501E, accent: 0xD0561C, shadow: 0x8A4A0A, solid: 0xFFFCF0)

    static let cherry = Palette.light([0xFBD3E9, 0xF7A8C8, 0xE9739B], card: 0xFFE8F1, chip: 0xF8C4DA, ink: 0x4A1230,
                                      muted: 0x75334F, accent: 0xC2185B, shadow: 0x7A1840, solid: 0xFFF0F6)

    static let aurora = Palette.night([0x0F2027, 0x203A43, 0x2C7A6E], card: 0x1B3B42, chip: 0x2A5A5E, ink: 0xEAF8F5,
                                      muted: 0xA6D8D0, accent: 0x5CF2B8, solid: 0x10262B)

    static let twilight = Palette.night([0x141E30, 0x41295A, 0xB44A8C, 0xF08A6A], card: 0x3A2A5C, chip: 0x57407F,
                                        ink: 0xFFF1F6, muted: 0xE3B8D6, accent: 0xFFA27A, solid: 0x2A1E46)

    static let midnight = Palette.night([0x141E30, 0x243B55], card: 0x22344F, chip: 0x34507A, ink: 0xEEF4FF,
                                        muted: 0xA9BEDD, accent: 0x7FB5FF, solid: 0x16233A)

    // MARK: Список

    static let themes: [ThemeOption] = [
        ThemeOption(id: "auto", name: "Авто, по погоде"),
        ThemeOption(id: "lilac", name: "Сиреневая"), ThemeOption(id: "mint", name: "Мятная"),
        ThemeOption(id: "peach", name: "Персиковая"), ThemeOption(id: "sky", name: "Небесная"),
        ThemeOption(id: "rose", name: "Розовая"), ThemeOption(id: "lemon", name: "Лимонная"),
        ThemeOption(id: "sunset", name: "Закат"),
        ThemeOption(id: "dark", name: "Тёмная"), ThemeOption(id: "forest", name: "Хвойная"),
        ThemeOption(id: "ocean", name: "Океан"), ThemeOption(id: "berry", name: "Ягодная"),
        ThemeOption(id: "graphite", name: "Графит"), ThemeOption(id: "amoled", name: "AMOLED"),
        ThemeOption(id: "cotton", name: "Сладкая вата"), ThemeOption(id: "tropic", name: "Тропики"),
        ThemeOption(id: "cherry", name: "Сакура"), ThemeOption(id: "aurora", name: "Северное сияние"),
        ThemeOption(id: "twilight", name: "Сумерки"), ThemeOption(id: "midnight", name: "Полночь")
    ]

    static let table: [String: Palette] = [
        "lilac": .lilac, "mint": .mint, "peach": .peach, "sky": .sky, "rose": .rose, "lemon": .lemon,
        "sunset": .sunset, "dark": .dark, "forest": .forest, "ocean": .ocean, "berry": .berry,
        "graphite": .graphite, "amoled": .amoled, "cotton": .cotton, "tropic": .tropic,
        "cherry": .cherry, "aurora": .aurora, "twilight": .twilight, "midnight": .midnight
    ]

    static func make(theme: String = "auto", code: Int, isDay: Bool) -> Palette {
        if let palette = table[theme] { return palette }
        if !isDay { return .dark }
        if Condition.isSnow(code) { return .mint }
        if code >= 95 { return .peach }
        if (51...67).contains(code) || (80...82).contains(code) { return .sky }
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

/// Нажатие с лёгкой пружиной: карточки откликаются на касание.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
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
