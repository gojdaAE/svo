import SwiftUI

/// «14:45» из часов 14.75 (шаг графика солнца — 15 минут).
func clockString(_ h: Double) -> String {
    let m = min(1440, max(0, Int((h * 60).rounded())))
    return String(format: "%02d:%02d", m / 60, m % 60)
}

/// График высоты солнца за сутки: растянутая шкала у горизонта (чтобы сумерки читались),
/// цветные зоны, плашки с названиями без наложений и кривая строго внутри рамки.
struct SunChartView: View {
    @Environment(\.palette) private var p
    let series: Series
    let hour: Double
    let flags: TouchFlags
    var onPick: (Double) -> Void

    init(series: Series, hour: Double, flags: TouchFlags, onPick: @escaping (Double) -> Void) {
        self.series = series
        self.hour = hour
        self.flags = flags
        self.onPick = onPick
    }

    private struct Placed {
        let line: RefLine
        var y: CGFloat
    }

    private func warp(_ d: Double) -> Double { d + 28 * tanh(d / 18) }

    private var dayColor: Color { p.isDark ? Color(hex: 0xFFA938) : p.accent }
    private var nightColor: Color { p.isDark ? Color(hex: 0x72AEFF) : Color(hex: 0x2D68C4) }

    var body: some View {
        GeometryReader { geo in
            let plot = CGRect(x: 12, y: 14,
                              width: max(40, geo.size.width - 12 - 44),
                              height: max(40, geo.size.height - 14 - 26))
            ZStack {
                Canvas { ctx, _ in render(&ctx, plot) }
                ChartTouchLayer(flags: flags) { pt in
                    onPick(hourFor(pt.x, plot))
                } onScrub: { pt in
                    if let pt { onPick(hourFor(pt.x, plot)) }
                }
            }
        }
    }

    private func hourFor(_ x: CGFloat, _ plot: CGRect) -> Double {
        let r = Double((x - plot.minX) / plot.width)
        return min(24, max(0, (r * 24 * 4).rounded() / 4))
    }

    private func yMapper(_ plot: CGRect) -> (Double) -> CGFloat {
        let lo = warp(series.lo)
        let span = max(1e-3, warp(series.hi) - lo)
        return { d in plot.minY + plot.height * CGFloat(1 - (self.warp(d) - lo) / span) }
    }

    private func xMapper(_ plot: CGRect) -> (Double) -> CGFloat {
        return { x in plot.minX + plot.width * CGFloat(x / 24) }
    }

    private func tone(_ dark: UInt32, _ light: UInt32, _ da: Double, _ la: Double) -> Color {
        p.isDark ? Color(hex: dark, alpha: da) : Color(hex: light, alpha: la)
    }

    // MARK: Отрисовка

    private func render(_ ctx: inout GraphicsContext, _ plot: CGRect) {
        let yOf = yMapper(plot)
        let xOf = xMapper(plot)
        let zeroY = yOf(0)
        let frame = Path(roundedRect: plot, cornerRadius: 12)

        ctx.drawLayer { layer in
            layer.clip(to: frame)
            drawBands(&layer, plot, yOf)
            drawGrid(&layer, plot, xOf)
            drawRefLines(&layer, plot, yOf)
            drawCurve(&layer, plot, xOf, yOf, zeroY)
            drawCursor(&layer, plot, xOf)
            drawPills(&layer, plot, yOf)
        }
        ctx.stroke(frame, with: .color(p.edge), lineWidth: 1)
        drawActiveDot(&ctx, xOf, yOf)
        drawAxes(&ctx, plot, xOf, yOf)
    }

    private func drawBands(_ c: inout GraphicsContext, _ plot: CGRect, _ yOf: (Double) -> CGFloat) {
        let bands: [(Double, Double, Color)] = [
            (series.hi, 6, tone(0xFFC35A, 0xFFC35A, 0.055, 0.12)),
            (6, 0, tone(0xF5B041, 0xF5B041, 0.115, 0.18)),
            (0, -6, tone(0x5AB0FF, 0x2D68C4, 0.095, 0.075)),
            (-6, -12, tone(0x5573EB, 0x2341A5, 0.135, 0.115)),
            (-12, -18, tone(0x413CA5, 0x192678, 0.185, 0.155)),
            (-18, series.lo, tone(0x0C0E2A, 0x0C1030, 0.28, 0.19))
        ]
        for (upper, lower, color) in bands {
            let y1 = max(plot.minY, min(plot.maxY, yOf(min(series.hi, upper))))
            let y2 = max(plot.minY, min(plot.maxY, yOf(max(series.lo, lower))))
            if y2 > y1 {
                let rect = CGRect(x: plot.minX, y: y1, width: plot.width, height: y2 - y1)
                c.fill(Path(rect), with: .color(color))
            }
        }
    }

