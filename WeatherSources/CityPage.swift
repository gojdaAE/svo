import SwiftUI
import Charts

/// Страница города: `tab` 0 — прогноз, 1 — монитор месяца.
/// Шапку и переключатель рисует ContentView, поэтому страница — только прокручиваемое содержимое.
struct CityPage: View {
    @EnvironmentObject var store: WeatherStore
    @Environment(\.palette) private var p
    @Environment(\.screenInsets) private var insets
    let city: City
    let tab: Int
    @State private var float = false
    @State private var hourlyMetric: Metric = .temp
    @State private var sheet: SheetRequest?

    var body: some View {
        let f = store.forecasts[city.id]

        ScrollView {
            VStack(spacing: 14) {
                if tab == 1 {
                    MonthView(city: city)
                } else if let f {
                    hero(f).appear(0)
                    HourlyCard(forecast: f, metric: $hourlyMetric).appear(0.08)
                    daysCard(f).appear(0.16)
                    extras(f).appear(0.24)
                    footer(f)
                } else if let error = store.errors[city.id] {
                    VStack(spacing: 14) {
                        Image(systemName: "wifi.slash").font(.system(size: 34, weight: .bold))
                        Text(error).multilineTextAlignment(.center).font(.system(size: 15))
                        Button { Task { await store.load(city) } } label: {
                            Text("Повторить")
                                .font(.system(size: 15, weight: .heavy))
                                .padding(.horizontal, 22)
                                .frame(height: 44)
                                .background(p.chip, in: Capsule())
                        }
                        .buttonStyle(PressStyle())
                    }
                    .padding(.top, 100)
                } else {
                    ProgressView().padding(.top, 140)
                }
            }
        }
        // Поля по бокам задаёт сам скролл, а не отступы внутри: тени и анимации появления
        // карточек больше не обрезаются краем и не «ломаются» у границ.
        .contentMargins(.horizontal, Layout.side, for: .scrollContent)
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .safeAreaPadding(.top, insets.top + Layout.topBar)
        .safeAreaPadding(.bottom, insets.bottom + (store.cities.count > 1 ? 44 : 20))
        .refreshable { await store.load(city) }
        .sheet(item: $sheet) { request in
            if let f = store.forecasts[city.id] {
                ChartSheet(forecast: f, air: store.air[city.id] ?? [:], city: city,
                           metric: request.metric, day: request.day)
                    .environment(\.palette, p)
            }
        }
    }

    private func footer(_ f: Forecast) -> some View {
        let updated = store.loadedAt[city.id].map { " · обновлено " + f.format(Int($0.timeIntervalSince1970), "HH:mm") } ?? ""
        return Text("Данные: Open-Meteo.com" + updated)
            .font(.system(size: 12))
            .foregroundStyle(p.muted)
            .padding(.top, 4)
    }

    // MARK: Главная карточка

