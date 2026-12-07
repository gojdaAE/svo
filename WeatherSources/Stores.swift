import Foundation
import Combine

@MainActor
final class WeatherStore: ObservableObject {
    @Published var cities: [City] { didSet { save() } }
    @Published var forecasts: [Int: Forecast] = [:]
    @Published var air: [Int: [Int: Double]] = [:]
    @Published var errors: [Int: String] = [:]

    init() {
        if let data = UserDefaults.standard.data(forKey: "cities"),
           let saved = try? JSONDecoder().decode([City].self, from: data), !saved.isEmpty {
            cities = saved
        } else {
            cities = [.ekb]
        }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(cities), forKey: "cities")
    }

    func add(_ city: City) {
        if !cities.contains(where: { $0.id == city.id }) { cities.append(city) }
    }

    @Published var loadedAt: [Int: Date] = [:]
    private var inflight = Set<Int>()

    func load(_ city: City) async {
        guard inflight.insert(city.id).inserted else { return }
        defer { inflight.remove(city.id) }
        do {
            let (data, _) = try await URLSession.shared.data(from: OpenMeteo.forecastURL(city))
            forecasts[city.id] = try JSONDecoder().decode(Forecast.self, from: data)
            SharedStore.saveForecast(data, city: city)  // кэш для виджета
            loadedAt[city.id] = Date()
            errors[city.id] = nil
        } catch {
            errors[city.id] = error.localizedDescription
        }
        await loadAir(city)
    }

    /// Обновляет, только если данным больше десяти минут.
    func refreshIfStale(_ city: City, after seconds: TimeInterval = 600) async {
        if let t = loadedAt[city.id], Date().timeIntervalSince(t) < seconds { return }
        await load(city)
    }

    private func loadAir(_ city: City) async {
        var c = URLComponents(string: "https://air-quality-api.open-meteo.com/v1/air-quality")!
        c.queryItems = [
            .init(name: "latitude", value: String(city.latitude)),
            .init(name: "longitude", value: String(city.longitude)),
            .init(name: "hourly", value: "us_aqi"),
            .init(name: "forecast_days", value: "5"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime")
        ]
        guard let (data, _) = try? await URLSession.shared.data(from: c.url!),
              let r = try? JSONDecoder().decode(AirResponse.self, from: data) else { return }
        var map: [Int: Double] = [:]
        for (i, t) in r.hourly.time.enumerated() {
            if let v = r.hourly.us_aqi[i] { map[t] = v }
        }
        air[city.id] = map
    }

    func search(_ query: String) async -> [City] {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [
            .init(name: "name", value: query),
            .init(name: "count", value: "15"),
            .init(name: "language", value: "ru")
        ]
        guard let (data, _) = try? await URLSession.shared.data(from: c.url!) else { return [] }
        return (try? JSONDecoder().decode(SearchResponse.self, from: data))?.results ?? []
    }
}

// MARK: - Монитор месяца и года

struct DayStat {
    var min: Double?
    var mean: Double?
    var max: Double?
    var precip: Double?
    var norm: Double?

    var hasData: Bool { mean != nil || min != nil || max != nil }

    var deviation: Double? {
        guard let mean, let norm else { return nil }
        return mean - norm
    }
}

struct ArchiveDayHours {
    let temp: [Pt]
    let feels: [Pt]
    var norm: Double?
}

struct MonthTarget: Equatable, Hashable {
    let year: Int
    let month: Int
}

struct ArchiveDayTarget: Identifiable, Equatable, Hashable {
    let year: Int
    let month: Int
    let day: Int
    var id: String { "\(year)-\(month)-\(day)" }
}

struct CityNorms: Codable {
    let temp: [String: Double]
    let monthPrecip: [Int: Double]
}

private struct DailyResponse: Decodable {
    let daily: Daily
    struct Daily: Decodable {
        let time: [String]
        let temperature_2m_max: [Double?]?
        let temperature_2m_min: [Double?]?
        let temperature_2m_mean: [Double?]?
        let precipitation_sum: [Double?]?
    }
}

private struct HourlyDayResponse: Decodable {
    let hourly: Hourly
    struct Hourly: Decodable {
        let time: [Int]
        let temperature_2m: [Double?]?
        let apparent_temperature: [Double?]?
    }
}

private func optAt(_ arr: [Double?]?, _ i: Int) -> Double? {
    guard let arr, arr.indices.contains(i) else { return nil }
    return arr[i]
}

