import WidgetKit
import SwiftUI
import AppIntents

// Таргет WeatherWidget. Нужны файлы: Models.swift, Theme.swift, Sky.swift, Shared.swift и этот.
//
// Два виджета:
//  • «Погода» — малый, средний, большой и три для экрана блокировки. Сделан на StaticConfiguration (без AppIntents),
//    потому что AppIntentConfiguration ломается, когда сайдлоадер меняет Bundle ID. Город: первый в списке приложения
//    (если работает App Group), иначе Екатеринбург.
//  • «Показатель» — малый и средний: ощущается, ветер, влажность, давление, УФ, осадки, солнце. Город выбирается
//    из списка приложения или вводится текстом в настройках виджета.

// MARK: - Настройки виджета (AppIntents)

struct CityEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Город")
    static let defaultQuery = CityQuery()

    var id: Int
    var name: String
    var subtitle: String?

    var displayRepresentation: DisplayRepresentation {
        if let subtitle, !subtitle.isEmpty {
            return DisplayRepresentation(title: "\(name)", subtitle: "\(subtitle)")
        }
        return DisplayRepresentation(title: "\(name)")
    }

    init(id: Int, name: String, subtitle: String?) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
    }

    init(_ city: City) {
        self.init(id: city.id, name: city.name, subtitle: city.admin1)
    }
}

struct CityQuery: EntityQuery {
    func entities(for identifiers: [Int]) async throws -> [CityEntity] {
        SharedStore.loadCities().filter { identifiers.contains($0.id) }.map { CityEntity($0) }
    }

    func suggestedEntities() async throws -> [CityEntity] {
        SharedStore.loadCities().map { CityEntity($0) }
    }
}

enum DetailMetric: String, AppEnum {
    case feels, wind, humidity, pressure, uv, precip, sun

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Показатель")
    static let caseDisplayRepresentations: [DetailMetric: DisplayRepresentation] = [
        .feels: DisplayRepresentation(title: "Ощущается как"),
        .wind: DisplayRepresentation(title: "Ветер"),
        .humidity: DisplayRepresentation(title: "Влажность"),
        .pressure: DisplayRepresentation(title: "Давление"),
        .uv: DisplayRepresentation(title: "УФ-индекс"),
        .precip: DisplayRepresentation(title: "Осадки"),
        .sun: DisplayRepresentation(title: "Восход и закат")
    ]
}

struct SelectDetailIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Показатель"
    static var description = IntentDescription("Город и показатель для виджета.")

    @Parameter(title: "Город")
    var city: CityEntity?

    /// Работает и без App Group: виджет сам ищет координаты через геокодер Open-Meteo.
    @Parameter(title: "Название города", description: "Введи название, если списка городов нет или нужного города в нём нет.", default: "")
    var cityName: String

    @Parameter(title: "Показатель", default: .feels)
    var metric: DetailMetric
}

// MARK: - Данные и таймлайн

struct WeatherEntry: TimelineEntry {
    let date: Date
    let city: City
    let forecast: Forecast?
    /// true — данные только что загружены и `current` актуален; false — берём значения из почасового ряда.
    let live: Bool
    var metric: DetailMetric = .feels
}

private func at<T>(_ array: [T?], _ i: Int) -> T? {
    array.indices.contains(i) ? array[i] : nil
}

enum Loader {
    static func resolve(_ entity: CityEntity?) -> City {
        let all = SharedStore.loadCities()
        if let entity, let city = all.first(where: { $0.id == entity.id }) { return city }
        return all.first ?? SharedStore.loadCity()
    }

    /// Город из текстового поля настроек: ищем через геокодер и запоминаем в `UserDefaults.standard` виджета.
    static func resolve(_ entity: CityEntity?, name: String) async -> City {
        let query = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty, let found = await lookup(query) { return found }
        return resolve(entity)
    }

    private static func lookup(_ name: String) async -> City? {
        let key = "widget.lookup." + name.lowercased()
        if let data = UserDefaults.standard.data(forKey: key),
           let cached = try? JSONDecoder().decode(City.self, from: data) { return cached }
        var request = URLRequest(url: OpenMeteo.geocodeURL(name))
        request.timeoutInterval = 15
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let city = (try? JSONDecoder().decode(SearchResponse.self, from: data))?.results?.first else { return nil }
        if let encoded = try? JSONEncoder().encode(city) { UserDefaults.standard.set(encoded, forKey: key) }
        return city
    }