    private func hero(_ f: Forecast) -> some View {
        let c = f.current
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Chip(text: capitalized(f.format(c.time, "EEEE, d MMMM")))
                Spacer()
            }
            HStack {
                Button { sheet = SheetRequest(metric: .temp, day: 0) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(deg(c.temperature_2m))
                            .font(.system(size: 88, weight: .heavy))
                            .contentTransition(.numericText())
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                        Text(Condition.text(c.weather_code))
                            .font(.system(size: 19, weight: .heavy))
                        Text("ощущается \(deg(c.apparent_temperature)) · \(deg(f.daily.temperature_2m_max.first ?? nil)) / \(deg(f.daily.temperature_2m_min.first ?? nil))")
                            .font(.system(size: 14))
                            .foregroundStyle(p.muted)
                    }
                }
                .buttonStyle(PressStyle())
                Spacer()
                WeatherIcon(code: c.weather_code, day: c.is_day == 1, size: 58)
                    .offset(y: float ? -5 : 5)
                    .frame(width: 112, height: 112)
                    .inner()
                    .onAppear {
                        withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { float = true }
                    }
            }
            .padding(.vertical, 18)
            .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(headline(f)).font(.system(size: 16, weight: .heavy))
                Text(precipLine(f)).font(.system(size: 13)).foregroundStyle(p.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .inner()
        }
        .padding(18)
        .glass()
    }

    private func headline(_ f: Forecast) -> String {
        let now = f.nowIndex
        let end = min(now + 12, f.hourly.temperature_2m.count - 1)
        let slice = f.hourly.temperature_2m[now...end].compactMap { $0 }
        guard let low = slice.min(), let high = slice.max() else { return "" }
        let current = f.current.temperature_2m
        if high - current >= 2 { return "в ближайшие 12 часов потеплеет до \(deg(high))" }
        if current - low >= 2 { return "в ближайшие 12 часов похолодает до \(deg(low))" }
        return "ближайшие 12 часов без резких перемен"
    }

    private func precipLine(_ f: Forecast) -> String {
        let now = f.nowIndex
        for i in now..<min(now + 24, f.hourly.time.count) {
            let rain = f.hourly.precipitation[i] ?? 0
            let snow = f.hourly.snowfall[i] ?? 0
            if snow > 0.05 { return "снег около \(f.format(f.hourly.time[i], "HH:mm")), до \(num(snow)) см за час" }
            if rain > 0.05 { return "осадки около \(f.format(f.hourly.time[i], "HH:mm")), до \(num(rain)) мм за час" }
        }
        return "без осадков ближайшие сутки"
    }

    // MARK: 10 дней

    /// Компактный список: одна строка на день, без вложенных карточек.
    private func daysCard(_ f: Forecast) -> some View {
        let count = min(10, f.daily.time.count)
        let lows = (0..<count).compactMap { f.daily.temperature_2m_min[$0] }
        let highs = (0..<count).compactMap { f.daily.temperature_2m_max[$0] }
        let lo = lows.min() ?? 0
        let hi = max(highs.max() ?? 1, lo + 1)
        return VStack(alignment: .leading, spacing: 0) {
            Label13(text: "Прогноз на 10 дней").padding(.horizontal, 6).padding(.bottom, 6)
            ForEach(0..<count, id: \.self) { i in
                if i > 0 { Rectangle().fill(p.ink.opacity(0.08)).frame(height: 1) }
                dayRow(f, i, lo: lo, hi: hi)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .glass()
    }

    private func dayRow(_ f: Forecast, _ i: Int, lo: Double, hi: Double) -> some View {
        let code = f.daily.weather_code[i] ?? 3
        let snow = f.daily.snowfall_sum[i] ?? 0
        let rain = f.daily.precipitation_sum[i] ?? 0
        let amount = snow > 0.05 ? "\(num(snow)) см" : rain > 0.05 ? "\(num(rain)) мм" : ""
        let dayLow = f.daily.temperature_2m_min[i]
        let dayHigh = f.daily.temperature_2m_max[i]
        var title = "Сегодня"
        if i > 0 {
            title = capitalized(f.format(f.daily.time[i], "EEE, d MMM")).replacingOccurrences(of: ".", with: "")
        }
        return Button { sheet = SheetRequest(metric: .temp, day: i) } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 14, weight: .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 80, alignment: .leading)
                WeatherIcon(code: code, day: true, size: 20)
                    .frame(width: 26)
                Text(amount)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color(hex: 0x3F8CFF))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 40, alignment: .leading)
                Text(deg(dayLow))
                    .font(.system(size: 14))
                    .foregroundStyle(p.muted)
                    .frame(width: 34, alignment: .trailing)
                DayRangeBar(min: dayLow ?? lo, max: dayHigh ?? hi, lo: lo, hi: hi,
                            marker: i == 0 ? f.current.temperature_2m : nil)
                    .frame(height: 6)
                Text(deg(dayHigh))
                    .font(.system(size: 14, weight: .heavy))
                    .frame(width: 34, alignment: .leading)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    // MARK: Ветер, солнце и плитки

    private func extras(_ f: Forecast) -> some View {
        let c = f.current
        let now = f.nowIndex
        let air = store.air[city.id] ?? [:]
        let aqi = f.hourly.time.indices.contains(now) ? air[f.hourly.time[now]] : nil
        let uv = f.hourlyValue(f.hourly.uv_index, now) ?? 0
        let mm = c.pressure_msl * 0.750062
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible())]

        return LazyVGrid(columns: columns, spacing: 10) {
            Button { sheet = SheetRequest(metric: .wind, day: 0) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    Label13(text: "Ветер")
                    ZStack {
                        Circle()
                            .inset(by: 3)
                            .stroke(style: StrokeStyle(lineWidth: 4, dash: [2, 7.4]))
                            .opacity(0.7)
                        Image(systemName: "location.north.fill")
                            .font(.system(size: 26))
                            .rotationEffect(.degrees(c.wind_direction_10m + 180))
                    }
                    .frame(width: 76, height: 76)
                    .frame(maxWidth: .infinity)
                    .frame(height: 92)
                    Text("\(num(c.wind_speed_10m, 0)) м/с, \(windName(c.wind_direction_10m))")
                        .font(.system(size: 18, weight: .heavy))
                        .frame(maxWidth: .infinity)
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .glass()
            }
            .buttonStyle(PressStyle())

            Button { sheet = SheetRequest(metric: .sun, day: 0) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    Label13(text: "Солнце")
                    SunArc(progress: sunProgress(f))
                        .frame(height: 84)
                    Text("\(f.format(f.daily.sunrise[0], "HH:mm")) – \(f.format(f.daily.sunset[0], "HH:mm"))")
                        .font(.system(size: 18, weight: .heavy))
                        .frame(maxWidth: .infinity)
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .glass()
            }
            .buttonStyle(PressStyle())

            tile("Влажность", .humidity, "\(Int(c.relative_humidity_2m))%", c.relative_humidity_2m / 100,
                 note: c.relative_humidity_2m > 80 ? "сыро" : c.relative_humidity_2m < 30 ? "сухо" : "комфортно")
            tile("Давление", .pressure, "\(Int(mm.rounded())) мм", (mm - 730) / 40, note: "мм рт. ст.")
            tile("УФ-индекс", .uv, "\(Int(uv.rounded()))", uv / 11,
                 note: uv < 3 ? "низкий" : uv < 6 ? "умеренный" : "высокий")
            tile("Воздух", .air, aqi.map { "\(Int($0.rounded()))" } ?? "—", (aqi ?? 0) / 150,
                 note: aqi.map { $0 <= 50 ? "хорошее" : $0 <= 100 ? "приемлемое" : "плохое" } ?? "нет данных")
        }
    }

    private func tile(_ title: String, _ metric: Metric, _ value: String, _ fraction: Double, note: String) -> some View {
        return Button { sheet = SheetRequest(metric: metric, day: 0) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Label13(text: title)
                Text(value).font(.system(size: 24, weight: .heavy))
                FillBar(fraction: fraction)
                Text(note).font(.system(size: 12)).foregroundStyle(p.muted)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass()
        }
        .buttonStyle(PressStyle())
    }

    private func sunProgress(_ f: Forecast) -> Double {
        let rise = Double(f.daily.sunrise[0]), set = Double(f.daily.sunset[0]), now = Double(f.current.time)
        guard set > rise else { return 0 }
        return min(1, max(0, (now - rise) / (set - rise)))
    }
}

