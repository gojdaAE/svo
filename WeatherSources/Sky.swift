import SwiftUI

private func frac(_ x: Double) -> Double { x - floor(x) }
private func rnd(_ i: Int, _ k: Double) -> Double { frac(sin(Double(i) * k) * 43758.5453) }

/// Живой фон: градиент и частицы по погоде (снег, дождь, звёзды, облака, солнечное сияние).
struct SkyBackground: View {
    let palette: Palette
    let code: Int
    let isDay: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: palette.bg, startPoint: .topLeading, endPoint: .bottomTrailing)
            TimelineView(.animation) { timeline in
                Canvas { ctx, size in
                    draw(&ctx, size, timeline.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .animation(.easeInOut(duration: 0.8), value: code)
        .ignoresSafeArea()
    }

    private var snow: Bool { Condition.isSnow(code) }
    private var rain: Bool { (51...67).contains(code) || (80...82).contains(code) || code >= 95 }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = size.width, h = size.height

        if !isDay && !snow && !rain {
            for i in 0..<70 {
                let x = rnd(i, 12.9898) * w, y = rnd(i, 78.233) * h * 0.8
                let r = 0.8 + rnd(i, 39.3) * 1.8
                let a = 0.25 + 0.75 * pow(sin(t * 1.4 + Double(i)), 2)
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.white.opacity(a * 0.8)))
            }
        }

        if isDay && code <= 1 {
            let pulse = 1 + 0.06 * sin(t * 0.8)
            let r = 190 * pulse
            let center = CGPoint(x: w * 0.88, y: h * 0.1)
            ctx.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                     with: .radialGradient(Gradient(colors: [.white.opacity(0.55), .white.opacity(0)]),
                                           center: center, startRadius: 0, endRadius: r))
        }

        if code >= 2 || snow || rain {
            ctx.drawLayer { layer in
                layer.addFilter(.blur(radius: 26))
                for i in 0..<4 {
                    let speed = 6 + Double(i) * 3
                    let x = (t * speed + Double(i) * (w / 3)).truncatingRemainder(dividingBy: w + 320) - 160
                    let y = h * (0.1 + 0.16 * Double(i))
                    layer.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 260, height: 80)),
                               with: .color(.white.opacity(isDay ? 0.22 : 0.08)))
                }
            }
        }

        if snow {
            for i in 0..<80 {
                let speed = 28 + 40 * rnd(i, 4.1)
                let y = (t * speed + rnd(i, 7.7) * h).truncatingRemainder(dividingBy: h + 20) - 10
                let x = rnd(i, 12.9898) * w + sin(t * 0.7 + Double(i)) * 16
                let r = 2 + rnd(i, 3.3) * 3.5
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.white.opacity(0.85)))
            }
        } else if rain {
            for i in 0..<90 {
                let speed = 650 + 350 * rnd(i, 4.1)
                let y = (t * speed + rnd(i, 7.7) * h).truncatingRemainder(dividingBy: h + 40) - 20
                let x = rnd(i, 12.9898) * w
                var path = Path()
                path.move(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x - 4, y: y + 16))
                ctx.stroke(path, with: .color(.white.opacity(0.4)), lineWidth: 1.4)
            }
        }
    }
}

/// Значок погоды в цветах, которые читаются на светлом и тёмном фоне.
struct WeatherIcon: View {
    let code: Int
    let day: Bool
    var size: CGFloat = 24

    private var cloud: Color { Color(hex: 0x9AA8C7) }

    var body: some View {
        let name = Condition.symbol(code, day: day)
        Group {
            switch name {
            case "sun.max.fill":
                Image(systemName: name).symbolRenderingMode(.palette).foregroundStyle(Color(hex: 0xFFAA1F))
            case "moon.stars.fill":
                Image(systemName: name).symbolRenderingMode(.palette).foregroundStyle(Color(hex: 0xF3D77C), Color.white)
            case "cloud.sun.fill", "cloud.moon.fill":
                Image(systemName: name).symbolRenderingMode(.palette)
                    .foregroundStyle(cloud, name == "cloud.sun.fill" ? Color(hex: 0xFFAA1F) : Color(hex: 0xF3D77C))
            case "cloud.snow.fill":
                Image(systemName: name).symbolRenderingMode(.palette).foregroundStyle(cloud, Color(hex: 0x4FB0FF))
            case "cloud.bolt.rain.fill":
                Image(systemName: name).symbolRenderingMode(.palette)
                    .foregroundStyle(cloud, Color(hex: 0xFFC531), Color(hex: 0x3F8CFF))
            case "cloud.rain.fill", "cloud.drizzle.fill":
                Image(systemName: name).symbolRenderingMode(.palette).foregroundStyle(cloud, Color(hex: 0x3F8CFF))
            default:
                Image(systemName: name).symbolRenderingMode(.palette).foregroundStyle(cloud, Color(hex: 0xB9C3DA))
            }
        }
        .font(.system(size: size))
    }
}

/// Плавное появление карточки с задержкой.
struct Appear: ViewModifier {
    let delay: Double
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 28)
            .scaleEffect(shown ? 1 : 0.97)
            .onAppear {
                withAnimation(.spring(response: 0.6, dampingFraction: 0.82).delay(delay)) { shown = true }
            }
    }
}

extension View {
    func appear(_ delay: Double = 0) -> some View { modifier(Appear(delay: delay)) }
}

private struct InsetsKey: EnvironmentKey {
    static let defaultValue = EdgeInsets()
}

extension EnvironmentValues {
    var screenInsets: EdgeInsets {
        get { self[InsetsKey.self] }
        set { self[InsetsKey.self] = newValue }
    }
}