    static func forecast(for city: City) async -> (forecast: Forecast, fresh: Bool)? {
        // Две попытки: в расширении первый запрос после «пробуждения» часто обрывается.
        for attempt in 0..<2 {
            var request = URLRequest(url: OpenMeteo.forecastURL(city))
            request.timeoutInterval = 15
            if let (data, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
               let f = try? JSONDecoder().decode(Forecast.self, from: data) {
                SharedStore.saveForecast(data, city: city)
                return (f, true)
            }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
        }
        // Нет сети: последний удачный ответ (его сохраняет и приложение, и сам виджет).
        if let cached = SharedStore.cachedForecast(city: city) { return (cached, false) }
        return nil
    }

    static func timeline(city: City, metric: DetailMetric = .feels) async -> Timeline<WeatherEntry> {
        let now = Date()
        guard let result = await forecast(for: city) else {
            let empty = WeatherEntry(date: now, city: city, forecast: nil, live: false, metric: metric)
            return Timeline(entries: [empty], policy: .after(now.addingTimeInterval(5 * 60)))
        }
        // Первая запись — «сейчас», дальше по одной на каждый ближайший час:
        // температура и значок в виджете меняются и без новой загрузки.
        var entries = [WeatherEntry(date: now, city: city, forecast: result.forecast, live: result.fresh, metric: metric)]
        let hour: TimeInterval = 3600
        let nextHour = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / hour).rounded(.down) * hour + hour)
        for k in 0..<6 {
            entries.append(WeatherEntry(date: nextHour.addingTimeInterval(Double(k) * hour), city: city,
                                        forecast: result.forecast, live: false, metric: metric))
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60)))
    }

    static func sampleEntry(metric: DetailMetric = .feels) -> WeatherEntry {
        WeatherEntry(date: Date(), city: .ekb, forecast: Sample.forecast(), live: true, metric: metric)
    }
}

/// Провайдер без AppIntents: не зависит от Bundle ID и переподписи.
struct StaticProvider: TimelineProvider {
    func placeholder(in context: Context) -> WeatherEntry { Loader.sampleEntry() }

    func getSnapshot(in context: Context, completion: @escaping (WeatherEntry) -> Void) {
        if context.isPreview { completion(Loader.sampleEntry()); return }
        Task {
            let entry = await Loader.timeline(city: Loader.resolve(nil)).entries.first ?? Loader.sampleEntry()
            completion(entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WeatherEntry>) -> Void) {
        Task {
            completion(await Loader.timeline(city: Loader.resolve(nil)))
        }
    }
}

struct DetailProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WeatherEntry { Loader.sampleEntry() }

    func snapshot(for configuration: SelectDetailIntent, in context: Context) async -> WeatherEntry {
        if context.isPreview { return Loader.sampleEntry(metric: configuration.metric) }
        let city = await Loader.resolve(configuration.city, name: configuration.cityName)
        return await Loader.timeline(city: city, metric: configuration.metric).entries.first
            ?? Loader.sampleEntry(metric: configuration.metric)
    }

    func timeline(for configuration: SelectDetailIntent, in context: Context) async -> Timeline<WeatherEntry> {
        let city = await Loader.resolve(configuration.city, name: configuration.cityName)
        return await Loader.timeline(city: city, metric: configuration.metric)
    }
}

// MARK: - Срез прогноза на момент записи

struct Slot: Identifiable {
    let id: Int
    let label: String
    let code: Int
    let isDay: Bool
    /// 0 — обычный час, 1 — восход, 2 — закат
    let sun: Int
    let text: String
    let precipText: String
}

struct Now {
    let f: Forecast
    let date: Date
    let live: Bool
    let u: Int
    let idx: Int
    let day: Int

    init(_ f: Forecast, date: Date, live: Bool) {
        let t = Int(date.timeIntervalSince1970)
        self.f = f
        self.date = date
        self.live = live
        self.u = t
        self.idx = f.hourly.time.lastIndex { $0 <= t } ?? 0
        self.day = f.daily.time.lastIndex { $0 <= t } ?? 0
    }

    private func hour(_ a: [Double?]) -> Double? { at(a, idx) }