struct SunArc: View {
    @Environment(\.palette) private var p
    let progress: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let start = CGPoint(x: 10, y: h - 12)
            let end = CGPoint(x: w - 10, y: h - 12)
            let control = CGPoint(x: w / 2, y: -h * 0.7)
            let t = progress
            let x = (1 - t) * (1 - t) * start.x + 2 * (1 - t) * t * control.x + t * t * end.x
            let y = (1 - t) * (1 - t) * start.y + 2 * (1 - t) * t * control.y + t * t * end.y
            ZStack {
                Path { path in
                    path.move(to: start)
                    path.addQuadCurve(to: end, control: control)
                }
                .stroke(p.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [3, 6]))
                Path { path in
                    path.move(to: CGPoint(x: 0, y: h - 12))
                    path.addLine(to: CGPoint(x: w, y: h - 12))
                }
                .stroke(p.accent, lineWidth: 2)
                Circle().fill(p.accent).frame(width: 16, height: 16).position(x: x, y: y)
            }
        }
    }
}

// MARK: - Почасовой блок

struct HourlyCard: View {
    @Environment(\.palette) private var p
    let forecast: Forecast
    @Binding var metric: Metric

    private let options: [Metric] = [.temp, .rain, .wind]
    private let columnWidth: CGFloat = 62

