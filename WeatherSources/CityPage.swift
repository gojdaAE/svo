import SwiftUI
import Charts

/// Страница города: `tab` 0 — прогноз, 1 — монитор месяца, 2 — монитор года.
/// Шапку и переключатель рисует ContentView, поэтому страница — только прокручиваемое содержимое.
struct CityPage: View {
    @EnvironmentObject var store: WeatherStore
    @EnvironmentObject var monitor: MonitorStore
    @Environment(\.palette) private var p
    @Environment(\.screenInsets) private var insets
    let city: City
    let tab: Int
    var onSelectTab: ((Int) -> Void)? = nil
    @State private var float = false
    @State private var hourlyMetric: Metric = .temp
    @State private var sheet: SheetRequest?

    var body: some View {
        let f = store.forecasts[city.id]

        ScrollView {
            VStack(spacing: 14) {
                if tab == 1 {
                    ArchiveHub(city: city)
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
        .refreshable {
            if tab == 0 {
                await store.load(city)
            } else {
                await monitor.refreshCity(city)
            }
        }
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

    private func daysCard(_ f: Forecast) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label13(text: "Прогноз на 10 дней").padding(.horizontal, 6)
            ForEach(0..<min(10, f.daily.time.count), id: \.self) { i in
                dayRow(f, i)
            }
        }
        .padding(14)
        .glass()
    }

    /// Горизонтальная карточка дня: день недели и дата, под ними — погода и осадки.
    private func dayRow(_ f: Forecast, _ i: Int) -> some View {
        let code = f.daily.weather_code[i] ?? 3
        let snow = f.daily.snowfall_sum[i] ?? 0
        let rain = f.daily.precipitation_sum[i] ?? 0
        var note = Condition.text(code)
        if snow > 0.05 { note = Condition.isSnow(code) ? "Снег · \(num(snow)) см" : "\(note) · снег \(num(snow)) см" }
        else if rain > 0.05 { note += " · \(num(rain)) мм" }
        let weekday = i == 0 ? "Сегодня" : capitalized(f.format(f.daily.time[i], "EEEE"))
        return Button { sheet = SheetRequest(metric: .temp, day: i) } label: {
            HStack(spacing: 12) {
                WeatherIcon(code: code, day: true, size: 28)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(weekday).font(.system(size: 15, weight: .heavy))
                        Text(f.format(f.daily.time[i], "d MMMM"))
                            .font(.system(size: 13))
                            .foregroundStyle(p.muted)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    Text(note)
                        .font(.system(size: 12))
                        .foregroundStyle(p.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 6)
                Text(deg(f.daily.temperature_2m_max[i])).font(.system(size: 17, weight: .heavy))
                Text(deg(f.daily.temperature_2m_min[i]))
                    .font(.system(size: 15))
                    .foregroundStyle(p.muted)
                    .frame(width: 40, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .inner()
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
                let dayBase = f.daily.time.first ?? f.current.time
                let nowHour = min(24, max(0, Double(f.current.time - dayBase) / 3600))
                let nowElev = f.sunElevation(day: 0, hour: nowHour, latitude: city.latitude, longitude: city.longitude)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label13(text: "Солнце")
                        Spacer()
                        Text(deg(nowElev))
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundStyle(p.muted)
                    }
                    SunArc(forecast: f, city: city)
                        .frame(height: 92)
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

}

struct SunArc: View {
    @Environment(\.palette) private var p
    let forecast: Forecast
    let city: City

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let samples = 96
            let pts: [(hour: Double, deg: Double)] = (0...samples).map { k in
                let hr = Double(k) * 24 / Double(samples)
                return (hr, forecast.sunElevation(day: 0, hour: hr, latitude: city.latitude, longitude: city.longitude))
            }
            let lo = min(-22, (pts.map(\.deg).min() ?? -20) - 3)
            let hi = max(15, (pts.map(\.deg).max() ?? 20) + 3)
            let span = max(1, hi - lo)
            let padX: CGFloat = 8
            let padY: CGFloat = 9
            let usableW = max(1, w - padX * 2)
            let usableH = max(1, h - padY * 2)

            let zeroY = padY + usableH * CGFloat(1 - (0 - lo) / span)
            let dayBase = forecast.daily.time.first ?? forecast.current.time
            let nowHour = min(24, max(0, Double(forecast.current.time - dayBase) / 3600))
            let nowDeg = forecast.sunElevation(day: 0, hour: nowHour, latitude: city.latitude, longitude: city.longitude)
            let sunX = padX + usableW * CGFloat(nowHour / 24)
            let sunY = padY + usableH * CGFloat(1 - (nowDeg - lo) / span)

            let curve = Path { path in
                for (i, pt) in pts.enumerated() {
                    let cx = padX + usableW * CGFloat(pt.hour / 24)
                    let cy = padY + usableH * CGFloat(1 - (pt.deg - lo) / span)
                    if i == 0 { path.move(to: CGPoint(x: cx, y: cy)) }
                    else { path.addLine(to: CGPoint(x: cx, y: cy)) }
                }
            }

            ZStack {
                ForEach([-6.0, -12.0, -18.0], id: \.self) { level in
                    Path { path in
                        let ty = padY + usableH * CGFloat(1 - (level - lo) / span)
                        path.move(to: CGPoint(x: 0, y: ty))
                        path.addLine(to: CGPoint(x: w, y: ty))
                    }
                    .stroke(p.muted.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                }
                curve
                    .stroke(p.muted.opacity(0.55), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [3, 5]))
                    .mask(alignment: .top) {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: max(0, min(h, zeroY)))
                            Color.black
                        }
                    }
                curve
                    .stroke(p.accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .mask(alignment: .top) {
                        VStack(spacing: 0) {
                            Color.black.frame(height: max(0, min(h, zeroY)))
                            Color.clear
                        }
                    }
                Path { path in
                    path.move(to: CGPoint(x: 0, y: zeroY))
                    path.addLine(to: CGPoint(x: w, y: zeroY))
                }
                .stroke(p.ink.opacity(0.28), lineWidth: 1.5)

                if nowDeg >= 0 {
                    Circle().fill(p.accent.opacity(0.25)).frame(width: 24, height: 24).position(x: sunX, y: sunY)
                    Circle().fill(p.accent).frame(width: 14, height: 14).position(x: sunX, y: sunY)
                } else {
                    Circle().fill(p.solid).frame(width: 13, height: 13).position(x: sunX, y: sunY)
                    Circle().strokeBorder(p.accent.opacity(0.85), lineWidth: 3).frame(width: 13, height: 13).position(x: sunX, y: sunY)
                }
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
                        if metric != .rain {
                            // Крайние точки продолжают линию до границ карточки, чтобы график не обрывался.
                            ForEach(-1...items.count, id: \.self) { k in
                                let level = items[min(items.count - 1, max(0, k))].level
                                let xk = k < 0 ? -0.5 : (k >= items.count ? Double(items.count) - 0.5 : Double(k))
                                AreaMark(x: .value("k", xk), yStart: .value("b", lo), yEnd: .value("v", level))
                                    .foregroundStyle(LinearGradient(colors: [p.accent.opacity(0.32), p.accent.opacity(0.02)],
                                                                    startPoint: .top, endPoint: .bottom))
                                    .interpolationMethod(.monotone)
                                LineMark(x: .value("k", xk), y: .value("v", level))
                                    .foregroundStyle(p.accent)
                                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                                    .interpolationMethod(.monotone)
                            }
                        }
                        ForEach(0..<items.count, id: \.self) { k in
                            if metric == .rain {
                                RectangleMark(xStart: .value("k", Double(k) - 0.09), xEnd: .value("k", Double(k) + 0.09),
                                              yStart: .value("b", 0.0), yEnd: .value("v", items[k].level))
                                    .foregroundStyle(p.accent)
                                    .cornerRadius(3)
                            } else {
                                PointMark(x: .value("k", Double(k)), y: .value("v", items[k].level))
                                    .symbolSize(50)
                                    .foregroundStyle(p.accent)
                            }
                        }
                    }
                    .chartXScale(domain: -0.5...(Double(items.count) - 0.5), range: .plotDimension(padding: 0))
                    .chartYScale(domain: (metric == .rain ? 0.0 : lo)...hi, range: .plotDimension(padding: 6))
                    .chartXAxis {
                        AxisMarks(values: Array(0..<items.count).map(Double.init)) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                        }
                    }
                    .chartYAxis {
                        AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(p.muted.opacity(0.35))
                        }
                    }
                    .frame(width: columnWidth * CGFloat(items.count), height: 96)
                }
            }
            .contentMargins(0, for: .scrollContent)
        }
        .padding(14)
        .glass()
    }
}