    var temp: Double { live ? f.current.temperature_2m : (hour(f.hourly.temperature_2m) ?? f.current.temperature_2m) }
    var feels: Double { live ? f.current.apparent_temperature : (hour(f.hourly.apparent_temperature) ?? f.current.apparent_temperature) }
    var humidity: Double { live ? f.current.relative_humidity_2m : (hour(f.hourly.relative_humidity_2m) ?? f.current.relative_humidity_2m) }
    var pressure: Double { live ? f.current.pressure_msl : (hour(f.hourly.pressure_msl) ?? f.current.pressure_msl) }
    var wind: Double { live ? f.current.wind_speed_10m : (hour(f.hourly.wind_speed_10m) ?? f.current.wind_speed_10m) }
    var gusts: Double { live ? f.current.wind_gusts_10m : (hour(f.hourly.wind_gusts_10m) ?? f.current.wind_gusts_10m) }
    var uv: Double { hour(f.hourly.uv_index) ?? 0 }
    var code: Int { live ? f.current.weather_code : (at(f.hourly.weather_code, idx) ?? f.current.weather_code) }
    var isDay: Bool { live ? f.current.is_day == 1 : (at(f.hourly.is_day, idx) ?? f.current.is_day) == 1 }

    var hi: Double? { at(f.daily.temperature_2m_max, day) }
    var lo: Double? { at(f.daily.temperature_2m_min, day) }
    var highLow: String { "\(deg(hi)) / \(deg(lo))" }

    var mmHg: Int { Int((pressure * 0.750062).rounded()) }

    var dewPoint: Double {
        let a = 17.62, b = 243.12
        let g = log(Swift.max(humidity, 1) / 100) + a * temp / (b + temp)
        return b * g / (a - g)
    }

    var windDirShort: String { live ? " \(windName(f.current.wind_direction_10m))" : "" }

    var pressureArrow: String {
        guard let now = at(f.hourly.pressure_msl, idx), let before = at(f.hourly.pressure_msl, idx - 3) else { return "→" }
        let d = (now - before) * 0.750062
        return d > 0.8 ? "↑" : d < -0.8 ? "↓" : "→"
    }

    var todayRain: Double { at(f.daily.precipitation_sum, day) ?? 0 }
    var todaySnow: Double { at(f.daily.snowfall_sum, day) ?? 0 }

    var sunRangeText: String {
        guard let rise = at(f.daily.sunrise.map { Optional($0) }, day),
              let down = at(f.daily.sunset.map { Optional($0) }, day) else { return "—" }
        return "\(f.format(rise, "HH:mm"))–\(f.format(down, "HH:mm"))"
    }

    var nextSunLabel: String {
        let rise = at(f.daily.sunrise.map { Optional($0) }, day)
        let down = at(f.daily.sunset.map { Optional($0) }, day)
        let nextRise = at(f.daily.sunrise.map { Optional($0) }, day + 1)
        if let rise, u < rise { return "восх. \(f.format(rise, "HH:mm"))" }
        if let down, u < down { return "закат \(f.format(down, "HH:mm"))" }
        if let nextRise { return "восх. \(f.format(nextRise, "HH:mm"))" }
        return "—"
    }

    /// Ближайшие `count` слотов: часы и, между ними, восход и закат (как в Погоде от Apple).
    func slots(_ count: Int) -> [Slot] {
        let total = f.hourly.time.count
        guard total > 0 else { return [] }
        let end = min(idx + count, total)
        var items: [(key: Int, slot: Slot)] = []

        for i in idx..<end {
            let t = f.hourly.time[i]
            let snow = at(f.hourly.snowfall, i) ?? 0
            let rain = at(f.hourly.precipitation, i) ?? 0
            let pText = snow > 0.05 ? "\(num(snow))см" : (rain > 0.05 ? "\(num(rain))мм" : "")
            items.append((t, Slot(id: t,
                                  label: i == idx ? "сейчас" : f.format(t, "HH"),
                                  code: i == idx ? code : (at(f.hourly.weather_code, i) ?? 3),
                                  isDay: i == idx ? isDay : (at(f.hourly.is_day, i) ?? 1) == 1,
                                  sun: 0,
                                  text: i == idx ? deg(temp) : deg(at(f.hourly.temperature_2m, i)),
                                  precipText: pText)))
        }

        let lowerBound = f.hourly.time[idx]
        let upperBound = f.hourly.time[end - 1] + 3600
        let events = f.daily.sunrise.map { ($0, 1) } + f.daily.sunset.map { ($0, 2) }
        for (t, kind) in events where t > u && t > lowerBound && t < upperBound {
            items.append((t, Slot(id: t + kind, label: f.format(t, "HH:mm"), code: 0, isDay: true,
                                  sun: kind, text: kind == 1 ? "Восход" : "Закат", precipText: "")))
        }
        return items.sorted { $0.key < $1.key }.prefix(count).map { $0.slot }
    }
}

