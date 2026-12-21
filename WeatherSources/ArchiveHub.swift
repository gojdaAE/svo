import SwiftUI
import Charts

enum ArchiveSection: Int, CaseIterable, Identifiable {
    case month = 0, year = 1, climate = 2
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .month: return "Месяц"
        case .year: return "Год"
        case .climate: return "Климат"
        }
    }
}

/// Единая страница «Архив», объединяющая режимы «Месяц», «Год» и «Климат».
struct ArchiveHub: View {
    @EnvironmentObject var monitor: MonitorStore
    @Environment(\.palette) private var p
    let city: City

    @State private var section: ArchiveSection = .month
    @Namespace private var secPill

    var body: some View {
        VStack(spacing: 14) {
            sectionPicker

            switch section {
            case .month:
                MonthView(city: city)
            case .year:
                YearView(city: city) { y, m, d in
                    monitor.requestedMonth[city.id] = MonthTarget(year: y, month: m, day: d)
                    withAnimation(.smooth(duration: 0.35)) { section = .month }
                }
            case .climate:
                ClimateView(city: city) { y in
                    monitor.requestedYear[city.id] = y
                    withAnimation(.smooth(duration: 0.35)) { section = .year }
                } openMonth: { y, m, d in
                    monitor.requestedMonth[city.id] = MonthTarget(year: y, month: m, day: d)
                    withAnimation(.smooth(duration: 0.35)) { section = .month }
                }
            }
        }
    }

