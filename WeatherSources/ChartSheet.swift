import SwiftUI
import Charts

struct SheetRequest: Identifiable {
    let id = UUID()
    let metric: Metric
    let day: Int
}

struct ChartSheet: View {
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    @Environment(\.sheetPull) private var sheetPull

    let forecast: Forecast
    let air: [Int: Double]
    let city: City
    var onClose: (() -> Void)? = nil

    @State var metric: Metric
    @State var day: Int
    @State private var selected: Double?
    /// С какой стороны въезжает новый день (зависит от направления свайпа).
    @State private var slide: Edge = .trailing
    /// Идёт «прощупывание» графика: в этот момент свайп дней отключён.
    @State private var scrubbing = false
    @State private var flags = TouchFlags()
    @State private var lastSwipe = Date.distantPast

    init(forecast: Forecast, air: [Int: Double], city: City, metric: Metric, day: Int, onClose: (() -> Void)? = nil) {
        self.forecast = forecast
        self.air = air
        self.city = city
        self.onClose = onClose
        _metric = State(initialValue: metric)
        _day = State(initialValue: day)
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private var series: Series {
        forecast.series(metric, day: day, air: air, latitude: city.latitude, longitude: city.longitude)
    }

    private var defaultHour: Int {
        day == 0 ? min(23, forecast.nowIndex % 24) : 12
    }

    /// Час для графика солнца: шаг 15 минут, от 0 до 24.
    private func sunHour() -> Double {
        guard let sel = selected else {
            guard day == 0 else { return 12 }
            let base = forecast.daily.time.first ?? forecast.current.time
            let h = Double(forecast.current.time - base) / 3600
            return min(24, max(0, (h * 4).rounded() / 4))
        }
        return min(24, max(0, (sel * 4).rounded() / 4))
    }

    private func timeLabel(_ x: Double) -> String {
        metric == .sun ? clockString(x) : String(format: "%02d:00", Int(x))
    }

    private func twilightColor(_ deg: Double) -> Color {
        switch deg {
        case 6: return Color(hex: 0xF5B041)
        case 0: return p.ink
        case -6: return Color(hex: 0x5AB0FF)
        case -12: return Color(hex: 0x758BFD)
        default: return Color(hex: 0xA37BFF)
        }
    }

    var body: some View {
        let s = series
        let hour = selected.map { min(23, max(0, Int($0.rounded()))) } ?? defaultHour

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("\(metric.title), \(dayTitle(day))")
                        .font(.system(size: 20, weight: .heavy))
                        .contentTransition(.numericText())
                    Spacer()
                    Button { close() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(p.chip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Закрыть")
                }

                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(0..<min(10, forecast.daily.time.count), id: \.self) { i in
                                dayCard(i).id(i)
                            }
                        }
                        .padding(.horizontal, 2)
                        .padding(.vertical, 2)
                    }
                    .onChange(of: day) { _, new in
                        withAnimation(.smooth) { proxy.scrollTo(new, anchor: .center) }
                    }
                    .onAppear { proxy.scrollTo(day, anchor: .center) }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Metric.allCases) { m in
                            Button { metric = m; selected = nil } label: {
                                Text(m.title)
                                    .font(.system(size: 13, weight: .heavy))
                                    .padding(.horizontal, 16)
                                    .frame(height: 44)
                                    .background(metric == m ? p.chip : Color.clear, in: Capsule())
                                    .overlay(Capsule().strokeBorder(p.edge, lineWidth: 1))
                            }
                            .buttonStyle(PressStyle())
                        }
                    }
                }

                // Свайп влево/вправо по этой области листает дни.
                ZStack(alignment: .top) {
                    content(s, hour: hour)
                        .id(day)
                        .transition(.asymmetric(
                            insertion: .move(edge: slide).combined(with: .opacity),
                            removal: .move(edge: slide == .trailing ? .leading : .trailing).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .padding(16)
            // Свайп влево/вправо листает дни; вертикаль — обычная прокрутка,
            // а сверху тянется вниз и закрывается само окно (системный жест).
            .background(DaySwipeHook(flags: flags) { left, startX in swipeDays(left ? -100 : 100, startX: startX) })
            .background(SheetPullDownHook(flags: flags, onDrag: sheetPull.onDrag, onEnd: sheetPull.onEnd))
        }
        .contentMargins(.vertical, 12, for: .scrollIndicators)
        .foregroundStyle(p.ink)
        .sensoryFeedback(.selection, trigger: Int(((selected ?? Double(hour)) * (metric == .sun ? 4 : 1)).rounded()))
        .sensoryFeedback(.selection, trigger: day)
        .animation(.smooth(duration: 0.35), value: metric)
    }

    private func content(_ s: Series, hour: Int) -> some View {
        let isSun = metric == .sun
        let sunH = sunHour()
        let readH: Double = isSun ? sunH : Double(hour)
        let main: Pt?
        if isSun {
            main = s.main.min(by: { abs($0.x - readH) < abs($1.x - readH) })
        } else {
            main = s.main.first(where: { abs($0.x - readH) < 0.01 })
        }
        let second = s.second.first(where: { abs($0.x - readH) < 0.01 })
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isSun ? clockString(sunH) : String(format: "%02d:00", hour))
                    .font(.system(size: 14))
                    .foregroundStyle(p.muted)
                Text(main.map { s.format($0.y) } ?? "нет данных")
                    .font(.system(size: 52, weight: .heavy))
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.2), value: readH)
                if metric == .sun, let main {
                    Text(Forecast.sunPhaseName(main.y))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(p.muted)
                } else if let second {
                    Text("\(s.secondName) \(s.format(second.y))")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(p.muted)
                }
                if let lo = s.main.map(\.y).min(), let hi = s.main.map(\.y).max() {
                    HStack(spacing: 8) {
                        Chip(text: "за сутки от \(s.format(lo))")
                        Chip(text: "до \(s.format(hi))")
                    }
                    .padding(.top, 8)
                }
            }

            Group {
                if isSun {
                    SunChartView(series: s, hour: sunH, flags: flags) { selected = $0 }
                        .frame(height: 304)
                } else {
                    chart(s, hour: hour)
                        .frame(height: 280)
                }
            }
            .padding(.top, 22)

            VStack(alignment: .leading, spacing: 4) {
                Text(s.legend)
                Text("Свайп влево или вправо — другой день, вниз от самого верха — закрыть. Нажмите на график или удерживайте и ведите пальцем — значения по часам.")
            }
            .font(.system(size: 13))
            .foregroundStyle(p.muted)

            facts(s)
            if metric == .sun {
                twilightCard
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var twilightCard: some View {
        let levels: [(title: String, deg: Double)] = [
            ("Золотой час (+6°)", 6),
            ("Восход / закат (0°)", 0),
            ("Гражданские (−6°)", -6),
            ("Навигационные (−12°)", -12),
            ("Астрономические (−18°)", -18)
        ]
        return VStack(alignment: .leading, spacing: 8) {
            Label13(text: "Сумерки и фазы солнца")
            ForEach(levels, id: \.title) { item in
                let c = forecast.twilightCrossings(day: day, threshold: item.deg, latitude: city.latitude, longitude: city.longitude)
                HStack {
                    HStack(spacing: 8) {
                        Circle().fill(twilightColor(item.deg)).frame(width: 8, height: 8)
                        Text(item.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(p.muted)
                    }
                    Spacer()
                    Text("\(c.morning ?? "—")  ·  \(c.evening ?? "—")")
                        .font(.system(size: 13, weight: .heavy))
                }
            }
        }
        .padding(14)
        .inner(radius: 22)
    }

    // MARK: Жесты

    /// Общая обработка горизонтального свайпа (защита от двойного срабатывания: график + область вокруг).
    private func swipeDays(_ dx: CGFloat, startX: CGFloat) {
        guard Date().timeIntervalSince(lastSwipe) > 0.4 else { return }
        lastSwipe = Date()
        if dx > 0, startX < 44 || day == 0 { close(); return }
        step(dx < 0 ? 1 : -1)
    }

    private func step(_ delta: Int) {
        let count = min(10, forecast.daily.time.count)
        let next = day + delta
        guard (0..<count).contains(next) else { return }
        slide = delta > 0 ? .trailing : .leading
        selected = nil
        withAnimation(.smooth(duration: 0.38)) { day = next }
    }

    private func hourAt(_ x: CGFloat, _ proxy: ChartProxy, _ geo: GeometryProxy) -> Double? {
        guard let frame = proxy.plotFrame else { return nil }
        let origin = geo[frame].origin.x
        guard let h = proxy.value(atX: x - origin, as: Double.self) else { return nil }
        return min(23, max(0, h))
    }

    private func chart(_ s: Series, hour: Int) -> some View {
        Chart {
            if metric == .sun {
                RectangleMark(xStart: .value("От", 0.0), xEnd: .value("До", 23.0),
                              yStart: .value("Низ", -6.0), yEnd: .value("Верх", 0.0))
                    .foregroundStyle(p.ink.opacity(0.05))
                RectangleMark(xStart: .value("От", 0.0), xEnd: .value("До", 23.0),
                              yStart: .value("Низ", -12.0), yEnd: .value("Верх", -6.0))
                    .foregroundStyle(p.ink.opacity(0.08))
                RectangleMark(xStart: .value("От", 0.0), xEnd: .value("До", 23.0),
                              yStart: .value("Низ", -18.0), yEnd: .value("Верх", -12.0))
                    .foregroundStyle(p.ink.opacity(0.11))
            }
            ForEach(s.main) { pt in
                if s.bars {
                    RectangleMark(xStart: .value("Час", pt.x - 0.3), xEnd: .value("Час", pt.x + 0.3),
                                  yStart: .value("Низ", 0.0), yEnd: .value("Значение", pt.y))
                        .foregroundStyle(p.accent)
                        .cornerRadius(3)
                } else {
                    AreaMark(x: .value("Час", pt.x), yStart: .value("Низ", s.lo), yEnd: .value("Значение", pt.y))
                        .foregroundStyle(LinearGradient(colors: [p.accent.opacity(0.45), p.accent.opacity(0.0)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Час", pt.x), y: .value("Значение", pt.y), series: .value("Ряд", "основной"))
                        .foregroundStyle(p.accent)
                        .lineStyle(StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .interpolationMethod(.monotone)
                }
            }
            ForEach(s.second) { pt in
                LineMark(x: .value("Час", pt.x), y: .value("Значение", pt.y), series: .value("Ряд", "второй"))
                    .foregroundStyle(p.muted)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, dash: [5, 5]))
                    .interpolationMethod(.monotone)
            }
            ForEach(s.refLines) { line in
                RuleMark(y: .value("Уровень", line.y))
                    .foregroundStyle(line.prominent ? p.ink.opacity(0.5) : p.muted.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: line.prominent ? 1.5 : 1, dash: line.prominent ? [5, 4] : [3, 4]))
                    .annotation(position: .top, alignment: .leading, spacing: 2) {
                        Text(line.label)
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(line.prominent ? p.ink.opacity(0.75) : p.muted)
                    }
            }
            RuleMark(x: .value("Час", Double(hour)))
                .foregroundStyle(p.ink.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            if let point = s.main.first(where: { abs($0.x - Double(hour)) < 0.01 }) {
                PointMark(x: .value("Час", point.x), y: .value("Значение", point.y))
                    .symbolSize(420)
                    .foregroundStyle(p.accent.opacity(0.25))
                PointMark(x: .value("Час", point.x), y: .value("Значение", point.y))
                    .symbolSize(120)
                    .foregroundStyle(p.accent)
                PointMark(x: .value("Час", point.x), y: .value("Значение", point.y))
                    .symbolSize(36)
                    .foregroundStyle(p.solid)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                ChartTouchLayer(flags: flags) { point in
                    if let h = hourAt(point.x, proxy, geo) { selected = h }
                } onScrub: { point in
                    if let point, let h = hourAt(point.x, proxy, geo) { selected = h }
                    scrubbing = point != nil
                }
            }
        }
        .chartXScale(domain: 0.0...23.0, range: .plotDimension(padding: 14))
        .chartYScale(domain: s.lo...s.hi)
        .chartXAxis {
            AxisMarks(values: [0.0, 6.0, 12.0, 18.0, 23.0]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                AxisValueLabel(anchor: .top, collisionResolution: .disabled, horizontalSpacing: 0) {
                    if let h = value.as(Double.self) {
                        Text(String(format: "%02d", Int(h.rounded()))).font(.system(size: 11)).foregroundStyle(p.muted)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(s.format(v)).foregroundStyle(p.muted)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func facts(_ s: Series) -> some View {
        if let lo = s.main.min(by: { $0.y < $1.y }), let hi = s.main.max(by: { $0.y < $1.y }) {
            let avg = s.main.map(\.y).reduce(0, +) / Double(s.main.count)
            HStack(spacing: 8) {
                factBox("минимум", s.format(lo.y), "в " + timeLabel(lo.x))
                factBox("максимум", s.format(hi.y), "в " + timeLabel(hi.x))
                factBox("среднее", s.format(avg), "за сутки")
            }
        }
    }

    private func factBox(_ title: String, _ value: String, _ note: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 12)).foregroundStyle(p.muted)
            Text(value).font(.system(size: 17, weight: .heavy)).minimumScaleFactor(0.7).lineLimit(1)
            Text(note).font(.system(size: 12)).foregroundStyle(p.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .inner()
    }

    private func dayTitle(_ i: Int) -> String {
        i == 0 ? "сегодня" : forecast.format(forecast.daily.time[i], "d MMMM")
    }

    private func dayCard(_ i: Int) -> some View {
        let on = day == i
        let code = forecast.daily.weather_code[i] ?? 3
        return Button {
            guard i != day else { return }
            slide = i > day ? .trailing : .leading
            selected = nil
            withAnimation(.smooth(duration: 0.38)) { day = i }
        } label: {
            VStack(spacing: 4) {
                Text(forecast.format(forecast.daily.time[i], "EEE"))
                    .font(.system(size: 12))
                    .foregroundStyle(p.muted)
                Text(forecast.format(forecast.daily.time[i], "d"))
                    .font(.system(size: 20, weight: .heavy))
                WeatherIcon(code: code, day: true, size: 22)
                    .frame(height: 26)
                Text(deg(forecast.daily.temperature_2m_max[i]))
                    .font(.system(size: 14, weight: .heavy))
            }
            .frame(width: 64)
            .padding(.vertical, 10)
            .background(on ? p.chip : p.inner, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(on ? p.accent : Color.clear, lineWidth: 2))
        }
        .buttonStyle(PressStyle())
    }
}

// MARK: - Почасовой график дня из архива

struct ArchiveDaySheet: View {
    @EnvironmentObject var monitor: MonitorStore
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    @Environment(\.sheetPull) private var sheetPull

    let city: City
    var onClose: (() -> Void)? = nil
    @State private var year: Int
    @State private var month: Int
    @State private var day: Int
    @State private var hours: ArchiveDayHours?
    @State private var loading = false
    @State private var selected: Double?
    @State private var slide: Edge = .trailing
    @State private var flags = TouchFlags()
    @State private var lastSwipe = Date.distantPast

    private let genitive = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля",
                            "августа", "сентября", "октября", "ноября", "декабря"]

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    init(city: City, target: ArchiveDayTarget, onClose: (() -> Void)? = nil) {
        self.city = city
        self.onClose = onClose
        _year = State(initialValue: target.year)
        _month = State(initialValue: target.month)
        _day = State(initialValue: target.day)
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private var dateKey: String { "\(city.id)-\(year)-\(month)-\(day)" }

    private var currentDate: Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date()
    }

    private var weekdayTitle: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "EEEE, d MMMM yyyy"
        return capitalized(f.string(from: currentDate))
    }

    var body: some View {
        let hour = selected.map { min(23, max(0, Int($0.rounded()))) } ?? 12

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Температура · \(city.name)")
                            .font(.system(size: 20, weight: .heavy))
                            .lineLimit(1)
                        Text("\(day) \(genitive[max(0, min(11, month - 1))]) \(String(year))")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(p.muted)
                    }
                    Spacer()
                    Button { close() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(p.chip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Закрыть")
                }

                HStack(spacing: 8) {
                    Button { step(-1) } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(p.chip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .opacity(canStep(-1) ? 1 : 0.35)
                    }
                    .buttonStyle(PressStyle())
                    .disabled(!canStep(-1))

                    Text(weekdayTitle)
                        .font(.system(size: 14, weight: .heavy))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .contentTransition(.numericText())

                    Button { step(1) } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 15, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(p.chip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .opacity(canStep(1) ? 1 : 0.35)
                    }
                    .buttonStyle(PressStyle())
                    .disabled(!canStep(1))
                }
                .padding(6)
                .inner(radius: 20)

                ZStack(alignment: .top) {
                    dayContent(hour: hour)
                        .id(dateKey)
                        .transition(.asymmetric(
                            insertion: .move(edge: slide).combined(with: .opacity),
                            removal: .move(edge: slide == .trailing ? .leading : .trailing).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .padding(16)
            .background(DaySwipeHook(flags: flags) { left, startX in
                guard Date().timeIntervalSince(lastSwipe) > 0.4 else { return }
                lastSwipe = Date()
                if !left, startX < 36 { close(); return }
                step(left ? 1 : -1)
            })
            .background(SheetPullDownHook(flags: flags, onDrag: sheetPull.onDrag, onEnd: sheetPull.onEnd))
        }
        .contentMargins(.vertical, 12, for: .scrollIndicators)
        .foregroundStyle(p.ink)
        .sensoryFeedback(.selection, trigger: selected.map { Int($0.rounded()) })
        .sensoryFeedback(.selection, trigger: dateKey)
        .task(id: dateKey) {
            await loadHours()
        }
    }

    @ViewBuilder
    private func dayContent(hour: Int) -> some View {
        if let h = hours, !h.temp.isEmpty {
            let main = h.temp.first { Int($0.x) == hour }
            let second = h.feels.first { Int($0.x) == hour }
            let vals = h.temp.map(\.y)
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "%02d:00", hour))
                        .font(.system(size: 14))
                        .foregroundStyle(p.muted)
                    Text(main.map { deg($0.y) } ?? "—")
                        .font(.system(size: 52, weight: .heavy))
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.2), value: hour)
                    if let second {
                        Text("по ощущениям \(deg(second.y))")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(p.muted)
                    }
                    if let lo = vals.min(), let hi = vals.max() {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                Chip(text: "от \(deg(lo))")
                                Chip(text: "до \(deg(hi))")
                                if let norm = h.norm {
                                    Chip(text: "норма дня \(signed(norm))°")
                                }
                            }
                        }
                        .padding(.top, 8)
                    }
                }

                archiveChart(h, hour: hour)
                    .frame(height: 280)
                    .padding(.top, 18)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Сплошная линия: температура по часам. Пунктир: по ощущениям.")
                    Text("Нажмите на график или удерживайте и ведите пальцем — значения по часам. Свайп влево/вправо — соседний день.")
                }
                .font(.system(size: 13))
                .foregroundStyle(p.muted)

                if let lo = h.temp.min(by: { $0.y < $1.y }), let hi = h.temp.max(by: { $0.y < $1.y }) {
                    let avg = vals.reduce(0, +) / Double(vals.count)
                    let devNote = h.norm.map { "к норме \(signed(avg - $0))°" } ?? "за сутки"
                    HStack(spacing: 8) {
                        archiveFact("минимум", deg(lo.y), String(format: "в %02d:00", Int(lo.x)))
                        archiveFact("максимум", deg(hi.y), String(format: "в %02d:00", Int(hi.x)))
                        archiveFact("средняя", signed(avg) + "°", devNote)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if loading {
            VStack(spacing: 12) {
                ProgressView()
                Text("Загрузка почасового архива…")
                    .font(.system(size: 14))
                    .foregroundStyle(p.muted)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 320)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "calendar.badge.exclamationmark")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(p.muted)
                Text("Почасовые данные для этого дня недоступны")
                    .font(.system(size: 15, weight: .bold))
                    .multilineTextAlignment(.center)
                Button { Task { await loadHours() } } label: {
                    Text("Повторить")
                        .font(.system(size: 14, weight: .heavy))
                        .padding(.horizontal, 20)
                        .frame(height: 40)
                        .background(p.chip, in: Capsule())
                }
                .buttonStyle(PressStyle())
            }
            .frame(maxWidth: .infinity)
            .frame(height: 300)
        }
    }

    private func archiveChart(_ h: ArchiveDayHours, hour: Int) -> some View {
        let all = (h.temp + h.feels).map(\.y)
        let lo = (all.min() ?? 0) - 1.5
        let hi = max((all.max() ?? 1) + 1.5, lo + 2)

        return Chart {
            ForEach(h.temp) { pt in
                AreaMark(x: .value("Час", pt.x), yStart: .value("Низ", lo), yEnd: .value("Температура", pt.y))
                    .foregroundStyle(LinearGradient(colors: [p.accent.opacity(0.45), p.accent.opacity(0.0)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Час", pt.x), y: .value("Температура", pt.y), series: .value("Ряд", "температура"))
                    .foregroundStyle(p.accent)
                    .lineStyle(StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            ForEach(h.feels) { pt in
                LineMark(x: .value("Час", pt.x), y: .value("Температура", pt.y), series: .value("Ряд", "ощущается"))
                    .foregroundStyle(p.muted)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, dash: [5, 5]))
                    .interpolationMethod(.monotone)
            }
            if let norm = h.norm, norm >= lo && norm <= hi {
                RuleMark(y: .value("Норма", norm))
                    .foregroundStyle(p.ink.opacity(0.3))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            RuleMark(x: .value("Час", Double(hour)))
                .foregroundStyle(p.ink.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            if let point = h.temp.first(where: { Int($0.x) == hour }) {
                PointMark(x: .value("Час", point.x), y: .value("Температура", point.y))
                    .symbolSize(420)
                    .foregroundStyle(p.accent.opacity(0.25))
                PointMark(x: .value("Час", point.x), y: .value("Температура", point.y))
                    .symbolSize(120)
                    .foregroundStyle(p.accent)
                PointMark(x: .value("Час", point.x), y: .value("Температура", point.y))
                    .symbolSize(36)
                    .foregroundStyle(p.solid)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                ChartTouchLayer(flags: flags) { point in
                    if let hr = hourAt(point.x, proxy, geo) { selected = hr }
                } onScrub: { point in
                    if let point, let hr = hourAt(point.x, proxy, geo) { selected = hr }
                }
            }
        }
        .chartXScale(domain: 0.0...23.0, range: .plotDimension(padding: 14))
        .chartYScale(domain: lo...hi)
        .chartXAxis {
            AxisMarks(values: [0.0, 6.0, 12.0, 18.0, 23.0]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                AxisValueLabel(anchor: .top, collisionResolution: .disabled, horizontalSpacing: 0) {
                    if let hr = value.as(Double.self) {
                        Text(String(format: "%02d", Int(hr.rounded()))).font(.system(size: 11)).foregroundStyle(p.muted)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(deg(v)).foregroundStyle(p.muted)
                    }
                }
            }
        }
    }

    private func hourAt(_ x: CGFloat, _ proxy: ChartProxy, _ geo: GeometryProxy) -> Double? {
        guard let frame = proxy.plotFrame else { return nil }
        let origin = geo[frame].origin.x
        guard let h = proxy.value(atX: x - origin, as: Double.self) else { return nil }
        return min(23, max(0, h))
    }

    private func archiveFact(_ title: String, _ value: String, _ note: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 12)).foregroundStyle(p.muted)
            Text(value).font(.system(size: 17, weight: .heavy)).minimumScaleFactor(0.7).lineLimit(1)
            Text(note).font(.system(size: 12)).foregroundStyle(p.muted).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .inner()
    }

    private func canStep(_ delta: Int) -> Bool {
        guard let next = Self.calendar.date(byAdding: .day, value: delta, to: currentDate) else { return false }
        let minDate = Self.calendar.date(from: DateComponents(year: 1950, month: 1, day: 1))!
        let maxDate = Self.calendar.date(byAdding: .day, value: 15, to: Self.calendar.startOfDay(for: Date()))!
        return next >= minDate && next <= maxDate
    }

    private func step(_ delta: Int) {
        guard canStep(delta), let next = Self.calendar.date(byAdding: .day, value: delta, to: currentDate) else { return }
        let comps = Self.calendar.dateComponents([.year, .month, .day], from: next)
        guard let y = comps.year, let m = comps.month, let d = comps.day else { return }
        slide = delta > 0 ? .trailing : .leading
        selected = nil
        withAnimation(.smooth(duration: 0.36)) {
            year = y
            month = m
            day = d
        }
    }

    private func loadHours() async {
        let dk = monitor.dayKey(city, year, month, day)
        if let cached = monitor.dayHours[dk] {
            hours = cached
            loading = false
            return
        }
        hours = nil
        loading = true
        let fetched = await monitor.loadDayHours(city: city, year: year, month: month, day: day)
        guard !Task.isCancelled else { return }
        hours = fetched
        loading = false
    }
}
