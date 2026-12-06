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

    let forecast: Forecast
    let air: [Int: Double]
    let city: City

    @State var metric: Metric
    @State var day: Int
    @State private var selected: Double?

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
        let main = s.main.first { Int($0.x) == hour }
        let second = s.second.first { Int($0.x) == hour }

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("\(metric.title), \(dayTitle(day))")
                        .font(.system(size: 20, weight: .heavy))
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(p.chip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .accessibilityLabel("Закрыть")
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<min(10, forecast.daily.time.count), id: \.self) { i in
                            dayCard(i)
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 2)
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
                            .buttonStyle(.plain)
                        }
                    }
                }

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

                Text(s.legend)
                    .font(.system(size: 13))
                    .foregroundStyle(p.muted)

                facts(s)
            }
            .padding(16)
        }
        .foregroundStyle(p.ink)
        .background(p.solid.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: selected.map { Int($0.rounded()) })
        .animation(.smooth(duration: 0.35), value: metric)
        .animation(.smooth(duration: 0.35), value: day)
        .presentationDetents([.large])
        .presentationCornerRadius(34)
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
                        .foregroundStyle(LinearGradient(colors: [p.accent.opacity(0.35), p.accent.opacity(0.02)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.catmullRom)
                    LineMark(x: .value("Час", pt.x), y: .value("Значение", pt.y), series: .value("Ряд", "основной"))
                        .foregroundStyle(p.accent)
                        .lineStyle(StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .interpolationMethod(.catmullRom)
                }
            }
            ForEach(s.second) { pt in
                LineMark(x: .value("Час", pt.x), y: .value("Значение", pt.y), series: .value("Ряд", "второй"))
                    .foregroundStyle(p.muted)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, dash: [5, 5]))
                    .interpolationMethod(.catmullRom)
            }
            RuleMark(x: .value("Час", Double(hour)))
                .foregroundStyle(p.ink.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 1.5))
            if let point = s.main.first(where: { Int($0.x) == hour }) {
                PointMark(x: .value("Час", point.x), y: .value("Значение", point.y))
                    .symbolSize(130)
                    .foregroundStyle(p.ink)
            }
        }
        .chartXSelection(value: $selected)
        .chartXScale(domain: 0.0...23.0)
        .chartYScale(domain: s.lo...s.hi)
        .chartXAxis {
            AxisMarks(values: [0.0, 6.0, 12.0, 18.0, 23.0]) { value in
                AxisGridLine().foregroundStyle(p.muted.opacity(0.25))
                AxisValueLabel {
                    if let h = value.as(Double.self) {
                        Text(String(format: "%02d", Int(h))).foregroundStyle(p.muted)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing) { value in
                AxisGridLine().foregroundStyle(p.muted.opacity(0.25))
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
            day = i
            selected = nil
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
        .buttonStyle(.plain)
    }
}