/// Данные для «монитора»: суточные температуры месяца и года, отклонение от нормы и почасовой архив дня.
/// Норма = среднее за 1991–2020 для этого же числа по реанализу (не данные метеостанции).
@MainActor
final class MonitorStore: ObservableObject {
    @Published var months: [String: [DayStat]] = [:]
    @Published var years: [String: [[DayStat]]] = [:]
    @Published var dayHours: [String: ArchiveDayHours] = [:]
    @Published var requestedMonth: [Int: MonthTarget] = [:]
    @Published private(set) var loadingKeys: Set<String> = []

    var loading: Bool { !loadingKeys.isEmpty }

    private var norms: [Int: CityNorms] = [:]
    private var loadedYearsAt: [String: Date] = [:]
    private var yearTasks: [String: Task<Void, Never>] = [:]
    private var normTasks: [Int: Task<CityNorms?, Never>] = [:]

    func key(_ city: City, _ year: Int, _ month: Int) -> String { "\(city.id)-\(year)-\(month)" }
    func yearKey(_ city: City, _ year: Int) -> String { "\(city.id)-\(year)" }
    func dayKey(_ city: City, _ year: Int, _ month: Int, _ day: Int) -> String {
        String(format: "%d-%04d-%02d-%02d", city.id, year, month, day)
    }

    func isLoading(_ city: City, _ year: Int) -> Bool {
        loadingKeys.contains(yearKey(city, year))
    }

    func normValue(city: City, month: Int, day: Int) -> Double? {
        norms[city.id]?.temp[String(format: "%02d-%02d", month, day)]
    }

    func precipNorm(city: City, month: Int) -> Double? {
        norms[city.id]?.monthPrecip[month]
    }

    func yearPrecipNorm(city: City) -> Double? {
        guard let mp = norms[city.id]?.monthPrecip, !mp.isEmpty else { return nil }
        return mp.values.reduce(0, +)
    }

    func load(city: City, year: Int, month: Int, force: Bool = false) async {
        await loadYear(city: city, year: year, force: force)
    }

    /// Загружает сразу весь год, объединяя исторический архив ERA5 и недавний/текущий прогноз без пропусков дней.
    func loadYear(city: City, year: Int, force: Bool = false) async {
        let yk = yearKey(city, year)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let curYear = cal.component(.year, from: Date())

        if !force, let loaded = loadedYearsAt[yk], months[key(city, year, 1)] != nil {
            let ttl: TimeInterval = (year >= curYear) ? 600 : 86400
            if Date().timeIntervalSince(loaded) < ttl, norms[city.id] != nil { return }
        }

        if let existing = yearTasks[yk] {
            await existing.value
            return
        }

        let task = Task { @MainActor in
            loadingKeys.insert(yk)
            defer {
                loadingKeys.remove(yk)
                yearTasks[yk] = nil
            }

            let norm = (await loadNorm(city))?.temp ?? [:]
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.timeZone = TimeZone(identifier: "UTC")
            f.locale = Locale(identifier: "en_US_POSIX")

            let yearStart = cal.date(from: DateComponents(year: year, month: 1, day: 1))!
            let yearEnd = cal.date(from: DateComponents(year: year, month: 12, day: 31))!
            let todayStart = cal.startOfDay(for: Date())
            // Безопасная верхняя граница архива (минус 2 дня в UTC, чтобы API не вернул ошибку диапазона).
            let archiveCutoff = cal.date(byAdding: .day, value: -2, to: todayStart)!
            let recentWindowStart = cal.date(byAdding: .day, value: -60, to: todayStart)!
            let forecastWindowEnd = cal.date(byAdding: .day, value: 16, to: todayStart)!

            let needArchive = yearStart <= archiveCutoff
            let needForecast = yearEnd >= recentWindowStart && yearStart <= forecastWindowEnd

            let archiveURL: URL? = {
                guard needArchive else { return nil }
                let end = min(yearEnd, archiveCutoff)
                var c = URLComponents(string: "https://archive-api.open-meteo.com/v1/archive")!
                c.queryItems = [
                    .init(name: "latitude", value: String(city.latitude)),
                    .init(name: "longitude", value: String(city.longitude)),
                    .init(name: "start_date", value: f.string(from: yearStart)),
                    .init(name: "end_date", value: f.string(from: end)),
                    .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,temperature_2m_mean,precipitation_sum"),
                    .init(name: "timezone", value: "auto")
                ]
                return c.url
            }()

            let forecastURL: URL? = {
                guard needForecast else { return nil }
                var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
                c.queryItems = [
                    .init(name: "latitude", value: String(city.latitude)),
                    .init(name: "longitude", value: String(city.longitude)),
                    .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,temperature_2m_mean,precipitation_sum"),
                    .init(name: "past_days", value: "62"),
                    .init(name: "forecast_days", value: "16"),
                    .init(name: "timezone", value: "auto")
                ]
                return c.url
            }()

            async let archiveResp = Self.fetchDaily(archiveURL)
            async let forecastResp = Self.fetchDaily(forecastURL)
            let (arch, fore) = await (archiveResp, forecastResp)

            var map: [String: DayStat] = [:]
            if let prev = years[yk], prev.count == 12 {
                for m in 1...12 {
                    for (i, st) in prev[m - 1].enumerated() where st.hasData {
                        map[String(format: "%04d-%02d-%02d", year, m, i + 1)] = st
                    }
                }
            }
            let yearPrefix = String(format: "%04d-", year)

            func apply(_ resp: DailyResponse?, preferExisting: Bool) {
                guard let resp else { return }
                for (i, day) in resp.daily.time.enumerated() where day.hasPrefix(yearPrefix) {
                    let lo = optAt(resp.daily.temperature_2m_min, i)
                    let hi = optAt(resp.daily.temperature_2m_max, i)
                    let rawMean = optAt(resp.daily.temperature_2m_mean, i)
                    let mn = rawMean ?? ((lo != nil && hi != nil) ? (lo! + hi!) / 2 : nil)
                    let pr = optAt(resp.daily.precipitation_sum, i)
                    let mdKey = String(day.dropFirst(5))
                    var cur = map[day] ?? DayStat(norm: norm[mdKey])
                    if preferExisting {
                        cur.min = cur.min ?? lo
                        cur.max = cur.max ?? hi
                        cur.mean = cur.mean ?? mn
                        cur.precip = cur.precip ?? pr
                    } else {
                        cur.min = lo ?? cur.min
                        cur.max = hi ?? cur.max
                        cur.mean = mn ?? cur.mean
                        cur.precip = pr ?? cur.precip
                    }
                    if cur.norm == nil { cur.norm = norm[mdKey] }
                    map[day] = cur
                }
            }

            // Сначала берём точный реанализ из архива, а все свежие/отстающие дни дополняем из прогноза.
            apply(arch, preferExisting: false)
            apply(fore, preferExisting: true)

            var allMonths: [[DayStat]] = []
            for m in 1...12 {
                let first = cal.date(from: DateComponents(year: year, month: m, day: 1))!
                let len = cal.range(of: .day, in: .month, for: first)!.count
                var rows = Array(repeating: DayStat(), count: len)
                for d in 1...len {
                    let dateKey = String(format: "%04d-%02d-%02d", year, m, d)
                    let mdKey = String(format: "%02d-%02d", m, d)
                    var st = map[dateKey] ?? DayStat()
                    if st.norm == nil { st.norm = norm[mdKey] }
                    rows[d - 1] = st
                }
                months[key(city, year, m)] = rows
                allMonths.append(rows)
            }
            years[yk] = allMonths

            let archiveOK = !needArchive || arch != nil
            let forecastOK = !needForecast || fore != nil
            if archiveOK && forecastOK {
                loadedYearsAt[yk] = Date()
            }
        }

        yearTasks[yk] = task
        await task.value
    }