// MARK: - Виджет «Погода»

struct WeatherWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WeatherEntry

    var body: some View {
        if let f = entry.forecast {
            let n = Now(f, date: entry.date, live: entry.live)
            let p = Palette.make(theme: SharedStore.theme(), code: n.code, isDay: n.isDay)
            content(n, p)
                .environment(\.palette, p)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: p.bg, startPoint: .topLeading, endPoint: .bottomTrailing)
                }
        } else {
            EmptyWidgetView()
        }
    }

    @ViewBuilder
    private func content(_ n: Now, _ p: Palette) -> some View {
        switch family {
        case .accessoryInline: inline(n)
        case .accessoryCircular: circular(n)
        case .accessoryRectangular: rectangular(n)
        case .systemMedium: medium(n, p)
        case .systemLarge: large(n, p)
        default: small(n, p)
        }
    }

    // MARK: Малый

    private func small(_ n: Now, _ p: Palette) -> some View {
        let thirdMetric = n.todaySnow > 0.05 ? "\(num(n.todaySnow)) см"
            : (n.todayRain > 0.05 ? "\(num(n.todayRain)) мм" : "\(Int(n.humidity.rounded()))%")
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.city.name)
                        .font(.system(size: 13, weight: .heavy))
                        .lineLimit(1)
                    Text("ощущ. \(deg(n.feels))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                WeatherIcon(code: n.code, day: n.isDay, size: 22)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(deg(n.temp))
                    .font(.system(size: 36, weight: .heavy))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text("↑\(deg(n.hi)) ↓\(deg(n.lo))")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(p.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Text(Condition.text(n.code))
                .font(.system(size: 12, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            HStack(spacing: 4) {
                Text("\(num(n.wind, 0))м/с")
                Spacer(minLength: 2)
                Text("\(n.mmHg)мм")
                Spacer(minLength: 2)
                Text(thirdMetric)
            }
            .font(.system(size: 10.5, weight: .heavy))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(p.inner, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .foregroundStyle(p.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Общие блоки

    private func header(_ n: Now, _ p: Palette, tempSize: CGFloat) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.city.name).font(.system(size: 13, weight: .heavy)).lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(deg(n.temp))
                        .font(.system(size: tempSize, weight: .heavy))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    Text("ощ. \(deg(n.feels))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 4) {
                    WeatherIcon(code: n.code, day: n.isDay, size: 18)
                    Text(Condition.text(n.code))
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                }
                Text("макс \(deg(n.hi)) · мин \(deg(n.lo))")
                    .font(.system(size: 11))
                    .foregroundStyle(p.muted)
                    .lineLimit(1)
            }
        }
    }

    private func column(_ s: Slot, _ p: Palette, icon: CGFloat, rain: Bool) -> some View {
        VStack(spacing: 3) {
            Text(s.label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(p.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Group {
                if s.sun == 0 {
                    WeatherIcon(code: s.code, day: s.isDay, size: icon)
                } else {
                    Image(systemName: s.sun == 1 ? "sunrise.fill" : "sunset.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color(hex: 0xFFAA1F), p.ink)
                        .font(.system(size: icon))
                }
            }
            .frame(height: icon + 3)
            Text(s.text)
                .font(.system(size: s.sun == 0 ? 13 : 10.5, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if rain {
                Text(s.precipText.isEmpty ? " " : s.precipText)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color(hex: 0x3F8CFF))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func hourly(_ n: Now, _ p: Palette, icon: CGFloat, rain: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(n.slots(6)) { s in column(s, p, icon: icon, rain: rain) }
        }
    }

    // MARK: Средний

    private func medium(_ n: Now, _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            header(n, p, tempSize: 28)
            HStack(spacing: 4) {
                Label("\(num(n.wind, 0)) м/с\(n.windDirShort)", systemImage: "wind")
                Spacer(minLength: 2)
                Text("\(n.mmHg) мм \(n.pressureArrow)")
                Spacer(minLength: 2)
                Text("\(Int(n.humidity.rounded()))%")
                Spacer(minLength: 2)
                Text(n.nextSunLabel)
            }
            .font(.system(size: 10.5, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(p.inner, in: Capsule())
            Spacer(minLength: 0)
            hourly(n, p, icon: 15, rain: false)
        }
        .foregroundStyle(p.ink)
    }

    // MARK: Большой

    private func large(_ n: Now, _ p: Palette) -> some View {
        let f = n.f
        let first = n.day
        let last = min(first + 6, f.daily.time.count)
        let lows = (first..<last).compactMap { at(f.daily.temperature_2m_min, $0) }
        let highs = (first..<last).compactMap { at(f.daily.temperature_2m_max, $0) }
        let lo = lows.min() ?? 0
        let hi = max(highs.max() ?? 1, lo + 1)

        return VStack(alignment: .leading, spacing: 7) {
            header(n, p, tempSize: 34)
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    miniTile("ВЕТЕР", "\(num(n.wind, 0)) м/с\(n.windDirShort) · пор. \(num(n.gusts, 0))", p)
                    miniTile("ДАВЛЕНИЕ", "\(n.mmHg) мм \(n.pressureArrow)", p)
                }
                HStack(spacing: 6) {
                    miniTile("ВЛАЖНОСТЬ", "\(Int(n.humidity.rounded()))% · роса \(deg(n.dewPoint))", p)
                    miniTile("СОЛНЦЕ", "\(n.sunRangeText) · УФ \(Int(n.uv.rounded()))", p)
                }
            }
            hourly(n, p, icon: 16, rain: true)
            Rectangle().fill(p.ink.opacity(0.14)).frame(height: 1)
            VStack(spacing: 0) {
                ForEach(first..<last, id: \.self) { i in
                    dayRow(n, i, lo: lo, hi: hi, p)
                    if i < last - 1 { Spacer(minLength: 0) }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .foregroundStyle(p.ink)
    }

    private func miniTile(_ title: String, _ value: String, _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(p.muted)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 11.5, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(p.inner, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func dayRow(_ n: Now, _ i: Int, lo: Double, hi: Double, _ p: Palette) -> some View {
        let f = n.f
        let dayLow = at(f.daily.temperature_2m_min, i)
        let dayHigh = at(f.daily.temperature_2m_max, i)
        let snow = at(f.daily.snowfall_sum, i) ?? 0
        let rain = at(f.daily.precipitation_sum, i) ?? 0
        let precip = snow > 0.1 ? "\(num(snow, 0))см" : (rain > 0.1 ? "\(num(rain, 0))мм" : "")
        let title = i == n.day ? "Сегодня" : capitalized(f.format(f.daily.time[i], "EEE, d MMM"))
        return HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12.5, weight: .bold))
                .frame(width: 78, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            WeatherIcon(code: at(f.daily.weather_code, i) ?? 3, day: true, size: 16)
                .frame(width: 20)
            Text(precip)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color(hex: 0x3F8CFF))
                .frame(width: 28, alignment: .trailing)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(deg(dayLow))
                .font(.system(size: 12.5))
                .foregroundStyle(p.muted)
                .frame(width: 34, alignment: .trailing)
            WidgetRangeBar(min: dayLow ?? lo, max: dayHigh ?? hi, lo: lo, hi: hi,
                           marker: i == n.day ? n.temp : nil)
                .frame(height: 5)
            Text(deg(dayHigh))
                .font(.system(size: 12.5, weight: .heavy))
                .frame(width: 34, alignment: .leading)
        }
    }

    // MARK: Экран блокировки

    private func circular(_ n: Now) -> some View {
        let lo = n.lo ?? n.temp - 1
        let hi = max(n.hi ?? n.temp + 1, lo + 1)
        return Gauge(value: min(max(n.temp, lo), hi), in: lo...hi) {
            Image(systemName: Condition.symbol(n.code, day: n.isDay))
        } currentValueLabel: {
            Text(deg(n.temp))
        } minimumValueLabel: {
            Text(deg(lo)).font(.system(size: 9))
        } maximumValueLabel: {
            Text(deg(hi)).font(.system(size: 9))
        }
        .gaugeStyle(.accessoryCircular)
        .widgetAccentable()
    }

    private func rectangular(_ n: Now) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(entry.city.name).font(.system(size: 13, weight: .bold)).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: Condition.symbol(n.code, day: n.isDay)).font(.system(size: 13))
                Text("\(deg(n.temp)) (\(deg(n.feels)))")
                    .font(.system(size: 13, weight: .heavy))
                    .lineLimit(1)
            }
            Text("\(Condition.text(n.code)) · ↑\(deg(n.hi)) ↓\(deg(n.lo))")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Text("\(num(n.wind, 0)) м/с · \(n.mmHg) мм · \(Int(n.humidity.rounded()))%")
                .font(.system(size: 11))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetAccentable()
    }

    private func inline(_ n: Now) -> some View {
        Label("\(entry.city.name) \(deg(n.temp)) (ощ. \(deg(n.feels))) · \(num(n.wind, 0)) м/с",
              systemImage: Condition.symbol(n.code, day: n.isDay))
    }
}

/// Полоска диапазона дня с цветом от холодного к тёплому и точкой «сейчас».
struct WidgetRangeBar: View {
    let min: Double
    let max: Double
    let lo: Double
    let hi: Double
    var marker: Double?

    static func color(_ t: Double) -> Color {
        let stops: [(Double, UInt32)] = [(-25, 0x7A5CF0), (-10, 0x4A8DFF), (0, 0x5BC8F5),
                                         (10, 0x6EDB8F), (18, 0xF5D94A), (26, 0xFF9B3D), (34, 0xF0483C)]
        if t <= stops[0].0 { return Color(hex: stops[0].1) }
        for i in 1..<stops.count where t <= stops[i].0 {
            // Без интерполяции цветов: берём ближайшую опорную точку градиента.
            return Color(hex: (t - stops[i - 1].0 < stops[i].0 - t) ? stops[i - 1].1 : stops[i].1)
        }
        return Color(hex: stops[stops.count - 1].1)
    }

    var body: some View {
        GeometryReader { geo in
            let span = Swift.max(hi - lo, 1)
            let w = geo.size.width
            let x0 = CGFloat((min - lo) / span) * w
            let width = Swift.max(CGFloat((max - min) / span) * w, 6)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.14))
                Capsule()
                    .fill(LinearGradient(colors: [Self.color(min), Self.color(max)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: width)
                    .offset(x: x0)
                if let marker {
                    let mx = CGFloat((Swift.min(Swift.max(marker, lo), hi) - lo) / span) * w
                    Circle()
                        .fill(.white)
                        .frame(width: 7, height: 7)
                        .shadow(color: .black.opacity(0.3), radius: 1)
                        .offset(x: Swift.min(Swift.max(mx - 3.5, 0), w - 7))
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

struct EmptyWidgetView: View {
    var body: some View {
        let p = Palette.make(theme: SharedStore.theme(), code: 0, isDay: true)
        VStack(spacing: 6) {
            Image(systemName: "icloud.slash").font(.system(size: 26, weight: .bold))
            Text("Нет данных").font(.system(size: 14, weight: .heavy))
            Text("Откройте приложение").font(.system(size: 12)).foregroundStyle(p.muted)
        }
        .foregroundStyle(p.ink)
        .multilineTextAlignment(.center)
        .containerBackground(for: .widget) {
            LinearGradient(colors: p.bg, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

// MARK: - Виджет «Показатель»

struct DetailData {
    var title: String
    var symbol: String
    var value: String
    var sub: String
    var note: String
    var fraction: Double
}

extension Now {
    func detail(_ metric: DetailMetric) -> DetailData {
        switch metric {
        case .feels:
            let diff = feels - temp
            let note = diff <= -1 ? "Ветер делает холоднее" : diff >= 1 ? "Влажность делает теплее" : "Близко к фактической"
            return DetailData(title: "Ощущается", symbol: "thermometer.medium", value: deg(feels),
                              sub: "Фактически \(deg(temp))", note: note, fraction: (feels + 30) / 70)
        case .wind:
            let dir = live ? " · \(windName(f.current.wind_direction_10m))" : ""
            return DetailData(title: "Ветер", symbol: "wind", value: "\(num(wind, 0)) м/с",
                              sub: "Порывы до \(num(gusts, 0)) м/с" + dir,
                              note: wind < 4 ? "Слабый" : wind < 9 ? "Умеренный" : wind < 15 ? "Сильный" : "Штормовой",
                              fraction: wind / 20)
        case .humidity:
            let a = 17.62, b = 243.12
            let g = log(max(humidity, 1) / 100) + a * temp / (b + temp)
            let dew = b * g / (a - g)
            return DetailData(title: "Влажность", symbol: "humidity", value: "\(Int(humidity.rounded()))%",
                              sub: "Точка росы \(deg(dew))",
                              note: humidity > 80 ? "Сыро" : humidity < 30 ? "Сухо" : "Комфортно",
                              fraction: humidity / 100)
        case .pressure:
            let mm = pressure * 0.750062
            var trend = "Стабильно"
            if let now = at(f.hourly.pressure_msl, idx), let before = at(f.hourly.pressure_msl, idx - 3) {
                let d = (now - before) * 0.750062
                trend = d > 0.8 ? "Растёт" : d < -0.8 ? "Падает" : "Стабильно"
            }
            return DetailData(title: "Давление", symbol: "gauge.medium", value: "\(Int(mm.rounded())) мм",
                              sub: "мм рт. ст.", note: trend, fraction: (mm - 730) / 40)
        case .uv:
            let v = uv
            let note = v < 3 ? "Низкий" : v < 6 ? "Умеренный" : v < 8 ? "Высокий" : v < 11 ? "Очень высокий" : "Экстремальный"
            return DetailData(title: "УФ-индекс", symbol: "sun.max", value: "\(Int(v.rounded()))",
                              sub: note, note: v < 3 ? "Защита не нужна" : "Нужен SPF", fraction: v / 11)
        case .precip:
            let rain = at(f.daily.precipitation_sum, day) ?? 0
            let snow = at(f.daily.snowfall_sum, day) ?? 0
            let tomorrow = at(f.daily.precipitation_sum, day + 1) ?? 0
            return DetailData(title: "Осадки", symbol: "drop",
                              value: snow > 0.05 ? "\(num(snow)) см" : "\(num(rain)) мм",
                              sub: snow > 0.05 ? "Снег сегодня" : "Сегодня",
                              note: "Завтра \(num(tomorrow)) мм", fraction: rain / 15)
        case .sun:
            let rise = at(f.daily.sunrise.map { Optional($0) }, day)
            let down = at(f.daily.sunset.map { Optional($0) }, day)
            let nextRise = at(f.daily.sunrise.map { Optional($0) }, day + 1)
            if let rise, let down {
                if u < rise {
                    return DetailData(title: "Восход", symbol: "sunrise.fill", value: f.format(rise, "HH:mm"),
                                      sub: "Закат \(f.format(down, "HH:mm"))", note: "", fraction: 0)
                }
                if u < down {
                    return DetailData(title: "Закат", symbol: "sunset.fill", value: f.format(down, "HH:mm"),
                                      sub: "Восход \(f.format(rise, "HH:mm"))", note: "",
                                      fraction: Double(u - rise) / Double(max(down - rise, 1)))
                }
                if let nextRise {
                    return DetailData(title: "Восход", symbol: "sunrise.fill", value: f.format(nextRise, "HH:mm"),
                                      sub: "Закат \(f.format(down, "HH:mm"))", note: "", fraction: 1)
                }
            }
            return DetailData(title: "Солнце", symbol: "sun.horizon", value: "—", sub: "", note: "", fraction: 0)
        }
    }
}

struct DetailWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WeatherEntry

    var body: some View {
        if let f = entry.forecast {
            let n = Now(f, date: entry.date, live: entry.live)
            let p = Palette.make(theme: SharedStore.theme(), code: n.code, isDay: n.isDay)
            Group {
                if family == .systemMedium {
                    mediumDetails(n, p)
                } else {
                    smallDetail(n, p)
                }
            }
            .foregroundStyle(p.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.palette, p)
            .containerBackground(for: .widget) {
                LinearGradient(colors: p.bg, startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        } else {
            EmptyWidgetView()
        }
    }

    private func smallDetail(_ n: Now, _ p: Palette) -> some View {
        let d = n.detail(entry.metric)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: d.symbol).font(.system(size: 11, weight: .bold))
                Text(d.title.uppercased()).font(.system(size: 11, weight: .heavy)).lineLimit(1)
                Spacer(minLength: 4)
                Text(entry.city.name).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(p.muted)
            Text(d.value)
                .font(.system(size: 36, weight: .heavy))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(.top, 6)
            Text(d.sub)
                .font(.system(size: 13, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            FillBar(fraction: d.fraction).padding(.bottom, 6)
            Text(d.note.isEmpty ? entry.city.name : d.note)
                .font(.system(size: 12))
                .foregroundStyle(p.muted)
                .lineLimit(1)
        }
    }

    private func mediumDetails(_ n: Now, _ p: Palette) -> some View {
        let metrics: [DetailMetric] = [.feels, .wind, .pressure, .humidity, .precip, .sun]
        let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(entry.city.name)
                    .font(.system(size: 13, weight: .heavy))
                    .lineLimit(1)
                Text(deg(n.temp))
                    .font(.system(size: 14, weight: .heavy))
                Spacer(minLength: 4)
                Text(Condition.text(n.code))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(p.muted)
                    .lineLimit(1)
            }
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(metrics, id: \.self) { m in
                    let d = n.detail(m)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 3) {
                            Image(systemName: d.symbol).font(.system(size: 9.5, weight: .bold))
                            Text(d.title).font(.system(size: 9.5, weight: .bold)).lineLimit(1)
                        }
                        .foregroundStyle(p.muted)
                        Text(d.value)
                            .font(.system(size: 15, weight: .heavy))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(d.note.isEmpty ? d.sub : d.note)
                            .font(.system(size: 9.5))
                            .foregroundStyle(p.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(p.inner, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }
        }
    }
}

// MARK: - Пример данных для галереи виджетов

enum Sample {
    static func forecast() -> Forecast {
        let now = Int(Date().timeIntervalSince1970)
        let h0 = now - now % 3600
        let n = 48
        func series(_ base: Double, _ amp: Double) -> [Double?] {
            (0..<n).map { base + amp * sin(Double($0 - 4) / 24 * 2 * Double.pi) }
        }
        let times = (0..<n).map { h0 + $0 * 3600 }
        let temps = series(2, 4)
        let feelsLike: [Double?] = temps.map { value in value.map { $0 - 3 } }
        let dayFlags: [Int?] = times.map { t in
            let hour = (t % 86400) / 3600
            return (hour >= 5 && hour < 15) ? 1 : 0
        }
        let hourly = Forecast.Hourly(
            time: times,
            temperature_2m: temps,
            apparent_temperature: feelsLike,
            weather_code: (0..<n).map { $0 % 9 < 5 ? 2 : 61 },
            is_day: dayFlags,
            precipitation: (0..<n).map { $0 % 9 < 5 ? 0 : 0.4 },
            snowfall: Array(repeating: 0, count: n),
            wind_speed_10m: series(5, 2),
            wind_gusts_10m: series(9, 3),
            relative_humidity_2m: series(72, 10),
            pressure_msl: series(1015, 3),
            uv_index: Array(repeating: 1, count: n))
        let day0 = h0 - h0 % 86400
        let days = 7
        let dayTimes = (0..<days).map { day0 + $0 * 86400 }
        let daily = Forecast.Daily(
            time: dayTimes,
            weather_code: (0..<days).map { [2, 61, 3, 71, 2, 0, 1][$0 % 7] },
            temperature_2m_max: (0..<days).map { 3 + Double($0 % 4) },
            temperature_2m_min: (0..<days).map { -4 + Double($0 % 3) },
            sunrise: dayTimes.map { $0 + 5 * 3600 + 50 * 60 },
            sunset: dayTimes.map { $0 + 14 * 3600 + 40 * 60 },
            precipitation_sum: (0..<days).map { $0 % 2 == 0 ? 0 : 1.6 },
            snowfall_sum: Array(repeating: 0, count: days))
        let current = Forecast.Current(
            time: now, temperature_2m: 2, apparent_temperature: -1, relative_humidity_2m: 72, is_day: 1,
            weather_code: 2, pressure_msl: 1015, wind_speed_10m: 5, wind_direction_10m: 240,
            wind_gusts_10m: 9, precipitation: 0)
        return Forecast(utc_offset_seconds: 0, current: current, hourly: hourly, daily: daily)
    }
}

// MARK: - Виджеты

struct WeatherWidget: Widget {
    let kind = "WeatherWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StaticProvider()) { entry in
            WeatherWidgetView(entry: entry)
        }
        .configurationDisplayName("Погода")
        .description("Текущая погода, почасовой и недельный прогноз для первого города из приложения.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct WeatherDetailWidget: Widget {
    let kind = "WeatherDetailWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectDetailIntent.self, provider: DetailProvider()) { entry in
            DetailWidgetView(entry: entry)
        }
        .configurationDisplayName("Показатель")
        .description("Ощущается, ветер, влажность, давление, УФ, осадки или солнце — по одному или все сразу.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct WeatherWidgetBundle: WidgetBundle {
    var body: some Widget {
        WeatherWidget()
        WeatherDetailWidget()
    }
}