    private func drawGrid(_ c: inout GraphicsContext, _ plot: CGRect, _ xOf: (Double) -> CGFloat) {
        for h in [6.0, 12.0, 18.0] {
            let x = xOf(h)
            var path = Path()
            path.move(to: CGPoint(x: x, y: plot.minY))
            path.addLine(to: CGPoint(x: x, y: plot.maxY))
            c.stroke(path, with: .color(p.muted.opacity(0.28)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 4]))
        }
    }

    private func drawRefLines(_ c: inout GraphicsContext, _ plot: CGRect, _ yOf: (Double) -> CGFloat) {
        for rl in series.refLines where rl.y >= series.lo && rl.y <= series.hi {
            let y = yOf(rl.y)
            var path = Path()
            path.move(to: CGPoint(x: plot.minX, y: y))
            path.addLine(to: CGPoint(x: plot.maxX, y: y))
            if rl.prominent {
                c.stroke(path, with: .color(p.ink.opacity(0.62)), style: StrokeStyle(lineWidth: 1.6))
            } else {
                c.stroke(path, with: .color(Color(hex: rl.color).opacity(0.5)),
                         style: StrokeStyle(lineWidth: 1.1, dash: [4, 4]))
            }
        }
    }

    private func drawCurve(_ c: inout GraphicsContext, _ plot: CGRect,
                           _ xOf: (Double) -> CGFloat, _ yOf: (Double) -> CGFloat, _ zeroY: CGFloat) {
        let pts = series.main.map { CGPoint(x: xOf($0.x), y: yOf($0.y)) }
        guard pts.count > 1, let firstPt = pts.first, let lastPt = pts.last else { return }
        var line = Path()
        line.move(to: firstPt)
        for pt in pts.dropFirst() { line.addLine(to: pt) }

        let day = dayColor
        let night = nightColor
        let style = StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round)
        let nightStyle = StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)

        // Над горизонтом: тёплая заливка только до линии 0°.
        if zeroY > plot.minY {
            let aboveRect = CGRect(x: plot.minX, y: plot.minY, width: plot.width, height: max(0, zeroY - plot.minY))
            c.drawLayer { l in
                l.clip(to: Path(aboveRect))
                var fill = line
                fill.addLine(to: CGPoint(x: lastPt.x, y: zeroY))
                fill.addLine(to: CGPoint(x: firstPt.x, y: zeroY))
                fill.closeSubpath()
                let gradient = Gradient(colors: [day.opacity(0.44), day.opacity(0.04)])
                l.fill(fill, with: .linearGradient(gradient,
                                                   startPoint: CGPoint(x: 0, y: plot.minY),
                                                   endPoint: CGPoint(x: 0, y: zeroY)))
                l.stroke(line, with: .color(day), style: style)
            }
        }
        // Под горизонтом: чистая голубая линия без заливки.
        if zeroY < plot.maxY {
            let belowRect = CGRect(x: plot.minX, y: zeroY, width: plot.width, height: max(0, plot.maxY - zeroY))
            c.drawLayer { l in
                l.clip(to: Path(belowRect))
                l.stroke(line, with: .color(night), style: nightStyle)
            }
        }
    }

    private func drawCursor(_ c: inout GraphicsContext, _ plot: CGRect, _ xOf: (Double) -> CGFloat) {
        let cx = xOf(min(24, max(0, hour)))
        var path = Path()
        path.move(to: CGPoint(x: cx, y: plot.minY))
        path.addLine(to: CGPoint(x: cx, y: plot.maxY))
        c.stroke(path, with: .color(p.ink.opacity(0.38)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 4]))
    }

    private func placePills(_ lines: [RefLine], _ plot: CGRect, _ yOf: (Double) -> CGFloat) -> [Placed] {
        var list = lines.map { Placed(line: $0, y: yOf($0.y)) }.sorted { $0.y < $1.y }
        let gap: CGFloat = 19
        let top = plot.minY + 11
        let bottom = plot.maxY - 11
        for i in list.indices {
            list[i].y = min(bottom, max(top, list[i].y))
            if i > 0, list[i].y - list[i - 1].y < gap { list[i].y = list[i - 1].y + gap }
        }
        for i in list.indices.reversed() {
            let limit: CGFloat = i == list.count - 1 ? bottom : list[i + 1].y - gap
            if list[i].y > limit { list[i].y = limit }
        }
        return list
    }

    private func drawPills(_ c: inout GraphicsContext, _ plot: CGRect, _ yOf: (Double) -> CGFloat) {
        let visible = series.refLines.filter { $0.y >= series.lo && $0.y <= series.hi }
        let left = placePills(visible.filter { !$0.rightSide }, plot, yOf)
        let right = placePills(visible.filter { $0.rightSide }, plot, yOf)
        for pl in left { drawPill(&c, pl, plot) }
        for pl in right { drawPill(&c, pl, plot) }
    }

    private func drawPill(_ c: inout GraphicsContext, _ pl: Placed, _ plot: CGRect) {
        let label = Text(pl.line.short)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(p.ink)
        let resolved = c.resolve(label)
        let size = resolved.measure(in: CGSize(width: 260, height: 20))
        let pillW = size.width + 22
        let pillH: CGFloat = 17
        let x = pl.line.rightSide ? plot.maxX - 8 - pillW : plot.minX + 8
        let rect = CGRect(x: x, y: pl.y - pillH / 2, width: pillW, height: pillH)
        let accent = pl.line.prominent ? p.ink : Color(hex: pl.line.color)
        let back: Color = p.isDark ? Color(hex: 0x100F1A, alpha: 0.84) : Color.white.opacity(0.9)
        let shape = Path(roundedRect: rect, cornerRadius: pillH / 2)
        c.fill(shape, with: .color(back))
        c.stroke(shape, with: .color(accent.opacity(0.52)), lineWidth: 1)
        c.fill(Path(ellipseIn: CGRect(x: x + 5.4, y: pl.y - 2.6, width: 5.2, height: 5.2)), with: .color(accent))
        c.draw(resolved, at: CGPoint(x: x + 14, y: pl.y), anchor: .leading)
    }

    private func drawActiveDot(_ c: inout GraphicsContext, _ xOf: (Double) -> CGFloat, _ yOf: (Double) -> CGFloat) {
        let hr = min(24, max(0, hour))
        guard let pt = series.main.min(by: { abs($0.x - hr) < abs($1.x - hr) }) else { return }
        let cx = xOf(hr)
        let cy = yOf(pt.y)
        let color = pt.y >= 0 ? dayColor : nightColor
        c.fill(Path(ellipseIn: CGRect(x: cx - 12, y: cy - 12, width: 24, height: 24)), with: .color(color.opacity(0.28)))
        c.fill(Path(ellipseIn: CGRect(x: cx - 6, y: cy - 6, width: 12, height: 12)), with: .color(color))
        c.fill(Path(ellipseIn: CGRect(x: cx - 2.8, y: cy - 2.8, width: 5.6, height: 5.6)), with: .color(p.solid))
    }

    private func drawAxes(_ c: inout GraphicsContext, _ plot: CGRect,
                          _ xOf: (Double) -> CGFloat, _ yOf: (Double) -> CGFloat) {
        for h in [0.0, 6.0, 12.0, 18.0, 24.0] {
            let label = c.resolve(Text(String(format: "%02d:00", Int(h)))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(p.muted))
            let anchor: UnitPoint = h == 0 ? .topLeading : (h == 24 ? .topTrailing : .top)
            c.draw(label, at: CGPoint(x: xOf(h), y: plot.maxY + 8), anchor: anchor)
        }

        let mustHave: [Double] = [0, 6, -6, -12, -18]
        let extra: [Double] = [80, 60, 45, 30, 20, -30, -40, -50, -60, -75]
        var accepted: [CGFloat] = []
        for v in mustHave + extra {
            if v < series.lo || v > series.hi { continue }
            if !mustHave.contains(v), v < series.lo + 2 || v > series.hi - 2 { continue }
            let y = yOf(v)
            if y < plot.minY + 4 || y > plot.maxY - 4 { continue }
            if accepted.contains(where: { abs($0 - y) < 15 }) { continue }
            accepted.append(y)
            let label = c.resolve(Text(deg(v))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(p.muted))
            c.draw(label, at: CGPoint(x: plot.maxX + 6, y: y), anchor: .leading)
        }
    }
}