    func refreshCity(_ city: City) async {
        let prefix = "\(city.id)-"
        let activeYears = years.keys.compactMap { k -> Int? in
            guard k.hasPrefix(prefix) else { return nil }
            return Int(k.dropFirst(prefix.count))
        }
        for y in activeYears {
            await loadYear(city: city, year: y, force: true)
        }
    }

    /// Почасовая температура и «по ощущениям» за конкретный день из архива или недавнего прогноза.
    func loadDayHours(city: City, year: Int, month: Int, day: Int) async -> ArchiveDayHours? {
        let dk = dayKey(city, year, month, day)
        if let cached = dayHours[dk] { return cached }

        let normMap = (await loadNorm(city))?.temp
        let dayNorm = normMap?[String(format: "%02d-%02d", month, day)]
        let dateStr = String(format: "%04d-%02d-%02d", year, month, day)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        guard let target = cal.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let todayStart = cal.startOfDay(for: Date())
        let archiveCutoff = cal.date(byAdding: .day, value: -3, to: todayStart)!
        let recentCutoff = cal.date(byAdding: .day, value: -60, to: todayStart)!
        let maxForecast = cal.date(byAdding: .day, value: 16, to: todayStart)!
        guard target <= maxForecast else { return nil }

        let pair: (temp: [Pt], feels: [Pt])?
        if target <= archiveCutoff {
            if let p = await Self.fetchHourly(base: "https://archive-api.open-meteo.com/v1/archive", city: city, date: dateStr) {
                pair = p
            } else if target >= recentCutoff {
                pair = await Self.fetchHourly(base: "https://api.open-meteo.com/v1/forecast", city: city, date: dateStr)
            } else {
                pair = nil
            }
        } else {
            if let p = await Self.fetchHourly(base: "https://api.open-meteo.com/v1/forecast", city: city, date: dateStr) {
                pair = p
            } else if target <= todayStart {
                pair = await Self.fetchHourly(base: "https://archive-api.open-meteo.com/v1/archive", city: city, date: dateStr)
            } else {
                pair = nil
            }
        }

        guard let pair else { return nil }
        let result = ArchiveDayHours(temp: pair.temp, feels: pair.feels, norm: dayNorm)
        dayHours[dk] = result
        return result
    }