    private var sectionPicker: some View {
        HStack(spacing: 6) {
            ForEach(ArchiveSection.allCases) { sec in
                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                        section = sec
                    }
                } label: {
                    Text(sec.title)
                        .font(.system(size: 14, weight: .heavy))
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background {
                            if section == sec {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(p.chip)
                                    .matchedGeometryEffect(id: "archiveSecPill", in: secPill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .glass(radius: 22)
        .sensoryFeedback(.selection, trigger: section)
    }
}

// MARK: - Вкладка «Климат»

private struct AnomalyEntry: Identifiable {
    let year: Int
    let mean: Double?
    let anomaly: Double
    let precip: Double?
    let complete: Bool
    var id: Int { year }
}

private struct MovingAvgPoint: Identifiable {
    let year: Int
    let value: Double
    var id: Int { year }
}

private struct CompareMonthPoint: Identifiable {
    let month: Int
    let value: Double
    var id: Int { month }
}

struct ClimateView: View {
    @EnvironmentObject var monitor: MonitorStore
    @Environment(\.palette) private var p
    let city: City
    var openYear: ((Int) -> Void)? = nil
    var openMonth: ((Int, Int, Int?) -> Void)? = nil

    @State private var selectedYear: Int
    @State private var histMonth: Int
    @State private var histDay: Int
    @State private var showAllHistory = false
    @State private var compYearA: Int
    @State private var compYearB: Int
    @State private var daySheet: ArchiveDayTarget?
    @State private var anomalyFlags = TouchFlags()

    private let monthNames = ["Январь", "Февраль", "Март", "Апрель", "Май", "Июнь", "Июль",
                              "Август", "Сентябрь", "Октябрь", "Ноябрь", "Декабрь"]
    private let shortMonths = ["Янв", "Фев", "Мар", "Апр", "Май", "Июн", "Июл", "Авг", "Сен", "Окт", "Ноя", "Дек"]
    private let shortGen = ["янв", "фев", "мар", "апр", "мая", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"]
    private let monthLetters = ["Я", "Ф", "М", "А", "М", "И", "И", "А", "С", "О", "Н", "Д"]

    init(city: City, openYear: ((Int) -> Void)? = nil, openMonth: ((Int, Int, Int?) -> Void)? = nil) {
        self.city = city
        self.openYear = openYear
        self.openMonth = openMonth
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let y = c.year ?? 2026
        _selectedYear = State(initialValue: y)
        _histMonth = State(initialValue: c.month ?? 1)
        _histDay = State(initialValue: c.day ?? 1)
        _compYearA = State(initialValue: y)
        _compYearB = State(initialValue: max(1950, y - 10))
    }

    private var now: (year: Int, month: Int, day: Int) {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return (c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    private var coldColor: Color { p.isDark ? Color(hex: 0x6EC1FF) : Color(hex: 0x1B63C7) }
    private var warmColor: Color { p.isDark ? Color(hex: 0xFF9E5E) : Color(hex: 0xC84B16) }

    private func daysInMonth(_ m: Int) -> Int {
        switch m {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2: return 29
        default: return 30
        }
    }

    var body: some View {
        let climate = monitor.climates[city.id]
        VStack(spacing: 14) {
            if let climate {
                anomaliesCard(climate).appear(0)
                dayInHistoryCard(climate).appear(0.06)
                compareYearsCard(climate).appear(0.10)
                allTimeCard(climate).appear(0.14)
                Text("Климатические нормы 1991–2020 и исторический ряд. Источники: Open-Meteo ERA5 / NASA POWER MERRA-2.")
                    .font(.system(size: 12))
                    .foregroundStyle(p.muted)
                    .multilineTextAlignment(.center)
            } else if monitor.isClimateLoading(city) {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Загрузка климата для \(city.name)…")
                        .font(.system(size: 15, weight: .bold))
                    Text("Подсчёт аномалий, рекордов и истории по дням")
                        .font(.system(size: 13))
                        .foregroundStyle(p.muted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
                .padding(.horizontal, 18)
                .glass()
            } else {
                VStack(spacing: 12) {
                    Text("Климатические данные для \(city.name) не загружены")
                        .font(.system(size: 15, weight: .bold))
                        .multilineTextAlignment(.center)
                    Button {
                        Task { _ = await monitor.loadClimate(city, force: true) }
                    } label: {
                        Chip(text: "Загрузить архив")
                    }
                    .buttonStyle(PressStyle())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 42)
                .padding(.horizontal, 18)
                .glass()
            }
        }
        .sensoryFeedback(.selection, trigger: selectedYear)
        .task(id: city.id) {
            _ = await monitor.loadClimate(city)
            await monitor.loadYear(city: city, year: compYearA)
            await monitor.loadYear(city: city, year: compYearB)
        }
        .task(id: "\(city.id)-\(compYearA)-\(compYearB)") {
            await monitor.loadYear(city: city, year: compYearA)
            await monitor.loadYear(city: city, year: compYearB)
        }
        .sheet(item: $daySheet) { target in
            ArchiveDaySheet(city: city, target: target)
                .environmentObject(monitor)
                .environment(\.palette, p)
        }
    }

    // MARK: 1. Климатические аномалии

    private func anomaliesCard(_ climate: CityClimate) -> some View {
        let normVals = Array(climate.norms.temp.values)
        let normMean: Double? = normVals.isEmpty ? nil : normVals.reduce(0, +) / Double(normVals.count)
        let rawAnnual = climate.annual ?? []
        let entries: [AnomalyEntry] = rawAnnual.compactMap { item in
            guard let m = item.mean, let nm = normMean else { return nil }
            return AnomalyEntry(year: item.year, mean: m, anomaly: m - nm, precip: item.precip, complete: item.complete)
        }
        let complete = entries.filter(\.complete)
        let slopePerDecade: Double? = {
            guard complete.count >= 10 else { return nil }
            let n = Double(complete.count)
            let mx = complete.reduce(0.0) { $0 + Double($1.year) } / n
            let my = complete.reduce(0.0) { $0 + $1.anomaly } / n
            var numS = 0.0, denS = 0.0
            for e in complete {
                let dx = Double(e.year) - mx
                numS += dx * (e.anomaly - my)
                denS += dx * dx
            }
            return denS > 0 ? (numS / denS) * 10.0 : nil
        }()

        let movingAvg: [MovingAvgPoint] = entries.indices.compactMap { idx in
            let lo = max(0, idx - 4)
            let hi = min(entries.count - 1, idx + 4)
            let slice = entries[lo...hi]
            guard slice.count >= 4 else { return nil }
            let avg = slice.reduce(0.0) { $0 + $1.anomaly } / Double(slice.count)
            return MovingAvgPoint(year: entries[idx].year, value: avg)
        }

        let active = entries.first(where: { $0.year == selectedYear }) ?? entries.last
        let maxAbs = max(2.0, (entries.map { abs($0.anomaly) }.max() ?? 2.0) * 1.15)
        let startY = entries.first?.year ?? climate.allTime.startYear
        let endY = entries.last?.year ?? climate.allTime.endYear
        let decadeTicks: [Double] = stride(from: ((startY + 9) / 10) * 10, through: endY, by: 10).map(Double.init)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Label13(text: "Климатические аномалии · \(String(climate.allTime.startYear))–\(String(climate.allTime.endYear))")
                    Text("Отклонение от нормы 1991–2020")
                        .font(.system(size: 16, weight: .heavy))
                }
                Spacer(minLength: 6)
                if let slope = slopePerDecade {
                    Chip(text: "\(signed(slope, digits: 2))°/10л")
                }
            }

            if let active {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(String(active.year))
                                .font(.system(size: 32, weight: .heavy))
                                .contentTransition(.numericText())
                            Text("\(signed(active.anomaly, digits: 2))°")
                                .font(.system(size: 22, weight: .heavy))
                                .foregroundStyle(active.anomaly < 0 ? coldColor : warmColor)
                                .contentTransition(.numericText())
                        }
                        Text("средняя \(active.mean.map { signed($0) + "°" } ?? "—") · осадки \(active.precip.map { num($0, 0) + " мм" } ?? "—")")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.muted)
                    }
                    Spacer()
                    if let openYear {
                        Button { openYear(active.year) } label: {
                            HStack(spacing: 4) {
                                Text("Год")
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                            }
                            .font(.system(size: 12, weight: .bold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(p.chip, in: Capsule())
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }

            if entries.isEmpty {
                Text("Нет годовых данных для графика")
                    .font(.system(size: 14))
                    .foregroundStyle(p.muted)
            } else {
                Chart {
                    RuleMark(y: .value("Норма", 0.0))
                        .foregroundStyle(p.ink.opacity(0.42))
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                    ForEach(entries) { e in
                        let isSel = e.year == (active?.year ?? selectedYear)
                        let baseColor = e.anomaly < 0 ? coldColor : warmColor
                        RectangleMark(
                            xStart: .value("От", Double(e.year) - 0.38),
                            xEnd: .value("До", Double(e.year) + 0.38),
                            yStart: .value("Низ", min(0.0, e.anomaly)),
                            yEnd: .value("Верх", max(0.0, e.anomaly))
                        )
                        .foregroundStyle(baseColor.opacity(isSel ? 1.0 : (e.complete ? 0.72 : 0.42)))
                        .cornerRadius(2)
                    }
                    ForEach(movingAvg) { pt in
                        LineMark(x: .value("Год", Double(pt.year)), y: .value("Тренд", pt.value))
                            .foregroundStyle(p.ink)
                            .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                            .interpolationMethod(.catmullRom)
                    }
                    if let active {
                        RuleMark(x: .value("Выбран", Double(active.year)))
                            .foregroundStyle(p.ink.opacity(0.35))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        ChartTouchLayer(flags: anomalyFlags) { pt in
                            pickAnomalyYear(pt.x, proxy, geo, entries: entries)
                        } onScrub: { pt in
                            if let pt { pickAnomalyYear(pt.x, proxy, geo, entries: entries) }
                        }
                    }
                }
                .chartXScale(domain: Double(startY - 1)...Double(endY + 1))
                .chartYScale(domain: -maxAbs...maxAbs)
                .chartXAxis {
                    AxisMarks(values: decadeTicks) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.28))
                        AxisValueLabel(anchor: .top, collisionResolution: .disabled, horizontalSpacing: 0) {
                            if let y = v.as(Double.self) {
                                Text(String(Int(y.rounded()))).font(.system(size: 10)).foregroundStyle(p.muted)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.28))
                        AxisValueLabel {
                            if let val = v.as(Double.self) {
                                Text(signed(val, digits: 1) + "°").font(.system(size: 10)).foregroundStyle(p.muted)
                            }
                        }
                    }
                }
                .frame(height: 215)

                Text("Столбцы — отклонение года от нормы, линия — скользящее среднее за 10 лет. Нажмите или ведите пальцем по графику.")
                    .font(.system(size: 12))
                    .foregroundStyle(p.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }

    private func pickAnomalyYear(_ x: CGFloat, _ proxy: ChartProxy, _ geo: GeometryProxy, entries: [AnomalyEntry]) {
        guard let frame = proxy.plotFrame else { return }
        let origin = geo[frame].origin.x
        guard let val = proxy.value(atX: x - origin, as: Double.self) else { return }
        let y = Int(val.rounded())
        if let nearest = entries.min(by: { abs($0.year - y) < abs($1.year - y) }) {
            selectedYear = nearest.year
        }
    }

    // MARK: 2. Этот день в истории

    private func dayInHistoryCard(_ climate: CityClimate) -> some View {
        let maxD = daysInMonth(histMonth)
        let safeDay = min(histDay, maxD)
        let mdKey = String(format: "%02d-%02d", histMonth, safeDay)
        let list = monitor.historyByMonthDay[city.id]?[mdKey] ?? []
        let dayNorm = climate.norms.temp[mdKey]
        let valid = list.filter { $0.mean != nil || $0.min != nil || $0.max != nil }
        let coldRec = valid.min { ($0.min ?? $0.mean ?? 999) < ($1.min ?? $1.mean ?? 999) }
        let hotRec = valid.max { ($0.max ?? $0.mean ?? -999) < ($1.max ?? $1.mean ?? -999) }
        let visibleList = showAllHistory ? list : Array(list.prefix(12))
        let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label13(text: "Этот день в истории")
                Spacer()
                if let dayNorm {
                    Chip(text: "норма \(signed(dayNorm))°")
                }
            }

            HStack(spacing: 8) {
                Menu {
                    ForEach(1...maxD, id: \.self) { d in
                        Button("\(d)") { histDay = d }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("\(safeDay)").font(.system(size: 15, weight: .heavy))
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(p.muted)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .inner(radius: 14)
                }

                Menu {
                    ForEach(1...12, id: \.self) { m in
                        Button(monthNames[m - 1]) {
                            histMonth = m
                            histDay = min(histDay, daysInMonth(m))
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(monthNames[histMonth - 1]).font(.system(size: 15, weight: .heavy))
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(p.muted)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .inner(radius: 14)
                }

                Spacer()

                if histMonth != now.month || safeDay != now.day {
                    Button {
                        histMonth = now.month
                        histDay = now.day
                    } label: {
                        Chip(text: "Сегодня")
                    }
                    .buttonStyle(PressStyle())
                }
            }

            if list.isEmpty {
                HStack {
                    Text("История по дням не загружена")
                        .font(.system(size: 13))
                        .foregroundStyle(p.muted)
                    Spacer()
                    Button {
                        Task { _ = await monitor.loadClimate(city, force: true) }
                    } label: {
                        Chip(text: "Обновить")
                    }
                    .buttonStyle(PressStyle())
                }
            } else {
                LazyVGrid(columns: cols, spacing: 8) {
                    MetricBubble(
                        label: "рекорд холода",
                        value: coldRec.flatMap { $0.min ?? $0.mean }.map { signed($0) + "°" } ?? "—",
                        note: coldRec.map { "\(String($0.year)) год" },
                        valueColor: coldColor,
                        action: coldRec.map { rec in { daySheet = ArchiveDayTarget(year: rec.year, month: histMonth, day: safeDay) } }
                    )
                    MetricBubble(
                        label: "рекорд тепла",
                        value: hotRec.flatMap { $0.max ?? $0.mean }.map { signed($0) + "°" } ?? "—",
                        note: hotRec.map { "\(String($0.year)) год" },
                        valueColor: warmColor,
                        action: hotRec.map { rec in { daySheet = ArchiveDayTarget(year: rec.year, month: histMonth, day: safeDay) } }
                    )
                }

                VStack(spacing: 6) {
                    ForEach(visibleList) { item in
                        let dev: Double? = (item.mean != nil && dayNorm != nil) ? (item.mean! - dayNorm!) : nil
                        let col = p.trendColor(actual: item.mean, norm: dayNorm, threshold: 0.05)
                        Button {
                            daySheet = ArchiveDayTarget(year: item.year, month: histMonth, day: safeDay)
                        } label: {
                            HStack(spacing: 10) {
                                Text(String(item.year))
                                    .font(.system(size: 14, weight: .heavy))
                                    .frame(width: 46, alignment: .leading)
                                Text((item.mean.map { signed($0) + "°" } ?? "—") + (dev.map { " (\(signed($0))°)" } ?? ""))
                                    .font(.system(size: 14, weight: .heavy))
                                    .foregroundStyle(col)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Spacer()
                                Text("\(deg(item.min)) / \(deg(item.max))")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(p.muted)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .inner(radius: 14)
                        }
                        .buttonStyle(PressStyle())
                    }
                }

                if list.count > 12 {
                    Button {
                        withAnimation(.smooth) { showAllHistory.toggle() }
                    } label: {
                        Text(showAllHistory ? "Свернуть" : "Показать все \(list.count) лет")
                            .font(.system(size: 13, weight: .heavy))
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(p.chip, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }

    // MARK: 3. Сравнение двух лет

    private func compareYearsCard(_ climate: CityClimate) -> some View {
        let minY = climate.allTime.startYear
        let maxY = now.year
        let allYears = Array((minY...maxY).reversed())
        let monthsA = monitor.years[monitor.yearKey(city, compYearA)]
        let monthsB = monitor.years[monitor.yearKey(city, compYearB)]

        let ptsA: [CompareMonthPoint] = (1...12).compactMap { m in
            guard let days = monthsA?[m - 1] else { return nil }
            let vals = days.compactMap(\.mean)
            guard !vals.isEmpty else { return nil }
            return CompareMonthPoint(month: m, value: vals.reduce(0, +) / Double(vals.count))
        }
        let ptsB: [CompareMonthPoint] = (1...12).compactMap { m in
            guard let days = monthsB?[m - 1] else { return nil }
            let vals = days.compactMap(\.mean)
            guard !vals.isEmpty else { return nil }
            return CompareMonthPoint(month: m, value: vals.reduce(0, +) / Double(vals.count))
        }
        let allVals = (ptsA + ptsB).map(\.value)
        let lo = (allVals.min() ?? -10) - 2
        let hi = max((allVals.max() ?? 10) + 2, lo + 2)
        let avgA: Double? = ptsA.isEmpty ? nil : ptsA.map(\.value).reduce(0, +) / Double(ptsA.count)
        let avgB: Double? = ptsB.isEmpty ? nil : ptsB.map(\.value).reduce(0, +) / Double(ptsB.count)
        let precA: Double? = monthsA?.flatMap { $0 }.compactMap(\.precip).reduce(0, +)
        let precB: Double? = monthsB?.flatMap { $0 }.compactMap(\.precip).reduce(0, +)
        let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

        return VStack(alignment: .leading, spacing: 12) {
            Label13(text: "Сравнение двух лет")

            HStack(spacing: 8) {
                Menu {
                    ForEach(allYears, id: \.self) { y in
                        Button(String(y)) { compYearA = y }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(p.accent).frame(width: 8, height: 8)
                        Text(String(compYearA)).font(.system(size: 15, weight: .heavy))
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(p.muted)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .inner(radius: 14)
                }

                Text("vs").font(.system(size: 13, weight: .bold)).foregroundStyle(p.muted)

                Menu {
                    ForEach(allYears, id: \.self) { y in
                        Button(String(y)) { compYearB = y }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle().stroke(p.muted, lineWidth: 2).frame(width: 8, height: 8)
                        Text(String(compYearB)).font(.system(size: 15, weight: .heavy))
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(p.muted)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .inner(radius: 14)
                }
                Spacer()
            }

            if ptsA.isEmpty && ptsB.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Загрузка лет для сравнения…")
                        .font(.system(size: 13))
                        .foregroundStyle(p.muted)
                }
                .padding(.vertical, 16)
            } else {
                Chart {
                    ForEach(ptsB) { pt in
                        LineMark(x: .value("Месяц", Double(pt.month)), y: .value("Температура", pt.value), series: .value("Год", "B"))
                            .foregroundStyle(p.muted)
                            .lineStyle(StrokeStyle(lineWidth: 2.4, dash: [5, 4]))
                            .interpolationMethod(.catmullRom)
                        PointMark(x: .value("Месяц", Double(pt.month)), y: .value("Температура", pt.value))
                            .symbolSize(24)
                            .foregroundStyle(p.muted)
                    }
                    ForEach(ptsA) { pt in
                        LineMark(x: .value("Месяц", Double(pt.month)), y: .value("Температура", pt.value), series: .value("Год", "A"))
                            .foregroundStyle(p.accent)
                            .lineStyle(StrokeStyle(lineWidth: 3.0, lineCap: .round))
                            .interpolationMethod(.catmullRom)
                        PointMark(x: .value("Месяц", Double(pt.month)), y: .value("Температура", pt.value))
                            .symbolSize(30)
                            .foregroundStyle(p.accent)
                    }
                }
                .chartXScale(domain: 1.0...12.0, range: .plotDimension(padding: 10))
                .chartYScale(domain: lo...hi)
                .chartXAxis {
                    AxisMarks(values: (1...12).map(Double.init)) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.28))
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
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.28))
                        AxisValueLabel {
                            if let val = v.as(Double.self) {
                                Text(deg(val)).font(.system(size: 10)).foregroundStyle(p.muted)
                            }
                        }
                    }
                }
                .frame(height: 195)

                LazyVGrid(columns: cols, spacing: 8) {
                    MetricBubble(
                        label: "\(String(compYearA)) (сплошная)",
                        value: avgA.map { signed($0) + "°" } ?? "—",
                        note: precA.map { "\(num($0, 0)) мм" },
                        action: openYear.map { fn in { fn(compYearA) } }
                    )
                    MetricBubble(
                        label: "\(String(compYearB)) (пунктир)",
                        value: avgB.map { signed($0) + "°" } ?? "—",
                        note: precB.map { "\(num($0, 0)) мм" },
                        action: openYear.map { fn in { fn(compYearB) } }
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }

    // MARK: 4. Рекорды за все годы

    private func allTimeCard(_ climate: CityClimate) -> some View {
        let rec = monitor.allTimeRecords(city: city) ?? climate.allTime
        let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label13(text: "Рекорды за все годы")
                Spacer()
                Text("\(String(rec.startYear))–\(String(rec.endYear))")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.muted)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Температура").font(.system(size: 13, weight: .bold)).foregroundStyle(p.muted)
                LazyVGrid(columns: cols, spacing: 8) {
                    MetricBubble(
                        label: "абс. минимум",
                        value: rec.minTempDay.map { signed($0.value) + "°" } ?? "—",
                        note: rec.minTempDay.map { "\($0.day) \(shortGen[$0.month - 1]) \(String($0.year))" },
                        valueColor: coldColor,
                        action: rec.minTempDay.map { d in { daySheet = d.target } }
                    )
                    MetricBubble(
                        label: "абс. максимум",
                        value: rec.maxTempDay.map { signed($0.value) + "°" } ?? "—",
                        note: rec.maxTempDay.map { "\($0.day) \(shortGen[$0.month - 1]) \(String($0.year))" },
                        valueColor: warmColor,
                        action: rec.maxTempDay.map { d in { daySheet = d.target } }
                    )
                    MetricBubble(
                        label: "холодный год",
                        value: rec.coldestYear.map { signed($0.value) + "°" } ?? "—",
                        note: rec.coldestYear.map { "\(String($0.year)) год" },
                        action: rec.coldestYear.flatMap { cy in openYear.map { fn in { fn(cy.year) } } }
                    )
                    MetricBubble(
                        label: "тёплый год",
                        value: rec.warmestYear.map { signed($0.value) + "°" } ?? "—",
                        note: rec.warmestYear.map { "\(String($0.year)) год" },
                        action: rec.warmestYear.flatMap { wy in openYear.map { fn in { fn(wy.year) } } }
                    )
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Осадки").font(.system(size: 13, weight: .bold)).foregroundStyle(p.muted)
                LazyVGrid(columns: cols, spacing: 8) {
                    MetricBubble(
                        label: "влажный год",
                        value: rec.wettestYear.map { "\(num($0.value, 0)) мм" } ?? "—",
                        note: rec.wettestYear.map { "\(String($0.year)) год" },
                        action: rec.wettestYear.flatMap { wy in openYear.map { fn in { fn(wy.year) } } }
                    )
                    MetricBubble(
                        label: "сухой год",
                        value: rec.driestYear.map { "\(num($0.value, 0)) мм" } ?? "—",
                        note: rec.driestYear.map { "\(String($0.year)) год" },
                        action: rec.driestYear.flatMap { dy in openYear.map { fn in { fn(dy.year) } } }
                    )
                    MetricBubble(
                        label: "влажный месяц",
                        value: rec.wettestMonth.map { "\(num($0.value, 0)) мм" } ?? "—",
                        note: rec.wettestMonth.map { "\(shortMonths[$0.month - 1].lowercased()) \(String($0.year))" },
                        action: rec.wettestMonth.flatMap { wm in openMonth.map { fn in { fn(wm.year, wm.month, nil) } } }
                    )
                    MetricBubble(
                        label: "сухой месяц",
                        value: rec.driestMonth.map { "\(num($0.value)) мм" } ?? "—",
                        note: rec.driestMonth.map { "\(shortMonths[$0.month - 1].lowercased()) \(String($0.year))" },
                        action: rec.driestMonth.flatMap { dm in openMonth.map { fn in { fn(dm.year, dm.month, nil) } } }
                    )
                }
                MetricBubble(
                    label: "максимум за сутки",
                    value: rec.maxPrecipDay.map { "\(num($0.value)) мм" } ?? "—",
                    note: rec.maxPrecipDay.flatMap { $0.value > 0.04 ? "\($0.day) \(shortGen[$0.month - 1]) \(String($0.year))" : nil },
                    action: rec.maxPrecipDay.flatMap { pd in
                        guard pd.value > 0.04, let openMonth else { return nil }
                        return { openMonth(pd.year, pd.month, pd.day) }
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }
}
