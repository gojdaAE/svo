import SwiftUI
import Charts

private struct MonthDayEntry: Identifiable {
    let id: Int
    var x: Double { Double(id) }
    let stat: DayStat
}

private struct DayPrecipEntry: Identifiable {
    let id: Int
    var x: Double { Double(id) }
    let value: Double
}

struct MonthView: View {
    @EnvironmentObject var monitor: MonitorStore
    @Environment(\.palette) private var p
    let city: City

    @State private var year: Int
    @State private var month: Int
    @State private var day: Int?
    @State private var daySheet: ArchiveDayTarget?
    @State private var chartFlags = TouchFlags()
    @State private var precipFlags = TouchFlags()

    private let monthNames = ["Январь", "Февраль", "Март", "Апрель", "Май", "Июнь", "Июль",
                              "Август", "Сентябрь", "Октябрь", "Ноябрь", "Декабрь"]
    private let genitive = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля",
                            "августа", "сентября", "октября", "ноября", "декабря"]
    private let shortGen = ["янв", "фев", "мар", "апр", "мая", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"]

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    init(city: City) {
        self.city = city
        let comps = Calendar.current.dateComponents([.year, .month], from: Date())
        _year = State(initialValue: comps.year ?? 2026)
        _month = State(initialValue: comps.month ?? 1)
    }

    private var now: (year: Int, month: Int, day: Int) {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return (c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    private var isCurrent: Bool { year == now.year && month == now.month }

    private var isLoading: Bool { monitor.isLoading(city, year) }

    private var rows: [DayStat]? { monitor.months[monitor.key(city, year, month)] }

    private var length: Int {
        let first = Self.calendar.date(from: DateComponents(year: year, month: month, day: 1))!
        return Self.calendar.range(of: .day, in: .month, for: first)!.count
    }

    private var selectedDay: Int {
        min(day ?? defaultDay, length)
    }

    private var defaultDay: Int {
        if isCurrent { return max(1, now.day) }
        return 1
    }

    private func canHaveHourly(_ d: Int) -> Bool {
        guard let target = Self.calendar.date(from: DateComponents(year: year, month: month, day: d)) else { return false }
        let maxDate = Self.calendar.date(byAdding: .day, value: 15, to: Self.calendar.startOfDay(for: Date()))!
        return target <= maxDate
    }

    var body: some View {
        VStack(spacing: 14) {
            dayCard.appear(0)
            calendarCard.appear(0.08)
            tempChartCard.appear(0.12)
            precipChartCard.appear(0.14)
            summaryCard.appear(0.16)
            Text("Норма — среднее за 1991–2020 по реанализу ERA5 для того же числа. Данные: Open-Meteo.com")
                .font(.system(size: 12))
                .foregroundStyle(p.muted)
                .multilineTextAlignment(.center)
        }
        .animation(.smooth, value: month)
        .sensoryFeedback(.selection, trigger: selectedDay)
        .onAppear { consumeRequestedMonth() }
        .onChange(of: monitor.requestedMonth[city.id]) { _, _ in consumeRequestedMonth() }
        .task(id: "\(city.id)-\(year)-\(month)") {
            consumeRequestedMonth()
            await monitor.load(city: city, year: year, month: month)
        }
        .sheet(item: $daySheet) { target in
            ArchiveDaySheet(city: city, target: target)
                .environmentObject(monitor)
                .environment(\.palette, p)
        }
    }

    private func consumeRequestedMonth() {
        guard let req = monitor.requestedMonth[city.id] else { return }
        monitor.requestedMonth[city.id] = nil
        if year != req.year || month != req.month {
            year = req.year
            month = req.month
            day = nil
        }
    }

    // MARK: Выбранный день

    private var dayCard: some View {
        let stat = rows.flatMap { $0.indices.contains(selectedDay - 1) ? $0[selectedDay - 1] : nil }
        let canOpenChart = (stat?.hasData == true) || canHaveHourly(selectedDay)
        return VStack(alignment: .leading, spacing: 4) {
            Label13(text: "\(city.name) · \(selectedDay) \(genitive[month - 1]) \(String(year))")
            Text(stat?.deviation.map { signed($0) + "°" } ?? stat?.mean.map { signed($0) + "°" } ?? (isLoading ? "…" : "—"))
                .font(.system(size: 56, weight: .heavy))
                .padding(.top, 6)
                .contentTransition(.numericText())
            Text(words(stat?.deviation, hasData: stat?.hasData == true))
                .font(.system(size: 15, weight: .heavy))
            HStack(spacing: 8) {
                statBox("минимум", stat?.min)
                statBox("средняя", stat?.mean)
                statBox("максимум", stat?.max)
            }
            .padding(.top, 10)
            HStack {
                Text("осадки \(stat?.precip.map { num($0) + " мм" } ?? "—")")
                Spacer()
                Text("норма дня \(stat?.norm.map { signed($0) + "°" } ?? "—")")
            }
            .font(.system(size: 13))
            .foregroundStyle(p.muted)
            .padding(.top, 8)

            Button {
                daySheet = ArchiveDayTarget(year: year, month: month, day: selectedDay)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.system(size: 14, weight: .bold))
                    Text("График температуры за день")
                        .font(.system(size: 14, weight: .heavy))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(p.muted)
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(p.chip.opacity(canOpenChart ? 1 : 0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PressStyle())
            .disabled(!canOpenChart)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }

    private func words(_ d: Double?, hasData: Bool) -> String {
        guard let d else { return hasData ? "нормы для дня нет" : "данных за этот день пока нет" }
        if d < -0.05 { return "холоднее нормы дня" }
        if d > 0.05 { return "теплее нормы дня" }
        return "ровно норма"
    }

    private func statBox(_ title: String, _ value: Double?) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 12)).foregroundStyle(p.muted)
            Text(value.map { signed($0) + "°" } ?? "—").font(.system(size: 18, weight: .heavy))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .inner()
    }

    // MARK: Календарь

    private var calendarCard: some View {
        let first = Self.calendar.date(from: DateComponents(year: year, month: month, day: 1))!
        let offset = (Self.calendar.component(.weekday, from: first) + 5) % 7
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        let weekdays = ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"]

        return VStack(spacing: 10) {
            HStack(spacing: 6) {
                navButton("chevron.left.2", label: "Предыдущий год", action: { shift(-12) }, enabled: true)
                navButton("chevron.left", label: "Предыдущий месяц", action: { shift(-1) }, enabled: true)
                Text("\(monthNames[month - 1]) \(String(year))")
                    .font(.system(size: 17, weight: .heavy))
                    .frame(maxWidth: .infinity)
                    .contentTransition(.numericText())
                navButton("chevron.right", label: "Следующий месяц", action: { shift(1) }, enabled: canMove(1))
                navButton("chevron.right.2", label: "Следующий год", action: { shift(12) }, enabled: canMove(12))
            }
            HStack(spacing: 4) {
                ForEach(weekdays, id: \.self) { w in
                    Text(w)
                        .font(.system(size: 11))
                        .foregroundStyle(p.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(Array((-offset)..<length), id: \.self) { idx in
                    if idx < 0 {
                        Color.clear.frame(height: 48)
                    } else {
                        cell(idx + 1)
                    }
                }
            }
            .id("\(year)-\(month)")
            HStack(alignment: .center) {
                Text("В клетке отклонение от нормы: синий холоднее, оранжевый теплее. Повторное нажатие — график дня")
                    .font(.system(size: 12))
                    .foregroundStyle(p.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !isCurrent {
                    Button {
                        withAnimation(.smooth) { year = now.year; month = now.month; day = nil }
                    } label: {
                        Chip(text: "Сегодня")
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .padding(14)
        .glass()
    }

    private func navButton(_ symbol: String, label: String, action: @escaping () -> Void, enabled: Bool) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .frame(width: 44, height: 44)
                .background(p.chip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func cell(_ d: Int) -> some View {
        let stat = rows.flatMap { $0.indices.contains(d - 1) ? $0[d - 1] : nil }
        let dev = stat?.deviation
        let fallbackMean = dev == nil ? stat?.mean : nil
        let hasVal = dev != nil || fallbackMean != nil
        let strong = (dev.map { abs($0) > 3 }) ?? false
        let fill: Color = {
            if let dev {
                if dev < 0 { return strong ? Color(hex: 0x1F5FBF) : Color(hex: 0xBCD6FB) }
                return strong ? Color(hex: 0xB4530F) : Color(hex: 0xFFD8A8)
            }
            return fallbackMean != nil ? p.chip : p.inner
        }()
        let text: Color = {
            if dev != nil { return strong ? .white : Color(hex: 0x10233F) }
            return fallbackMean != nil ? p.ink : p.muted
        }()
        return Button {
            if selectedDay == d, (stat?.hasData == true || canHaveHourly(d)) {
                daySheet = ArchiveDayTarget(year: year, month: month, day: d)
            } else {
                withAnimation(.snappy(duration: 0.22)) { day = d }
            }
        } label: {
            VStack(spacing: 0) {
                Text("\(d)").font(.system(size: hasVal ? 11 : 14))
                if let val = dev ?? fallbackMean {
                    Text(signed(val)).font(.system(size: 12, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .opacity(hasVal ? 1 : 0.55)
            .foregroundStyle(text)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selectedDay == d ? p.ink : Color.clear, lineWidth: 2))
        }
        .buttonStyle(PressStyle())
    }

    private func canMove(_ delta: Int) -> Bool {
        (year * 12 + month - 1 + delta) <= (now.year * 12 + now.month - 1)
    }

    private func shift(_ delta: Int) {
        var index = year * 12 + month - 1 + delta
        index = min(index, now.year * 12 + now.month - 1)
        index = max(index, 1950 * 12)
        year = index / 12
        month = index % 12 + 1
        day = nil
    }

    // MARK: Графики месяца

    private var tempChartCard: some View {
        let entries: [MonthDayEntry] = (rows ?? []).enumerated().map { MonthDayEntry(id: $0.offset + 1, stat: $0.element) }
        let rangeEntries = entries.filter { $0.stat.min != nil && $0.stat.max != nil }
        let normEntries = entries.filter { $0.stat.norm != nil }
        let meanEntries = entries.filter { $0.stat.mean != nil }
        let lo = (entries.compactMap { $0.stat.min ?? $0.stat.mean }.min() ?? 0) - 2
        let hi = (entries.compactMap { $0.stat.max ?? $0.stat.mean }.max() ?? 1) + 2
        let curStat = rows.flatMap { $0.indices.contains(selectedDay - 1) ? $0[selectedDay - 1] : nil }
        let canOpenChart = (curStat?.hasData == true) || canHaveHourly(selectedDay)
        let xTicks = [1, 5, 10, 15, 20, 25, length].map(Double.init)

        return VStack(alignment: .leading, spacing: 10) {
            Label13(text: "Температура за месяц")
            if meanEntries.isEmpty {
                Text(isLoading ? "загрузка…" : "данных пока нет").font(.system(size: 14)).foregroundStyle(p.muted)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center) {
                        Text("\(selectedDay) \(genitive[month - 1])")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(p.muted)
                        Spacer()
                        if canOpenChart {
                            Button {
                                daySheet = ArchiveDayTarget(year: year, month: month, day: selectedDay)
                            } label: {
                                HStack(spacing: 4) {
                                    Text("по часам")
                                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                                }
                                .font(.system(size: 12, weight: .bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(p.chip, in: Capsule())
                            }
                            .buttonStyle(PressStyle())
                        }
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(curStat?.mean.map { signed($0) + "°" } ?? "—")
                            .font(.system(size: 38, weight: .heavy))
                            .contentTransition(.numericText())
                            .animation(.snappy(duration: 0.18), value: selectedDay)
                        if let norm = curStat?.norm {
                            let devText = curStat?.deviation.map { " (\(signed($0))°)" } ?? ""
                            Text("норма \(signed(norm))°\(devText)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(p.muted)
                                .lineLimit(1)
                        }
                    }

                    if curStat?.min != nil || curStat?.max != nil {
                        HStack(spacing: 8) {
                            if let loVal = curStat?.min { Chip(text: "мин \(signed(loVal))°") }
                            if let hiVal = curStat?.max { Chip(text: "макс \(signed(hiVal))°") }
                        }
                        .padding(.top, 2)
                    }
                }

                Chart {
                    ForEach(rangeEntries) { e in
                        AreaMark(x: .value("День", e.x), yStart: .value("Мин", e.stat.min!), yEnd: .value("Макс", e.stat.max!),
                                 series: .value("Ряд", "диапазон"))
                            .foregroundStyle(p.accent.opacity(0.2))
                            .interpolationMethod(.catmullRom)
                    }
                    ForEach(normEntries) { e in
                        LineMark(x: .value("День", e.x), y: .value("Норма", e.stat.norm!), series: .value("Ряд", "норма"))
                            .foregroundStyle(p.muted)
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 4]))
                            .interpolationMethod(.catmullRom)
                    }
                    ForEach(meanEntries) { e in
                        LineMark(x: .value("День", e.x), y: .value("Средняя", e.stat.mean!), series: .value("Ряд", "средняя"))
                            .foregroundStyle(p.accent)
                            .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                            .interpolationMethod(.catmullRom)
                    }
                    RuleMark(x: .value("День", Double(selectedDay)))
                        .foregroundStyle(p.ink.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    if let meanVal = curStat?.mean {
                        PointMark(x: .value("День", Double(selectedDay)), y: .value("Средняя", meanVal))
                            .symbolSize(360)
                            .foregroundStyle(p.accent.opacity(0.25))
                        PointMark(x: .value("День", Double(selectedDay)), y: .value("Средняя", meanVal))
                            .symbolSize(110)
                            .foregroundStyle(p.accent)
                        PointMark(x: .value("День", Double(selectedDay)), y: .value("Средняя", meanVal))
                            .symbolSize(32)
                            .foregroundStyle(p.solid)
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        ChartTouchLayer(flags: chartFlags) { pt in
                            if let d = dayAt(pt.x, proxy, geo) { day = d }
                        } onScrub: { pt in
                            if let pt, let d = dayAt(pt.x, proxy, geo) { day = d }
                        }
                    }
                }
                .chartXScale(domain: 1.0...Double(max(2, length)), range: .plotDimension(padding: 12))
                .chartYScale(domain: lo...max(hi, lo + 1))
                .chartXAxis {
                    AxisMarks(values: xTicks) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                        AxisValueLabel(anchor: .top, collisionResolution: .disabled, horizontalSpacing: 0) {
                            if let d = v.as(Double.self) {
                                Text("\(Int(d.rounded()))").font(.system(size: 11)).foregroundStyle(p.muted)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                        AxisValueLabel {
                            if let x = v.as(Double.self) {
                                Text(deg(x)).font(.system(size: 11)).foregroundStyle(p.muted).frame(width: 36, alignment: .leading)
                            }
                        }
                    }
                }
                .frame(height: 210)
                Text("Нажмите или удерживайте и ведите пальцем по графику — значения по дням. Сплошная — средняя, пунктир — норма, полоса — мин/макс")
                    .font(.system(size: 12)).foregroundStyle(p.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }

    private func dayAt(_ x: CGFloat, _ proxy: ChartProxy, _ geo: GeometryProxy) -> Int? {
        guard let frame = proxy.plotFrame else { return nil }
        let origin = geo[frame].origin.x
        guard let val = proxy.value(atX: x - origin, as: Double.self) else { return nil }
        return min(length, max(1, Int(val.rounded())))
    }

    private var precipChartCard: some View {
        let bars: [DayPrecipEntry] = (rows ?? []).enumerated().compactMap { i, st in st.precip.map { DayPrecipEntry(id: i + 1, value: $0) } }
        let total = bars.reduce(0) { $0 + $1.value }
        let xTicks = [1, 5, 10, 15, 20, 25, length].map(Double.init)
        let selPrecip = bars.first(where: { $0.id == selectedDay }).map { num($0.value) } ?? "—"

        return VStack(alignment: .leading, spacing: 8) {
            Label13(text: "Осадки за месяц")
            if bars.isEmpty {
                Text(isLoading ? "загрузка…" : "данных пока нет").font(.system(size: 14)).foregroundStyle(p.muted)
            } else {
                Chart {
                    ForEach(bars) { e in
                        RectangleMark(xStart: .value("День", e.x - 0.33), xEnd: .value("День", e.x + 0.33),
                                      yStart: .value("Низ", 0.0), yEnd: .value("мм", e.value))
                            .foregroundStyle(e.id == selectedDay ? p.ink : p.accent)
                            .cornerRadius(2)
                    }
                    RuleMark(x: .value("День", Double(selectedDay)))
                        .foregroundStyle(p.ink.opacity(0.28))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        ChartTouchLayer(flags: precipFlags) { pt in
                            if let d = dayAt(pt.x, proxy, geo) { day = d }
                        } onScrub: { pt in
                            if let pt, let d = dayAt(pt.x, proxy, geo) { day = d }
                        }
                    }
                }
                .chartXScale(domain: 1.0...Double(max(2, length)), range: .plotDimension(padding: 12))
                .chartYScale(domain: 0...max(5, (bars.map(\.value).max() ?? 0) * 1.15))
                .chartXAxis {
                    AxisMarks(values: xTicks) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                        AxisValueLabel(anchor: .top, collisionResolution: .disabled, horizontalSpacing: 0) {
                            if let d = v.as(Double.self) {
                                Text("\(Int(d.rounded()))").font(.system(size: 11)).foregroundStyle(p.muted)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                        AxisValueLabel {
                            if let x = v.as(Double.self) {
                                Text(num(x, 0)).font(.system(size: 11)).foregroundStyle(p.muted).frame(width: 36, alignment: .leading)
                            }
                        }
                    }
                }
                .frame(height: 160)
                Text("Выбранный день (\(selectedDay) \(shortGen[month - 1])): \(selPrecip) мм · Всего за месяц: \(num(total)) мм")
                    .font(.system(size: 12)).foregroundStyle(p.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }

    // MARK: Сводка за месяц

    private var summaryCard: some View {
        let indexed = (rows ?? []).enumerated().filter { $0.element.mean != nil }
        let means = indexed.compactMap { $0.element.mean }
        let norms = (rows ?? []).compactMap(\.norm)
        let coldest: (day: Int, val: Double)? = indexed.reduce(nil) { best, item in
            guard let v = item.element.min ?? item.element.mean else { return best }
            if best == nil || v < best!.val { return (item.offset + 1, v) }
            return best
        }
        let hottest: (day: Int, val: Double)? = indexed.reduce(nil) { best, item in
            guard let v = item.element.max ?? item.element.mean else { return best }
            if best == nil || v > best!.val { return (item.offset + 1, v) }
            return best
        }
        let rain = indexed.compactMap { $0.element.precip }.reduce(0, +)
        let pNorm = monitor.precipNorm(city: city, month: month)

        return VStack(alignment: .leading, spacing: 10) {
            Label13(text: "За месяц")
            if means.isEmpty {
                Text("данных пока нет").font(.system(size: 15, weight: .heavy))
            } else {
                let avgMean = means.reduce(0, +) / Double(means.count)
                let avgNorm: Double? = norms.isEmpty ? nil : norms.reduce(0, +) / Double(norms.count)
                let tempColor = p.trendColor(actual: avgMean, norm: avgNorm, threshold: 0.05)
                let rainColor = p.trendColor(actual: rain, norm: pNorm, threshold: 0.5)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Температура").font(.system(size: 13, weight: .bold)).foregroundStyle(p.muted)
                    HStack(alignment: .top, spacing: 8) {
                        summaryMetric("факт", signed(avgMean) + "°", color: tempColor)
                        summaryMetric("норма", avgNorm.map { signed($0) + "°" } ?? "—")
                        summaryDateMetric("мин", coldest.map { signed($0.val) + "°" } ?? "—",
                                          note: coldest.map { "\($0.day) \(shortGen[month - 1])" },
                                          day: coldest?.day)
                        summaryDateMetric("макс", hottest.map { signed($0.val) + "°" } ?? "—",
                                          note: hottest.map { "\($0.day) \(shortGen[month - 1])" },
                                          day: hottest?.day)
                    }
                }
                .padding(14)
                .inner(radius: 22)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Осадки").font(.system(size: 13, weight: .bold)).foregroundStyle(p.muted)
                    HStack(alignment: .top, spacing: 8) {
                        summaryMetric("факт", "\(num(rain)) мм", color: rainColor)
                        summaryMetric("норма", pNorm.map { "\(num($0, 0)) мм" } ?? "—")
                    }
                }
                .padding(14)
                .inner(radius: 22)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }

    private func summaryMetric(_ label: String, _ value: String, color: Color? = nil) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.system(size: 12)).foregroundStyle(p.muted)
            Text(value)
                .font(.system(size: 17, weight: .heavy))
                .foregroundStyle(color ?? p.ink)
                .minimumScaleFactor(0.75)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func summaryDateMetric(_ label: String, _ value: String, note: String?, day: Int?) -> some View {
        let body = VStack(spacing: 2) {
            Text(label).font(.system(size: 12)).foregroundStyle(p.muted)
            Text(value)
                .font(.system(size: 17, weight: .heavy))
                .minimumScaleFactor(0.75)
                .lineLimit(1)
            if let note {
                Text(note)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.accent)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        if let day {
            Button { daySheet = ArchiveDayTarget(year: year, month: month, day: day) } label: { body }
                .buttonStyle(PressStyle())
        } else {
            body
        }
    }
}

// MARK: - Монитор года

private struct YearDayEntry: Identifiable {
    let id: Int
    var x: Double { Double(id) }
    let month: Int
    let day: Int
    let stat: DayStat
}

private struct MonthPrecipEntry: Identifiable {
    let id: Int
    var x: Double { Double(id) }
    let value: Double
}

private struct MonthSummary {
    let month: Int
    var min: Double?
    var minDay: Int?
    var mean: Double?
    var max: Double?
    var maxDay: Int?
    var precip: Double?
    var norm: Double?
    var daysWithData: Int

    var deviation: Double? {
        guard let mean, let norm else { return nil }
        return mean - norm
    }
}

struct YearView: View {
    @EnvironmentObject var monitor: MonitorStore
    @Environment(\.palette) private var p
    let city: City
    var openMonth: ((Int, Int) -> Void)? = nil

    @State private var year: Int
    @State private var selectedMonth: Int
    @State private var selectedDayOfYear: Int?
    @State private var daySheet: ArchiveDayTarget?
    @State private var yearChartFlags = TouchFlags()

    private let monthNames = ["Январь", "Февраль", "Март", "Апрель", "Май", "Июнь", "Июль",
                              "Август", "Сентябрь", "Октябрь", "Ноябрь", "Декабрь"]
    private let shortMonths = ["Янв", "Фев", "Мар", "Апр", "Май", "Июн", "Июл", "Авг", "Сен", "Окт", "Ноя", "Дек"]
    private let shortGen = ["янв", "фев", "мар", "апр", "мая", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"]
    private let monthLetters = ["Я", "Ф", "М", "А", "М", "И", "И", "А", "С", "О", "Н", "Д"]

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    init(city: City, openMonth: ((Int, Int) -> Void)? = nil) {
        self.city = city
        self.openMonth = openMonth
        let comps = Calendar.current.dateComponents([.year, .month], from: Date())
        _year = State(initialValue: comps.year ?? 2026)
        _selectedMonth = State(initialValue: comps.month ?? 1)
    }

    private var now: (year: Int, month: Int) {
        let c = Calendar.current.dateComponents([.year, .month], from: Date())
        return (c.year ?? 2026, c.month ?? 1)
    }

    private var isCurrentYear: Bool { year == now.year }
    private var isLoading: Bool { monitor.isLoading(city, year) }
    private var allMonths: [[DayStat]]? { monitor.years[monitor.yearKey(city, year)] }

    private func monthLength(_ m: Int) -> Int {
        let first = Self.calendar.date(from: DateComponents(year: year, month: m, day: 1))!
        return Self.calendar.range(of: .day, in: .month, for: first)!.count
    }

    private var monthStarts: [Int] {
        var starts: [Int] = []
        var acc = 1
        for m in 1...12 {
            starts.append(acc)
            acc += monthLength(m)
        }
        return starts
    }

    private var yearLength: Int {
        (1...12).reduce(0) { $0 + monthLength($1) }
    }

    private var yearEntries: [YearDayEntry] {
        guard let allMonths, allMonths.count == 12 else { return [] }
        var list: [YearDayEntry] = []
        var idx = 1
        for m in 1...12 {
            for (dIdx, st) in allMonths[m - 1].enumerated() {
                list.append(YearDayEntry(id: idx, month: m, day: dIdx + 1, stat: st))
                idx += 1
            }
        }
        return list
    }

    private func summary(for m: Int) -> MonthSummary {
        let days = (allMonths != nil && allMonths!.indices.contains(m - 1)) ? allMonths![m - 1] : []
        let valid = days.filter { $0.mean != nil }
        let mean: Double? = valid.isEmpty ? nil : valid.compactMap(\.mean).reduce(0, +) / Double(valid.count)
        let normSource = valid.isEmpty ? days.compactMap(\.norm) : valid.compactMap(\.norm)
        let norm: Double? = normSource.isEmpty ? nil : normSource.reduce(0, +) / Double(normSource.count)

        var minVal: Double?
        var minDay: Int?
        var maxVal: Double?
        var maxDay: Int?
        for (i, st) in days.enumerated() {
            if let lo = st.min ?? st.mean {
                if minVal == nil || lo < minVal! { minVal = lo; minDay = i + 1 }
            }
            if let hi = st.max ?? st.mean {
                if maxVal == nil || hi > maxVal! { maxVal = hi; maxDay = i + 1 }
            }
        }
        let precipVals = valid.isEmpty ? [] : days.compactMap(\.precip)
        let precip: Double? = precipVals.isEmpty ? nil : precipVals.reduce(0, +)

        return MonthSummary(month: m, min: minVal, minDay: minDay, mean: mean,
                            max: maxVal, maxDay: maxDay, precip: precip, norm: norm,
                            daysWithData: valid.count)
    }

    private var activeYearDayIndex: Int {
        if let d = selectedDayOfYear { return min(max(1, d), max(1, yearLength)) }
        let starts = monthStarts
        let base = starts[selectedMonth - 1]
        if isCurrentYear && selectedMonth == now.month {
            let curDay = Calendar.current.component(.day, from: Date())
            return min(yearLength, base + max(0, curDay - 1))
        }
        return base
    }

    private func canHaveHourly(month: Int, day: Int) -> Bool {
        guard let target = Self.calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return false }
        let maxDate = Self.calendar.date(byAdding: .day, value: 15, to: Self.calendar.startOfDay(for: Date()))!
        return target <= maxDate
    }

    var body: some View {
        VStack(spacing: 14) {
            monthCard.appear(0)
            monthsGridCard.appear(0.08)
            tempChartCard.appear(0.12)
            precipChartCard.appear(0.14)
            summaryCard.appear(0.16)
            Text("Норма — среднее за 1991–2020 по реанализу ERA5 для каждого числа года. Данные: Open-Meteo.com")
                .font(.system(size: 12))
                .foregroundStyle(p.muted)
                .multilineTextAlignment(.center)
        }
        .animation(.smooth, value: year)
        .sensoryFeedback(.selection, trigger: selectedMonth)
        .sensoryFeedback(.selection, trigger: selectedDayOfYear)
        .onChange(of: year) { _, _ in selectedDayOfYear = nil }
        .task(id: "\(city.id)-\(year)") {
            await monitor.loadYear(city: city, year: year)
        }
        .sheet(item: $daySheet) { target in
            ArchiveDaySheet(city: city, target: target)
                .environmentObject(monitor)
                .environment(\.palette, p)
        }
    }

    // MARK: Выбранный месяц года

    private var monthCard: some View {
        let s = summary(for: selectedMonth)
        return VStack(alignment: .leading, spacing: 4) {
            Label13(text: "\(city.name) · \(monthNames[selectedMonth - 1]) \(String(year))")
            Text(s.deviation.map { signed($0) + "°" } ?? s.mean.map { signed($0) + "°" } ?? (isLoading ? "…" : "—"))
                .font(.system(size: 56, weight: .heavy))
                .padding(.top, 6)
                .contentTransition(.numericText())
            Text(monthWords(s.deviation, hasData: s.daysWithData > 0))
                .font(.system(size: 15, weight: .heavy))

            HStack(spacing: 8) {
                recordBox("минимум", s.min, day: s.minDay)
                VStack(spacing: 2) {
                    Text("средняя").font(.system(size: 12)).foregroundStyle(p.muted)
                    Text(s.mean.map { signed($0) + "°" } ?? "—").font(.system(size: 18, weight: .heavy))
                    Text(s.daysWithData > 0 ? "\(s.daysWithData) дн." : " ")
                        .font(.system(size: 11))
                        .foregroundStyle(p.muted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .inner()
                recordBox("максимум", s.max, day: s.maxDay)
            }
            .padding(.top, 10)

            HStack {
                Text("осадки \(s.precip.map { num($0) + " мм" } ?? "—")")
                Spacer()
                Text("норма месяца \(s.norm.map { signed($0) + "°" } ?? "—")")
            }
            .font(.system(size: 13))
            .foregroundStyle(p.muted)
            .padding(.top, 8)

            if let openMonth {
                let canOpen = (year * 12 + selectedMonth - 1) <= (now.year * 12 + now.month - 1)
                Button {
                    openMonth(year, selectedMonth)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar")
                            .font(.system(size: 14, weight: .bold))
                        Text("Календарь и дни месяца")
                            .font(.system(size: 14, weight: .heavy))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(p.muted)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(p.chip.opacity(canOpen ? 1 : 0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(PressStyle())
                .disabled(!canOpen)
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }

    @ViewBuilder
    private func recordBox(_ title: String, _ value: Double?, day: Int?) -> some View {
        if let day {
            Button {
                daySheet = ArchiveDayTarget(year: year, month: selectedMonth, day: day)
            } label: {
                VStack(spacing: 2) {
                    Text(title).font(.system(size: 12)).foregroundStyle(p.muted)
                    Text(value.map { signed($0) + "°" } ?? "—").font(.system(size: 18, weight: .heavy))
                    Text("\(day) \(shortGen[selectedMonth - 1])")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.accent)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .inner()
            }
            .buttonStyle(PressStyle())
        } else {
            VStack(spacing: 2) {
                Text(title).font(.system(size: 12)).foregroundStyle(p.muted)
                Text("—").font(.system(size: 18, weight: .heavy))
                Text(" ").font(.system(size: 11))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .inner()
        }
    }

    private func monthWords(_ d: Double?, hasData: Bool) -> String {
        guard let d else { return hasData ? "нормы для месяца нет" : "данных за этот месяц пока нет" }
        if d < -0.05 { return "холоднее нормы месяца" }
        if d > 0.05 { return "теплее нормы месяца" }
        return "около нормы месяца"
    }

    // MARK: Сетка месяцев года

    private var monthsGridCard: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

        return VStack(spacing: 10) {
            HStack(spacing: 6) {
                yearNavButton("chevron.left.2", label: "На 5 лет назад", action: { shiftYear(-5) }, enabled: year > 1950)
                yearNavButton("chevron.left", label: "Предыдущий год", action: { shiftYear(-1) }, enabled: year > 1950)
                Text(String(year))
                    .font(.system(size: 18, weight: .heavy))
                    .frame(maxWidth: .infinity)
                    .contentTransition(.numericText())
                yearNavButton("chevron.right", label: "Следующий год", action: { shiftYear(1) }, enabled: year < now.year)
                yearNavButton("chevron.right.2", label: "На 5 лет вперёд", action: { shiftYear(5) }, enabled: year < now.year)
            }
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(1...12, id: \.self) { m in monthCell(m) }
            }
            HStack(alignment: .center) {
                Text("В клетке отклонение месяца от нормы: синий холоднее, оранжевый теплее")
                    .font(.system(size: 12))
                    .foregroundStyle(p.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !isCurrentYear {
                    Button {
                        withAnimation(.smooth) {
                            year = now.year
                            selectedMonth = now.month
                            selectedDayOfYear = nil
                        }
                    } label: {
                        Chip(text: "Сегодня")
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .padding(14)
        .glass()
    }

    private func yearNavButton(_ symbol: String, label: String, action: @escaping () -> Void, enabled: Bool) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .frame(width: 44, height: 44)
                .background(p.chip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func monthCell(_ m: Int) -> some View {
        let s = summary(for: m)
        let dev = s.deviation
        let fallbackMean = dev == nil ? s.mean : nil
        let hasVal = dev != nil || fallbackMean != nil
        let strong = (dev.map { abs($0) > 2.0 }) ?? false
        let fill: Color = {
            if let dev {
                if dev < 0 { return strong ? Color(hex: 0x1F5FBF) : Color(hex: 0xBCD6FB) }
                return strong ? Color(hex: 0xB4530F) : Color(hex: 0xFFD8A8)
            }
            return fallbackMean != nil ? p.chip : p.inner
        }()
        let text: Color = {
            if dev != nil { return strong ? .white : Color(hex: 0x10233F) }
            return fallbackMean != nil ? p.ink : p.muted
        }()
        let canOpen = (year * 12 + m - 1) <= (now.year * 12 + now.month - 1)

        return Button {
            if selectedMonth == m, canOpen, let openMonth {
                openMonth(year, m)
            } else {
                selectedDayOfYear = nil
                withAnimation(.snappy(duration: 0.22)) { selectedMonth = m }
            }
        } label: {
            VStack(spacing: 2) {
                Text(shortMonths[m - 1])
                    .font(.system(size: 12, weight: .bold))
                if let val = dev ?? fallbackMean {
                    Text(signed(val) + "°")
                        .font(.system(size: 13, weight: .heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                } else {
                    Text("—")
                        .font(.system(size: 12))
                }
            }
            .opacity(hasVal ? 1 : 0.55)
            .foregroundStyle(text)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(selectedMonth == m ? p.ink : Color.clear, lineWidth: 2))
        }
        .buttonStyle(PressStyle())
    }

    private func shiftYear(_ delta: Int) {
        let next = min(now.year, max(1950, year + delta))
        guard next != year else { return }
        year = next
        if next == now.year && selectedMonth > now.month {
            selectedMonth = now.month
        }
    }

    // MARK: Графики года

    private var tempChartCard: some View {
        let entries = yearEntries
        let rangeEntries = entries.filter { $0.stat.min != nil && $0.stat.max != nil }
        let normEntries = entries.filter { $0.stat.norm != nil }
        let meanEntries = entries.filter { $0.stat.mean != nil }
        let lo = (entries.compactMap { $0.stat.min ?? $0.stat.mean ?? $0.stat.norm }.min() ?? -10) - 2
        let hi = max((entries.compactMap { $0.stat.max ?? $0.stat.mean ?? $0.stat.norm }.max() ?? 10) + 2, lo + 2)
        let starts = monthStarts
        let selStart = Double(starts[selectedMonth - 1])
        let selEnd = Double(selectedMonth < 12 ? starts[selectedMonth] - 1 : yearLength)
        let activeIdx = activeYearDayIndex
        let activeEntry = entries.indices.contains(activeIdx - 1) ? entries[activeIdx - 1] : nil
        let canOpenActive = activeEntry.map { $0.stat.hasData || canHaveHourly(month: $0.month, day: $0.day) } ?? false

        return VStack(alignment: .leading, spacing: 10) {
            Label13(text: "Температура за год")
            if meanEntries.isEmpty {
                Text(isLoading ? "загрузка…" : "данных пока нет").font(.system(size: 14)).foregroundStyle(p.muted)
            } else {
                if let e = activeEntry {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .center) {
                            Text("\(e.day) \(shortGen[e.month - 1]) \(String(year))")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(p.muted)
                            Spacer()
                            if canOpenActive {
                                Button {
                                    daySheet = ArchiveDayTarget(year: year, month: e.month, day: e.day)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("по часам")
                                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                                    }
                                    .font(.system(size: 12, weight: .bold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(p.chip, in: Capsule())
                                }
                                .buttonStyle(PressStyle())
                            }
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(e.stat.mean.map { signed($0) + "°" } ?? "—")
                                .font(.system(size: 38, weight: .heavy))
                                .contentTransition(.numericText())
                                .animation(.snappy(duration: 0.18), value: activeIdx)
                            if let norm = e.stat.norm {
                                let devText = e.stat.deviation.map { " (\(signed($0))°)" } ?? ""
                                Text("норма \(signed(norm))°\(devText)")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(p.muted)
                                    .lineLimit(1)
                            }
                        }

                        if e.stat.min != nil || e.stat.max != nil {
                            HStack(spacing: 8) {
                                if let loVal = e.stat.min { Chip(text: "мин \(signed(loVal))°") }
                                if let hiVal = e.stat.max { Chip(text: "макс \(signed(hiVal))°") }
                            }
                            .padding(.top, 2)
                        }
                    }
                }

                Chart {
                    RectangleMark(xStart: .value("От", selStart), xEnd: .value("До", selEnd),
                                  yStart: .value("Низ", lo), yEnd: .value("Верх", hi))
                        .foregroundStyle(p.ink.opacity(0.07))

                    ForEach(rangeEntries) { e in
                        AreaMark(x: .value("День", e.x), yStart: .value("Мин", e.stat.min!), yEnd: .value("Макс", e.stat.max!),
                                 series: .value("Ряд", "диапазон"))
                            .foregroundStyle(p.accent.opacity(0.22))
                    }
                    ForEach(normEntries) { e in
                        LineMark(x: .value("День", e.x), y: .value("Норма", e.stat.norm!), series: .value("Ряд", "норма"))
                            .foregroundStyle(p.muted)
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 4]))
                    }
                    ForEach(meanEntries) { e in
                        LineMark(x: .value("День", e.x), y: .value("Средняя", e.stat.mean!), series: .value("Ряд", "средняя"))
                            .foregroundStyle(p.accent)
                            .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    }
                    RuleMark(x: .value("День", Double(activeIdx)))
                        .foregroundStyle(p.ink.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    if let meanVal = activeEntry?.stat.mean {
                        PointMark(x: .value("День", Double(activeIdx)), y: .value("Средняя", meanVal))
                            .symbolSize(340)
                            .foregroundStyle(p.accent.opacity(0.25))
                        PointMark(x: .value("День", Double(activeIdx)), y: .value("Средняя", meanVal))
                            .symbolSize(100)
                            .foregroundStyle(p.accent)
                        PointMark(x: .value("День", Double(activeIdx)), y: .value("Средняя", meanVal))
                            .symbolSize(30)
                            .foregroundStyle(p.solid)
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        ChartTouchLayer(flags: yearChartFlags) { pt in
                            selectYearDay(at: pt.x, proxy, geo, starts: starts)
                        } onScrub: { pt in
                            if let pt { selectYearDay(at: pt.x, proxy, geo, starts: starts) }
                        }
                    }
                }
                .chartXScale(domain: 1.0...Double(max(2, yearLength)), range: .plotDimension(padding: 10))
                .chartYScale(domain: lo...hi)
                .chartXAxis {
                    let midpoints: [Double] = (0..<12).map { Double(starts[$0]) + Double(monthLength($0 + 1) - 1) / 2.0 }
                    AxisMarks(values: starts.map(Double.init)) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                    }
                    AxisMarks(values: midpoints) { v in
                        AxisValueLabel(anchor: .top, collisionResolution: .disabled, horizontalSpacing: 0) {
                            if let x = v.as(Double.self), let idx = midpoints.firstIndex(where: { abs($0 - x) < 1 }) {
                                Text(monthLetters[idx]).font(.system(size: 10)).foregroundStyle(p.muted)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                        AxisValueLabel {
                            if let x = v.as(Double.self) {
                                Text(deg(x)).font(.system(size: 11)).foregroundStyle(p.muted).frame(width: 36, alignment: .leading)
                            }
                        }
                    }
                }
                .frame(height: 210)
                Text("Нажмите или удерживайте и ведите пальцем по графику — значения по дням. Сплошная — средняя, пунктир — норма, полоса — мин/макс")
                    .font(.system(size: 12)).foregroundStyle(p.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }

    private func selectYearDay(at x: CGFloat, _ proxy: ChartProxy, _ geo: GeometryProxy, starts: [Int]) {
        guard let frame = proxy.plotFrame else { return }
        let origin = geo[frame].origin.x
        guard let val = proxy.value(atX: x - origin, as: Double.self) else { return }
        let dayIdx = min(yearLength, max(1, Int(val.rounded())))
        selectedDayOfYear = dayIdx
        if let mIdx = starts.lastIndex(where: { $0 <= dayIdx }) {
            selectedMonth = mIdx + 1
        }
    }

    private var precipChartCard: some View {
        let bars: [MonthPrecipEntry] = (1...12).compactMap { m in
            guard let pr = summary(for: m).precip else { return nil }
            return MonthPrecipEntry(id: m, value: pr)
        }
        let total = bars.reduce(0) { $0 + $1.value }

        return VStack(alignment: .leading, spacing: 8) {
            Label13(text: "Осадки за год")
            if bars.isEmpty {
                Text(isLoading ? "загрузка…" : "данных пока нет").font(.system(size: 14)).foregroundStyle(p.muted)
            } else {
                Chart {
                    ForEach(bars) { b in
                        RectangleMark(xStart: .value("Месяц", b.x - 0.32), xEnd: .value("Месяц", b.x + 0.32),
                                      yStart: .value("Низ", 0.0), yEnd: .value("мм", b.value))
                            .foregroundStyle(b.id == selectedMonth ? p.ink : p.accent)
                            .cornerRadius(4)
                    }
                }
                .chartXScale(domain: 0.5...12.5, range: .plotDimension(padding: 10))
                .chartYScale(domain: 0...max(15, (bars.map(\.value).max() ?? 0) * 1.15))
                .chartXAxis {
                    AxisMarks(values: (1...12).map(Double.init)) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                        AxisValueLabel(anchor: .top, collisionResolution: .disabled, horizontalSpacing: 0) {
                            if let m = v.as(Double.self) {
                                let idx = Int(m.rounded())
                                if (1...12).contains(idx) {
                                    Text(monthLetters[idx - 1]).font(.system(size: 10)).foregroundStyle(p.muted)
                                }
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                        AxisValueLabel {
                            if let x = v.as(Double.self) {
                                Text(num(x, 0)).font(.system(size: 11)).foregroundStyle(p.muted).frame(width: 36, alignment: .leading)
                            }
                        }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { pt in
                                guard let frame = proxy.plotFrame else { return }
                                let x = pt.x - geo[frame].origin.x
                                guard let mVal = proxy.value(atX: x, as: Double.self) else { return }
                                let m = min(12, max(1, Int(mVal.rounded())))
                                selectedDayOfYear = nil
                                selectedMonth = m
                            }
                    }
                }
                .frame(height: 165)
                Text("Всего за год: \(num(total)) мм. Столбцы — осадки по месяцам, мм")
                    .font(.system(size: 12)).foregroundStyle(p.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }

    // MARK: Сводка за год

    private var summaryCard: some View {
        let entries = yearEntries.filter { $0.stat.mean != nil }
        let means = entries.compactMap { $0.stat.mean }
        let norms = yearEntries.compactMap { $0.stat.norm }
        let coldest = entries.min { ($0.stat.min ?? $0.stat.mean ?? 0) < ($1.stat.min ?? $1.stat.mean ?? 0) }
        let hottest = entries.max { ($0.stat.max ?? $0.stat.mean ?? 0) < ($1.stat.max ?? $1.stat.mean ?? 0) }
        let pNorm = monitor.yearPrecipNorm(city: city)

        return VStack(alignment: .leading, spacing: 10) {
            Label13(text: "За год")
            if means.isEmpty {
                Text("данных пока нет").font(.system(size: 15, weight: .heavy))
            } else {
                let avgMean = means.reduce(0, +) / Double(means.count)
                let avgNorm: Double? = norms.isEmpty ? nil : norms.reduce(0, +) / Double(norms.count)
                let lowVal = coldest.flatMap { $0.stat.min ?? $0.stat.mean } ?? avgMean
                let highVal = hottest.flatMap { $0.stat.max ?? $0.stat.mean } ?? avgMean
                let rain = entries.compactMap { $0.stat.precip }.reduce(0, +)
                let tempColor = p.trendColor(actual: avgMean, norm: avgNorm, threshold: 0.05)
                let rainColor = p.trendColor(actual: rain, norm: pNorm, threshold: 0.5)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Температура").font(.system(size: 13, weight: .bold)).foregroundStyle(p.muted)
                    HStack(alignment: .top, spacing: 8) {
                        yearSummaryMetric("факт", signed(avgMean) + "°", color: tempColor)
                        yearSummaryMetric("норма", avgNorm.map { signed($0) + "°" } ?? "—")
                        yearDateMetric("мин", signed(lowVal) + "°",
                                       note: coldest.map { "\($0.day) \(shortGen[$0.month - 1])" },
                                       target: coldest.map { ArchiveDayTarget(year: year, month: $0.month, day: $0.day) })
                        yearDateMetric("макс", signed(highVal) + "°",
                                       note: hottest.map { "\($0.day) \(shortGen[$0.month - 1])" },
                                       target: hottest.map { ArchiveDayTarget(year: year, month: $0.month, day: $0.day) })
                    }
                }
                .padding(14)
                .inner(radius: 22)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Осадки").font(.system(size: 13, weight: .bold)).foregroundStyle(p.muted)
                    HStack(alignment: .top, spacing: 8) {
                        yearSummaryMetric("факт", "\(num(rain)) мм", color: rainColor)
                        yearSummaryMetric("норма", pNorm.map { "\(num($0, 0)) мм" } ?? "—")
                    }
                }
                .padding(14)
                .inner(radius: 22)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }

    private func yearSummaryMetric(_ label: String, _ value: String, color: Color? = nil) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.system(size: 12)).foregroundStyle(p.muted)
            Text(value)
                .font(.system(size: 17, weight: .heavy))
                .foregroundStyle(color ?? p.ink)
                .minimumScaleFactor(0.75)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func yearDateMetric(_ label: String, _ value: String, note: String?, target: ArchiveDayTarget?) -> some View {
        let body = VStack(spacing: 2) {
            Text(label).font(.system(size: 12)).foregroundStyle(p.muted)
            Text(value)
                .font(.system(size: 17, weight: .heavy))
                .minimumScaleFactor(0.75)
                .lineLimit(1)
            if let note {
                Text(note)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.accent)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        if let target {
            Button { daySheet = target } label: { body }
                .buttonStyle(PressStyle())
        } else {
            body
        }
    }
}