    nonisolated private static func getData(_ url: URL?) async -> Data? {
        guard let url else { return nil }
        for attempt in 0..<2 {
            var req = URLRequest(url: url)
            req.timeoutInterval = 15
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true {
                return data
            }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 800_000_000) }
        }
        return nil
    }

    nonisolated private static func fetchDaily(_ url: URL?) async -> DailyResponse? {
        guard let data = await getData(url) else { return nil }
        return try? JSONDecoder().decode(DailyResponse.self, from: data)
    }

    nonisolated private static func fetchHourly(base: String, city: City, date: String) async -> (temp: [Pt], feels: [Pt])? {
        var c = URLComponents(string: base)!
        c.queryItems = [
            .init(name: "latitude", value: String(city.latitude)),
            .init(name: "longitude", value: String(city.longitude)),
            .init(name: "start_date", value: date),
            .init(name: "end_date", value: date),
            .init(name: "hourly", value: "temperature_2m,apparent_temperature"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime")
        ]
        guard let data = await getData(c.url),
              let r = try? JSONDecoder().decode(HourlyDayResponse.self, from: data) else { return nil }
        let count = min(24, r.hourly.time.count)
        let temp: [Pt] = (0..<count).compactMap { k in
            guard let v = optAt(r.hourly.temperature_2m, k) else { return nil }
            return Pt(id: k, x: Double(k), y: v)
        }
        guard !temp.isEmpty else { return nil }
        let feels: [Pt] = (0..<count).compactMap { k in
            guard let v = optAt(r.hourly.apparent_temperature, k) else { return nil }
            return Pt(id: k, x: Double(k), y: v)
        }
        return (temp, feels)
    }

    private func loadNorm(_ city: City) async -> CityNorms? {
        if let n = norms[city.id] { return n }
        let cacheKey = "norm2-\(city.id)"
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let n = try? JSONDecoder().decode(CityNorms.self, from: data),
           !n.temp.isEmpty, !n.monthPrecip.isEmpty {
            norms[city.id] = n
            return n
        }
        if let inflight = normTasks[city.id] {
            return await inflight.value
        }
        let task = Task<CityNorms?, Never> { @MainActor in
            defer { normTasks[city.id] = nil }
            var c = URLComponents(string: "https://archive-api.open-meteo.com/v1/archive")!
            c.queryItems = [
                .init(name: "latitude", value: String(city.latitude)),
                .init(name: "longitude", value: String(city.longitude)),
                .init(name: "start_date", value: "1991-01-01"),
                .init(name: "end_date", value: "2020-12-31"),
                .init(name: "daily", value: "temperature_2m_mean,precipitation_sum"),
                .init(name: "timezone", value: "auto")
            ]
            guard let data = await Self.getData(c.url),
                  let r = try? JSONDecoder().decode(DailyResponse.self, from: data) else { return nil }
            var tempSums: [String: (Double, Int)] = [:]
            var ymPrecip: [String: Double] = [:]
            for (i, day) in r.daily.time.enumerated() {
                if let v = optAt(r.daily.temperature_2m_mean, i) {
                    let md = String(day.dropFirst(5))
                    let old = tempSums[md] ?? (0, 0)
                    tempSums[md] = (old.0 + v, old.1 + 1)
                }
                if let p = optAt(r.daily.precipitation_sum, i) {
                    let ym = String(day.prefix(7))
                    ymPrecip[ym, default: 0] += p
                }
            }
            guard !tempSums.isEmpty else { return nil }
            let tempResult = tempSums.mapValues { $0.0 / Double($0.1) }
            var mSums: [Int: (Double, Int)] = [:]
            for (ym, total) in ymPrecip {
                if let m = Int(ym.suffix(2)), (1...12).contains(m) {
                    let old = mSums[m] ?? (0, 0)
                    mSums[m] = (old.0 + total, old.1 + 1)
                }
            }
            let precipResult = mSums.mapValues { $0.0 / Double($0.1) }
            let result = CityNorms(temp: tempResult, monthPrecip: precipResult)
            norms[city.id] = result
            UserDefaults.standard.set(try? JSONEncoder().encode(result), forKey: cacheKey)
            return result
        }
        normTasks[city.id] = task
        return await task.value
    }
}
