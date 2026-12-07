import SwiftUI
import Charts

struct SheetRequest: Identifiable {
    let id = UUID()
    let metric: Metric
    let day: Int
}

private struct ScrollTopKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct ChartSheet: View {
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss

    let forecast: Forecast
    let air: [Int: Double]
    let city: City

    @State var metric: Metric
    @State var day: Int
    @State private var selected: Double?
    /// С какой стороны въезжает новый день (зависит от направления свайпа).
    @State private var slide: Edge = .trailing
    /// Идёт «прощупывание» графика: в этот момент свайп дней отключён.
    @State private var scrubbing = false
    /// Контент прокручен до самого верха (иначе свайп вниз — это обычная прокрутка).
    @State private var atTop = true
    /// Смещение окна за пальцем при свайпе вниз.
    @State private var dragY: CGFloat = 0
    /// 0 — не определено, 1 — тянем окно вниз, 2 — другой жест (прокрутка, листание дней).
    @State private var dragMode = 0

    init(forecast: Forecast, air: [Int: Double], city: City, metric: Metric, day: Int) {
        self.forecast = forecast
        self.air = air
        self.city = city
        _metric = State(initialValue: metric)
        _day = State(initialValue: day)
    }

    private var series: Series {
        forecast.series(metric, day: day, air: air, latitude: city.latitude)
    }

    private var defaultHour: Int {
        day == 0 ? min(23, forecast.nowIndex % 24) : 12
    }

    var body: some View {
        let s = series
        let hour = selected.map { min(23, max(0, Int($0.rounded()))) } ?? defaultHour

        ScrollView {
            GeometryReader { g in
                Color.clear.preference(key: ScrollTopKey.self, value: g.frame(in: .named("sheetScroll")).minY)
            }
            .frame(height: 0)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("\(metric.title), \(dayTitle(day))")
                        .font(.system(size: 20, weight: .heavy))
                        .contentTransition(.numericText())
                    Spacer()
                    Button { dismiss() } label: {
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
        }
        .coordinateSpace(name: "sheetScroll")
        .onPreferenceChange(ScrollTopKey.self) { atTop = $0 > -4 }
        .simultaneousGesture(swipe)
        .scrollDisabled(dragMode == 1)
        .offset(y: dragY)
        .foregroundStyle(p.ink)
        .background(p.solid.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: selected.map { Int($0.rounded()) })
        .sensoryFeedback(.selection, trigger: day)
        .animation(.smooth(duration: 0.35), value: metric)
        .presentationDetents([.large])
        .presentationBackground(p.solid)
        .presentationCornerRadius(34)
    }

    private func content(_ s: Series, hour: Int) -> some View {
        let main = s.main.first { Int($0.x) == hour }
        let second = s.second.first { Int($0.x) == hour }
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%02d:00", hour))
                    .font(.system(size: 14))
                    .foregroundStyle(p.muted)
                Text(main.map { s.format($0.y) } ?? "нет данных")
                    .font(.system(size: 52, weight: .heavy))
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.2), value: hour)
                if let second {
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

            chart(s, hour: hour)
                .frame(height: 280)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 4) {
                Text(s.legend)
                Text("Свайп по экрану — другой день, вправо от левого края — закрыть. Нажмите на график или удерживайте и ведите пальцем — значения по часам.")
            }
            .font(.system(size: 13))
            .foregroundStyle(p.muted)

            facts(s)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Жесты

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                let dx = v.translation.width, dy = v.translation.height
                // Режим выбираем один раз в начале жеста: «тянем окно вниз» или «обычная прокрутка/горизонталь».
                if dragMode == 0, abs(dx) + abs(dy) > 10 {
                    dragMode = (atTop && !scrubbing && dy > 0 && dy > abs(dx) * 1.2) ? 1 : 2
                }
                guard dragMode == 1 else { return }
                // Окно едет за пальцем; палец вверх лишь возвращает его назад, не меньше нуля.
                dragY = max(0, dy - 10) * 0.95
            }
            .onEnded { v in
                let dx = v.translation.width, dy = v.translation.height
                let wasDragging = dragMode == 1
                dragMode = 0
                if wasDragging {
                    if dy > 140 || v.predictedEndTranslation.height > 380 {
                        withAnimation(.easeOut(duration: 0.22)) { dragY = 900 }
                        Task {
                            try? await Task.sleep(for: .milliseconds(180))
                            dismiss()
                        }
                    } else {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { dragY = 0 }
                    }
                    return
                }
                guard !scrubbing else { return }
                guard abs(dx) > 60, abs(dx) > abs(dy) * 1.6 else { return }
                // Свайп вправо от левого края (или на первом дне) сворачивает окно.
                if dx > 0, v.startLocation.x < 44 || day == 0 { dismiss(); return }
                step(dx < 0 ? 1 : -1)
            }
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
            ForEach(s.main) { pt in
                if s.bars {
                    BarMark(x: .value("Час", pt.x), y: .value("Значение", pt.y), width: 8)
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
            RuleMark(x: .value("Час", Double(hour)))
                .foregroundStyle(p.ink.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            if let point = s.main.first(where: { Int($0.x) == hour }) {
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
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    // Быстрый свайп проходит мимо и листает дни, а удержание включает «прощупывание».
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.18)
                            .sequenced(before: DragGesture(minimumDistance: 0))
                            .onChanged { value in
                                if case .second(_, let drag?) = value {
                                    scrubbing = true
                                    if let h = hourAt(drag.location.x, proxy, geo) { selected = h }
                                }
                            }
                            .onEnded { _ in
                                Task {
                                    try? await Task.sleep(for: .milliseconds(150))
                                    scrubbing = false
                                }
                            }
                    )
                    .simultaneousGesture(
                        SpatialTapGesture().onEnded { tap in
                            if let h = hourAt(tap.location.x, proxy, geo) { selected = h }
                        }
                    )
            }
        }
        .chartXScale(domain: 0.0...23.0, range: .plotDimension(padding: 8))
        .chartYScale(domain: s.lo...s.hi)
        .chartXAxis {
            AxisMarks(values: [0.0, 6.0, 12.0, 18.0, 23.0]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                AxisValueLabel {
                    if let h = value.as(Double.self) {
                        Text(String(format: "%02d", Int(h))).foregroundStyle(p.muted)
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
                factBox("минимум", s.format(lo.y), String(format: "в %02d:00", Int(lo.x)))
                factBox("максимум", s.format(hi.y), String(format: "в %02d:00", Int(hi.x)))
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