    var body: some View {
        let f = forecast
        let start = f.nowIndex
        let count = min(24, f.hourly.time.count - start)
        let items: [(label: String, text: String, unit: String, level: Double, code: Int, day: Bool)] = (0..<count).map { k in
            let i = start + k
            let label = k == 0 ? "сейчас" : f.format(f.hourly.time[i], "HH")
            let code = f.hourly.weather_code[i] ?? 3
            let isDay = (f.hourly.is_day[i] ?? 1) == 1
            switch metric {
            case .rain:
                let snow = f.hourly.snowfall[i] ?? 0
                let rain = f.hourly.precipitation[i] ?? 0
                return snow > 0.05 ? (label, num(snow), "см", snow, code, isDay) : (label, num(rain), "мм", rain, code, isDay)
            case .wind:
                let v = f.hourly.wind_speed_10m[i] ?? 0
                return (label, num(v, 0), "м/с", v, code, isDay)
            default:
                let v = f.hourly.temperature_2m[i] ?? 0
                return (label, deg(v), "", v, code, isDay)
            }
        }
        let levels = items.map(\.level)
        let lo = (levels.min() ?? 0) - (metric == .temp ? 2 : 0)
        let hi = max((levels.max() ?? 1) + (metric == .temp ? 2 : 0), lo + 1)

        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(options) { m in
                    Button { withAnimation(.smooth(duration: 0.4)) { metric = m } } label: {
                        Text(m.title)
                            .font(.system(size: 13, weight: .heavy))
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(metric == m ? p.chip : Color.clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(0..<items.count, id: \.self) { k in
                            VStack(spacing: 3) {
                                Text(items[k].label)
                                    .font(.system(size: 12, weight: k == 0 ? .heavy : .regular))
                                    .foregroundStyle(k == 0 ? p.ink : p.muted)
                                WeatherIcon(code: items[k].code, day: items[k].day, size: 20)
                                    .frame(height: 24)
                                Text(items[k].text)
                                    .font(.system(size: 16, weight: .heavy))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Text(items[k].unit.isEmpty ? " " : items[k].unit)
                                    .font(.system(size: 11))
                                    .foregroundStyle(p.muted)
                            }
                            .frame(width: columnWidth)
                        }
                    }
                    Chart {
                        ForEach(0..<items.count, id: \.self) { k in
                            if metric == .rain {
                                BarMark(x: .value("k", Double(k)), y: .value("v", items[k].level), width: 10)
                                    .foregroundStyle(p.accent)
                                    .cornerRadius(3)
                            } else {
                                AreaMark(x: .value("k", Double(k)), yStart: .value("b", lo), yEnd: .value("v", items[k].level))
                                    .foregroundStyle(LinearGradient(colors: [p.accent.opacity(0.32), p.accent.opacity(0.02)],
                                                                    startPoint: .top, endPoint: .bottom))
                                    .interpolationMethod(.catmullRom)
                                LineMark(x: .value("k", Double(k)), y: .value("v", items[k].level))
                                    .foregroundStyle(p.accent)
                                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                                    .interpolationMethod(.catmullRom)
                                PointMark(x: .value("k", Double(k)), y: .value("v", items[k].level))
                                    .symbolSize(50)
                                    .foregroundStyle(p.accent)
                            }
                        }
                    }
                    .chartXScale(domain: -0.5...(Double(items.count) - 0.5))
                    .chartYScale(domain: (metric == .rain ? 0 : lo)...hi)
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(width: columnWidth * CGFloat(items.count), height: 96)
                }
            }
        }
        .padding(14)
        .glass()
    }
}

/// Полоска суточного диапазона: цвет от холодного к тёплому, у «сегодня» — точка текущей температуры.
struct DayRangeBar: View {
    @Environment(\.palette) private var p
    let min: Double
    let max: Double
    let lo: Double
    let hi: Double
    var marker: Double?

    private static let stops: [(Double, UInt32)] = [(-25, 0x7A5CF0), (-10, 0x4A8DFF), (0, 0x5BC8F5),
                                                    (10, 0x6EDB8F), (18, 0xF5D94A), (26, 0xFF9B3D), (34, 0xF0483C)]

    private static func color(_ t: Double) -> Color {
        var best = stops[0]
        for s in stops where abs(s.0 - t) < abs(best.0 - t) { best = s }
        return Color(hex: best.1)
    }

    var body: some View {
        GeometryReader { geo in
            let span = Swift.max(hi - lo, 1)
            let w = geo.size.width
            let x0 = CGFloat((min - lo) / span) * w
            let width = Swift.max(CGFloat((max - min) / span) * w, 8)
            ZStack(alignment: .leading) {
                Capsule().fill(p.chip)
                Capsule()
                    .fill(LinearGradient(colors: [Self.color(min), Self.color(max)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: width)
                    .offset(x: x0)
                if let marker {
                    let mx = CGFloat((Swift.min(Swift.max(marker, lo), hi) - lo) / span) * w
                    Circle()
                        .fill(.white)
                        .frame(width: 8, height: 8)
                        .shadow(color: .black.opacity(0.35), radius: 1.5)
                        .offset(x: Swift.min(Swift.max(mx - 4, 0), w - 8))
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}
