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
    var day: Int? = nil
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

struct RecordDay: Codable, Equatable {
    let value: Double
    let year: Int
    let month: Int
    let day: Int

    var target: ArchiveDayTarget {
        ArchiveDayTarget(year: year, month: month, day: day)
    }
}

struct RecordMonth: Codable, Equatable {
    let value: Double
    let year: Int
    let month: Int
}

struct RecordYear: Codable, Equatable {
    let value: Double
    let year: Int
}

struct MonthClimateRecords: Codable, Equatable {
    var minTempDay: RecordDay?
    var maxTempDay: RecordDay?
    var coldestMonth: RecordYear?
    var warmestMonth: RecordYear?
    var maxPrecipDay: RecordDay?
    var wettestMonth: RecordYear?
    var driestMonth: RecordYear?
}

struct AllTimeClimateRecords: Codable, Equatable {
    var startYear: Int
    var endYear: Int
    var minTempDay: RecordDay?
    var maxTempDay: RecordDay?
    var coldestYear: RecordYear?
    var warmestYear: RecordYear?
    var maxPrecipDay: RecordDay?
    var wettestMonth: RecordMonth?
    var driestMonth: RecordMonth?
    var wettestYear: RecordYear?
    var driestYear: RecordYear?
}

/// Итог года для вкладки «Климат»: средняя температура и сумма осадков.
struct YearClimate: Codable, Equatable, Identifiable {
    let year: Int
    let mean: Double?
    let precip: Double?
    /// В году есть почти все дни (текущий год считается неполным).
    let complete: Bool
    var id: Int { year }
}

/// Историческая запись за конкретный день года («Этот день в истории»).
struct HistoricalDayEntry: Codable, Equatable, Identifiable {
    let year: Int
    let min: Double?
    let mean: Double?
    let max: Double?
    let precip: Double?
    var id: Int { year }
}

struct CityClimate: Codable {
    let updatedAt: Date
    let throughDate: String
    let norms: CityNorms
    let monthRecords: [Int: MonthClimateRecords]
    let allTime: AllTimeClimateRecords
    let annual: [YearClimate]?
}

/// Трекер 429-лимитов по хостам, чтобы не тратить время на повторные запросы в заблокированный API.
private actor HostCooldown {
    static let shared = HostCooldown()
    private var until: [String: Date] = [:]

    func isCoolingDown(_ host: String?) -> Bool {
        guard let host, let exp = until[host] else { return false }
        return Date() < exp
    }

    func markRateLimited(_ host: String?, seconds: TimeInterval = 62) {
        guard let host else { return }
        until[host] = Date().addingTimeInterval(seconds)
    }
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
    @Published var requestedYear: [Int: Int] = [:]
    @Published private(set) var loadingKeys: Set<String> = []
    @Published private(set) var climates: [Int: CityClimate] = [:]
    @Published private(set) var loadingClimateCities: Set<Int> = []
    @Published private(set) var historyByMonthDay: [Int: [String: [HistoricalDayEntry]]] = [:]

    var loading: Bool { !loadingKeys.isEmpty }

    private var norms: [Int: CityNorms] = [:]
    private var rawClimateDays: [Int: [String: DayStat]] = [:]
    private var loadedYearsAt: [String: Date] = [:]
    private var yearTasks: [String: Task<Void, Never>] = [:]
    private var climateTasks: [Int: Task<CityClimate?, Never>] = [:]

    func key(_ city: City, _ year: Int, _ month: Int) -> String { "\(city.id)-\(year)-\(month)" }
    func yearKey(_ city: City, _ year: Int) -> String { "\(city.id)-\(year)" }
    func dayKey(_ city: City, _ year: Int, _ month: Int, _ day: Int) -> String {
        String(format: "%d-%04d-%02d-%02d", city.id, year, month, day)
    }

    func isLoading(_ city: City, _ year: Int) -> Bool {
        loadingKeys.contains(yearKey(city, year))
    }

    func isClimateLoading(_ city: City) -> Bool {
        loadingClimateCities.contains(city.id)
    }

    private static func historyCacheURL(_ cityID: Int) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("climate_hist_v2_\(cityID).json")
    }

    private func hydrateHistory(_ cityID: Int) {
        guard historyByMonthDay[cityID] == nil,
              let url = Self.historyCacheURL(cityID),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [HistoricalDayEntry]].self, from: data),
              !decoded.isEmpty else { return }
        historyByMonthDay[cityID] = decoded
    }

    private func hydrateCachedNorms(_ city: City) -> CityNorms? {
        hydrateHistory(city.id)
        if let c = climates[city.id] {
            norms[city.id] = c.norms
            return c.norms
        }
        if let data = UserDefaults.standard.data(forKey: "climate2-\(city.id)"),
           let c = try? JSONDecoder().decode(CityClimate.self, from: data),
           !c.norms.temp.isEmpty, !c.monthRecords.isEmpty {
            climates[city.id] = c
            norms[city.id] = c.norms
            return c.norms
        }
        if let n = norms[city.id] { return n }
        if let data = UserDefaults.standard.data(forKey: "norm2-\(city.id)"),
           let n = try? JSONDecoder().decode(CityNorms.self, from: data),
           !n.temp.isEmpty {
            norms[city.id] = n
            return n
        }
        return nil
    }

    func normValue(city: City, month: Int, day: Int) -> Double? {
        let n = norms[city.id] ?? hydrateCachedNorms(city)
        return n?.temp[String(format: "%02d-%02d", month, day)]
    }

    func precipNorm(city: City, month: Int) -> Double? {
        let n = norms[city.id] ?? hydrateCachedNorms(city)
        return n?.monthPrecip[month]
    }

    func yearPrecipNorm(city: City) -> Double? {
        let n = norms[city.id] ?? hydrateCachedNorms(city)
        guard let mp = n?.monthPrecip, !mp.isEmpty else { return nil }
        return mp.values.reduce(0, +)
    }

    func ensureClimate(_ city: City) {
        Task { _ = await loadClimate(city) }
    }

    func loadClimate(_ city: City, force: Bool = false) async -> CityClimate? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let cutoffDate = cal.date(byAdding: .day, value: -3, to: cal.startOfDay(for: Date()))!
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        let cutoffStr = f.string(from: cutoffDate)

        _ = hydrateCachedNorms(city)
        if !force, let c = climates[city.id],
           (c.throughDate >= cutoffStr || Date().timeIntervalSince(c.updatedAt) < 43200) {
            return c
        }
        if let inflight = climateTasks[city.id] {
            return await inflight.value
        }

        let task = Task<CityClimate?, Never> { @MainActor in
            loadingClimateCities.insert(city.id)
            defer {
                loadingClimateCities.remove(city.id)
                climateTasks[city.id] = nil
            }
            guard let pack = await Self.fetchClimate(city: city, endDate: cutoffStr) else {
                return climates[city.id]
            }
            let built = pack.climate
            climates[city.id] = built
            norms[city.id] = built.norms
            historyByMonthDay[city.id] = pack.history
            rawClimateDays[city.id] = pack.rawDays
            if let encoded = try? JSONEncoder().encode(built) {
                UserDefaults.standard.set(encoded, forKey: "climate2-\(city.id)")
            }
            if let encodedNorm = try? JSONEncoder().encode(built.norms) {
                UserDefaults.standard.set(encodedNorm, forKey: "norm2-\(city.id)")
            }
            if let url = Self.historyCacheURL(city.id),
               let encodedHist = try? JSONEncoder().encode(pack.history) {
                try? encodedHist.write(to: url, options: .atomic)
            }
            applyNormsToLoaded(city: city, tempNorm: built.norms.temp, rawDays: pack.rawDays)
            return built
        }
        climateTasks[city.id] = task
        return await task.value
    }

    private func applyNormsToLoaded(city: City, tempNorm: [String: Double], rawDays: [String: DayStat] = [:]) {
        let prefix = "\(city.id)-"
        let loadedYears = years.keys.compactMap { k -> Int? in
            guard k.hasPrefix(prefix) else { return nil }
            return Int(k.dropFirst(prefix.count))
        }
        for y in loadedYears {
            let yk = yearKey(city, y)
            guard var allMonths = years[yk], allMonths.count == 12 else { continue }
            for m in 1...12 {
                var rows = allMonths[m - 1]
                for d in 1...rows.count {
                    let mdKey = String(format: "%02d-%02d", m, d)
                    let dateKey = String(format: "%04d-%02d-%02d", y, m, d)
                    if !rows[d - 1].hasData, let raw = rawDays[dateKey] {
                        rows[d - 1].min = raw.min
                        rows[d - 1].mean = raw.mean
                        rows[d - 1].max = raw.max
                        if rows[d - 1].precip == nil { rows[d - 1].precip = raw.precip }
                    }
                    if rows[d - 1].norm == nil {
                        rows[d - 1].norm = tempNorm[mdKey]
                    }
                }
                allMonths[m - 1] = rows
                months[key(city, y, m)] = rows
            }
            years[yk] = allMonths
        }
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

        let cachedNorm = hydrateCachedNorms(city)
        ensureClimate(city)

        if !force, let loaded = loadedYearsAt[yk], months[key(city, year, 1)] != nil {
            let ttl: TimeInterval = (year >= curYear) ? 600 : 86400
            if Date().timeIntervalSince(loaded) < ttl, cachedNorm != nil { return }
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

            let norm = hydrateCachedNorms(city)?.temp ?? [:]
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

            let yearPrefix = String(format: "%04d-", year)
            var map: [String: DayStat] = [:]
            if let prev = years[yk], prev.count == 12 {
                for m in 1...12 {
                    for (i, st) in prev[m - 1].enumerated() where st.hasData {
                        map[String(format: "%04d-%02d-%02d", year, m, i + 1)] = st
                    }
                }
            }
            var seedCount = 0
            var maxSeedDate = ""
            if let raw = rawClimateDays[city.id] {
                for (dk, st) in raw where dk.hasPrefix(yearPrefix) && st.hasData {
                    if map[dk] == nil {
                        var seeded = st
                        let mdKey = String(dk.dropFirst(5))
                        if seeded.norm == nil { seeded.norm = norm[mdKey] }
                        map[dk] = seeded
                    }
                    seedCount += 1
                    if dk > maxSeedDate { maxSeedDate = dk }
                }
            }

            let archStart = f.string(from: yearStart)
            let archEnd = f.string(from: min(yearEnd, archiveCutoff))
            let hasFullSeed = yearStart <= archiveCutoff
                && seedCount >= (year < curYear ? 355 : 0)
                && maxSeedDate >= archEnd
            let needArchive = yearStart <= archiveCutoff && !hasFullSeed
            let needForecast = yearEnd >= recentWindowStart && yearStart <= forecastWindowEnd

            let archiveURL: URL? = {
                guard needArchive else { return nil }
                var c = URLComponents(string: "https://archive-api.open-meteo.com/v1/archive")!
                c.queryItems = [
                    .init(name: "latitude", value: String(city.latitude)),
                    .init(name: "longitude", value: String(city.longitude)),
                    .init(name: "start_date", value: archStart),
                    .init(name: "end_date", value: archEnd),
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

            async let archiveResp = Self.fetchHistorical(city: city, year: year, primary: archiveURL, start: archStart, end: archEnd)
            async let forecastResp = Self.fetchDaily(forecastURL)
            let (arch, fore) = await (archiveResp, forecastResp)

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

            let hasAnyData = allMonths.contains { $0.contains { $0.hasData } }
            let archiveOK = !needArchive || arch != nil
            let forecastOK = !needForecast || fore != nil
            if hasAnyData && archiveOK && forecastOK {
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
        if climates[city.id] == nil {
            async let climateLoad = loadClimate(city, force: true)
            for y in activeYears {
                await loadYear(city: city, year: y, force: true)
            }
            _ = await climateLoad
        } else {
            for y in activeYears {
                await loadYear(city: city, year: y, force: true)
            }
        }
    }

    /// Почасовая температура и «по ощущениям» за конкретный день из архива или недавнего прогноза.
    func loadDayHours(city: City, year: Int, month: Int, day: Int) async -> ArchiveDayHours? {
        let dk = dayKey(city, year, month, day)
        if let cached = dayHours[dk] { return cached }

        let normMap = hydrateCachedNorms(city)?.temp
        if climates[city.id] == nil { ensureClimate(city) }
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
            } else if year >= 2022, let p = await Self.fetchHourly(base: "https://historical-forecast-api.open-meteo.com/v1/forecast", city: city, date: dateStr) {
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

    func monthRecords(city: City, month: Int) -> (records: MonthClimateRecords, startYear: Int, endYear: Int)? {
        guard let climate = climates[city.id], var rec = climate.monthRecords[month] else { return nil }
        let today = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let todayY = today.year ?? 2026
        let todayM = today.month ?? 1
        let todayD = today.day ?? 1
        let todayYMD = todayY * 10000 + todayM * 100 + todayD
        let thru = Self.parseYMD(climate.throughDate)
        let thruYMD = thru.map { $0.year * 10000 + $0.month * 100 + $0.day } ?? 0
        let thruYear = thru?.year ?? climate.allTime.endYear
        var endYear = climate.allTime.endYear

        if todayY >= thruYear {
            for y in thruYear...todayY {
                guard let allMonths = years[yearKey(city, y)], allMonths.count == 12 else { continue }
                let days = allMonths[month - 1]
                var tempSum = 0.0
                var tempCount = 0
                var precipSum = 0.0
                var precipCount = 0
                for (idx, st) in days.enumerated() {
                    let d = idx + 1
                    let ymd = y * 10000 + month * 100 + d
                    guard ymd <= todayYMD else { continue }
                    if st.hasData { endYear = max(endYear, y) }
                    if let mn = st.mean { tempSum += mn; tempCount += 1 }
                    if let pr = st.precip { precipSum += pr; precipCount += 1 }
                    if ymd > thruYMD {
                        if let lo = st.min ?? st.mean,
                           rec.minTempDay == nil || lo < rec.minTempDay!.value {
                            rec.minTempDay = RecordDay(value: lo, year: y, month: month, day: d)
                        }
                        if let hi = st.max ?? st.mean,
                           rec.maxTempDay == nil || hi > rec.maxTempDay!.value {
                            rec.maxTempDay = RecordDay(value: hi, year: y, month: month, day: d)
                        }
                        if let pr = st.precip,
                           rec.maxPrecipDay == nil || pr > rec.maxPrecipDay!.value {
                            rec.maxPrecipDay = RecordDay(value: pr, year: y, month: month, day: d)
                        }
                    }
                }
                if precipCount > 0, rec.wettestMonth == nil || precipSum > rec.wettestMonth!.value {
                    rec.wettestMonth = RecordYear(value: precipSum, year: y)
                }
                let isCompleteMonth = (y * 100 + month) < (todayY * 100 + todayM)
                let expectedDays = Self.daysInMonth(year: y, month: month)
                if isCompleteMonth {
                    if tempCount >= expectedDays {
                        let mMean = tempSum / Double(tempCount)
                        if rec.coldestMonth == nil || mMean < rec.coldestMonth!.value {
                            rec.coldestMonth = RecordYear(value: mMean, year: y)
                        }
                        if rec.warmestMonth == nil || mMean > rec.warmestMonth!.value {
                            rec.warmestMonth = RecordYear(value: mMean, year: y)
                        }
                    }
                    if precipCount >= expectedDays,
                       rec.driestMonth == nil || precipSum < rec.driestMonth!.value {
                        rec.driestMonth = RecordYear(value: precipSum, year: y)
                    }
                }
            }
        }
        return (rec, climate.allTime.startYear, max(endYear, todayY))
    }

    func allTimeRecords(city: City) -> AllTimeClimateRecords? {
        guard let climate = climates[city.id] else { return nil }
        var rec = climate.allTime
        let today = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let todayY = today.year ?? 2026
        let todayM = today.month ?? 1
        let todayD = today.day ?? 1
        let todayYMD = todayY * 10000 + todayM * 100 + todayD
        let thru = Self.parseYMD(climate.throughDate)
        let thruYMD = thru.map { $0.year * 10000 + $0.month * 100 + $0.day } ?? 0
        let thruYear = thru?.year ?? rec.endYear

        if todayY >= thruYear {
            for y in thruYear...todayY {
                guard let allMonths = years[yearKey(city, y)], allMonths.count == 12 else { continue }
                var yearPrecip = 0.0
                var yearPrecipDays = 0
                for m in 1...12 {
                    let days = allMonths[m - 1]
                    var monthPrecip = 0.0
                    var monthPrecipDays = 0
                    for (idx, st) in days.enumerated() {
                        let d = idx + 1
                        let ymd = y * 10000 + m * 100 + d
                        guard ymd <= todayYMD else { continue }
                        if st.hasData { rec.endYear = max(rec.endYear, y) }
                        if let pr = st.precip {
                            monthPrecip += pr
                            monthPrecipDays += 1
                            yearPrecip += pr
                            yearPrecipDays += 1
                        }
                        if ymd > thruYMD {
                            if let lo = st.min ?? st.mean,
                               rec.minTempDay == nil || lo < rec.minTempDay!.value {
                                rec.minTempDay = RecordDay(value: lo, year: y, month: m, day: d)
                            }
                            if let hi = st.max ?? st.mean,
                               rec.maxTempDay == nil || hi > rec.maxTempDay!.value {
                                rec.maxTempDay = RecordDay(value: hi, year: y, month: m, day: d)
                            }
                            if let pr = st.precip,
                               rec.maxPrecipDay == nil || pr > rec.maxPrecipDay!.value {
                                rec.maxPrecipDay = RecordDay(value: pr, year: y, month: m, day: d)
                            }
                        }
                    }
                    if monthPrecipDays > 0,
                       rec.wettestMonth == nil || monthPrecip > rec.wettestMonth!.value {
                        rec.wettestMonth = RecordMonth(value: monthPrecip, year: y, month: m)
                    }
                    let isCompleteMonth = (y * 100 + m) < (todayY * 100 + todayM)
                    if isCompleteMonth && monthPrecipDays >= Self.daysInMonth(year: y, month: m),
                       rec.driestMonth == nil || monthPrecip < rec.driestMonth!.value {
                        rec.driestMonth = RecordMonth(value: monthPrecip, year: y, month: m)
                    }
                }
                if yearPrecipDays > 0,
                   rec.wettestYear == nil || yearPrecip > rec.wettestYear!.value {
                    rec.wettestYear = RecordYear(value: yearPrecip, year: y)
                }
            }
        }
        rec.endYear = max(rec.endYear, todayY)
        return rec
    }

    nonisolated private static func getData(_ url: URL?, timeout: TimeInterval = 15) async -> Data? {
        guard let url else { return nil }
        let host = url.host
        if await HostCooldown.shared.isCoolingDown(host) { return nil }
        for attempt in 0..<2 {
            var req = URLRequest(url: url)
            req.timeoutInterval = timeout
            if let (data, resp) = try? await URLSession.shared.data(for: req) {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
                if (200..<300).contains(code) {
                    return data
                }
                if code == 429 {
                    await HostCooldown.shared.markRateLimited(host)
                    return nil
                }
                if (400..<500).contains(code) {
                    return nil
                }
            }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 700_000_000) }
        }
        return nil
    }

    nonisolated private static func fetchDaily(_ url: URL?, timeout: TimeInterval = 15) async -> DailyResponse? {
        guard let data = await getData(url, timeout: timeout) else { return nil }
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

    // MARK: Запасные источники данных

    nonisolated private static func utcDay(offset: Int) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let d = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: Date()))!
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: d)
    }

    /// Последние 14 суток из прогнозного API: другой лимит, чем у архива, и свежие данные.
    nonisolated private static func fetchRecent(city: City) async -> DailyResponse? {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(city.latitude)),
            .init(name: "longitude", value: String(city.longitude)),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,temperature_2m_mean,precipitation_sum"),
            .init(name: "past_days", value: "14"),
            .init(name: "forecast_days", value: "1"),
            .init(name: "timezone", value: "auto")
        ]
        return await fetchDaily(c.url)
    }

    /// NASA POWER (MERRA-2): сутки с 1981 года для любой точки, без минутных лимитов Open-Meteo.
    nonisolated private static func fetchNasa(city: City, start: String, end: String) async -> DailyResponse? {
        var c = URLComponents(string: "https://power.larc.nasa.gov/api/temporal/daily/point")!
        c.queryItems = [
            .init(name: "parameters", value: "T2M,T2M_MAX,T2M_MIN,PRECTOTCORR"),
            .init(name: "community", value: "RE"),
            .init(name: "longitude", value: String(city.longitude)),
            .init(name: "latitude", value: String(city.latitude)),
            .init(name: "start", value: start),
            .init(name: "end", value: end),
            .init(name: "format", value: "JSON")
        ]
        guard let data = await getData(c.url, timeout: 40),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let props = root["properties"] as? [String: Any],
              let param = props["parameter"] as? [String: Any],
              let t2m = param["T2M"] as? [String: Double] else { return nil }
        let tMax = (param["T2M_MAX"] as? [String: Double]) ?? [:]
        let tMin = (param["T2M_MIN"] as? [String: Double]) ?? [:]
        let prec = (param["PRECTOTCORR"] as? [String: Double]) ?? [:]

        func clean(_ v: Double?) -> Double? {
            guard let v, v > -900 else { return nil }
            return v
        }

        var time: [String] = []
        var hiList: [Double?] = []
        var loList: [Double?] = []
        var meanList: [Double?] = []
        var precList: [Double?] = []
        for key in t2m.keys.sorted() where key.count == 8 {
            let lo = clean(tMin[key])
            let hi = clean(tMax[key])
            let mean = clean(t2m[key])
            let pr = clean(prec[key])
            if lo == nil && hi == nil && mean == nil && pr == nil { continue }
            time.append(String(key.prefix(4)) + "-" + String(key.dropFirst(4).prefix(2)) + "-" + String(key.suffix(2)))
            loList.append(lo)
            hiList.append(hi)
            meanList.append(mean)
            precList.append(pr)
        }
        guard !time.isEmpty else { return nil }
        return DailyResponse(daily: DailyResponse.Daily(time: time,
                                                        temperature_2m_max: hiList,
                                                        temperature_2m_min: loList,
                                                        temperature_2m_mean: meanList,
                                                        precipitation_sum: precList))
    }

    /// Климатическая модель Open-Meteo (EC-Earth3P-HR): запас для периода до 1981 года.
    nonisolated private static func fetchClimateModel(city: City, start: String, end: String) async -> DailyResponse? {
        var c = URLComponents(string: "https://climate-api.open-meteo.com/v1/climate")!
        c.queryItems = [
            .init(name: "latitude", value: String(city.latitude)),
            .init(name: "longitude", value: String(city.longitude)),
            .init(name: "start_date", value: start),
            .init(name: "end_date", value: end),
            .init(name: "models", value: "EC_Earth3P_HR"),
            .init(name: "daily", value: "temperature_2m_mean,temperature_2m_max,temperature_2m_min,precipitation_sum")
        ]
        return await fetchDaily(c.url, timeout: 30)
    }

    /// Архив за год: если основной сервер отвечает ошибкой (лимит), берём запасные источники.
    nonisolated private static func fetchHistorical(city: City, year: Int, primary: URL?, start: String, end: String) async -> DailyResponse? {
        guard primary != nil else { return nil }
        if let r = await fetchDaily(primary, timeout: 16) { return r }
        if year >= 2022 {
            var c = URLComponents(string: "https://historical-forecast-api.open-meteo.com/v1/forecast")!
            c.queryItems = [
                .init(name: "latitude", value: String(city.latitude)),
                .init(name: "longitude", value: String(city.longitude)),
                .init(name: "start_date", value: start),
                .init(name: "end_date", value: end),
                .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,temperature_2m_mean,precipitation_sum"),
                .init(name: "timezone", value: "auto")
            ]
            if let r = await fetchDaily(c.url, timeout: 16) { return r }
        }
        if year >= 1981 {
            if let r = await fetchNasa(city: city,
                                       start: start.replacingOccurrences(of: "-", with: ""),
                                       end: end.replacingOccurrences(of: "-", with: "")) { return r }
        }
        return await fetchClimateModel(city: city, start: start, end: end)
    }

    /// Склеивает источники по датам: более поздний в списке перекрывает более ранний.
    nonisolated private static func mergeDaily(_ sources: [DailyResponse?]) -> DailyResponse? {
        var map: [String: (lo: Double?, mean: Double?, hi: Double?, pr: Double?)] = [:]
        for case let src? in sources {
            for (i, day) in src.daily.time.enumerated() {
                var cur: (lo: Double?, mean: Double?, hi: Double?, pr: Double?) = map[day] ?? (lo: nil, mean: nil, hi: nil, pr: nil)
                let lo = optAt(src.daily.temperature_2m_min, i)
                let hi = optAt(src.daily.temperature_2m_max, i)
                if let lo { cur.lo = lo }
                if let hi { cur.hi = hi }
                if let m = optAt(src.daily.temperature_2m_mean, i) {
                    cur.mean = m
                } else if cur.mean == nil, let lo, let hi {
                    cur.mean = (lo + hi) / 2
                }
                if let pr = optAt(src.daily.precipitation_sum, i) { cur.pr = pr }
                map[day] = cur
            }
        }
        guard !map.isEmpty else { return nil }
        let days = map.keys.sorted()
        let hiList: [Double?] = days.map { map[$0]?.hi }
        let loList: [Double?] = days.map { map[$0]?.lo }
        let meanList: [Double?] = days.map { map[$0]?.mean }
        let prList: [Double?] = days.map { map[$0]?.pr }
        return DailyResponse(daily: DailyResponse.Daily(time: days,
                                                        temperature_2m_max: hiList,
                                                        temperature_2m_min: loList,
                                                        temperature_2m_mean: meanList,
                                                        precipitation_sum: prList))
    }

    nonisolated private static func parseYMD(_ s: String) -> (year: Int, month: Int, day: Int)? {
        let u = Array(s.utf8)
        guard u.count >= 10, u[4] == 45, u[7] == 45 else { return nil }
        func digit(_ i: Int) -> Int? {
            let v = Int(u[i]) - 48
            return (0...9).contains(v) ? v : nil
        }
        guard let y1 = digit(0), let y2 = digit(1), let y3 = digit(2), let y4 = digit(3),
              let m1 = digit(5), let m2 = digit(6),
              let d1 = digit(8), let d2 = digit(9) else { return nil }
        let y = y1 * 1000 + y2 * 100 + y3 * 10 + y4
        let m = m1 * 10 + m2
        let d = d1 * 10 + d2
        guard (1...12).contains(m), (1...31).contains(d) else { return nil }
        return (y, m, d)
    }

    nonisolated private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2:
            let leap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            return leap ? 29 : 28
        default: return 30
        }
    }

    nonisolated private static func daysInYear(_ year: Int) -> Int {
        ((year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)) ? 366 : 365
    }

    private struct ClimatePackage {
        let climate: CityClimate
        let history: [String: [HistoricalDayEntry]]
        let rawDays: [String: DayStat]
    }

    nonisolated private static func fetchClimate(city: City, endDate: String) async -> ClimatePackage? {
        var c = URLComponents(string: "https://archive-api.open-meteo.com/v1/archive")!
        c.queryItems = [
            .init(name: "latitude", value: String(city.latitude)),
            .init(name: "longitude", value: String(city.longitude)),
            .init(name: "start_date", value: "1950-01-01"),
            .init(name: "end_date", value: endDate),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,temperature_2m_mean,precipitation_sum"),
            .init(name: "timezone", value: "auto")
        ]
        // Основной архив Open-Meteo упирается в минутный лимит (429) после первого же города.
        // Тогда берём NASA POWER (1981+), климатическую модель (1950–1980) и свежие дни из прогноза.
        async let recentTask = fetchRecent(city: city)
        let archive = await fetchDaily(c.url, timeout: 35)
        let recent = await recentTask
        var sources: [DailyResponse?] = []
        if let archive {
            sources = [archive, recent]
        } else {
            async let nasaTask = fetchNasa(city: city, start: "19810101", end: endDate.replacingOccurrences(of: "-", with: ""))
            async let modelTask = fetchClimateModel(city: city, start: "1950-01-01", end: "1980-12-31")
            let nasa = await nasaTask
            let model = await modelTask
            sources = [model, nasa, recent]
        }
        guard let merged = mergeDaily(sources) else { return nil }
        return buildClimate(from: merged, endDate: utcDay(offset: 0))
    }

    nonisolated private static func buildClimate(from r: DailyResponse, endDate: String) -> ClimatePackage? {
        var normTempSums: [String: (Double, Int)] = [:]
        var normMonthPrecip: [Int: Double] = [:]

        var monthBuckets: [Int: (tempSum: Double, tempCount: Int, precipSum: Double, precipCount: Int)] = [:]
        var yearBuckets: [Int: (tempSum: Double, tempCount: Int, precipSum: Double, precipCount: Int)] = [:]
        var historyMap: [String: [HistoricalDayEntry]] = [:]
        var rawDays: [String: DayStat] = [:]

        var monthRecords: [Int: MonthClimateRecords] = [:]
        var allMinTemp: RecordDay?
        var allMaxTemp: RecordDay?
        var allMaxPrecip: RecordDay?
        var startYear = Int.max
        var endYear = 0
        var lastDate = endDate

        for (i, dayStr) in r.daily.time.enumerated() {
            guard dayStr <= endDate, let ymd = parseYMD(dayStr) else { continue }
            let y = ymd.year, m = ymd.month, d = ymd.day
            let lo = optAt(r.daily.temperature_2m_min, i)
            let hi = optAt(r.daily.temperature_2m_max, i)
            let rawMean = optAt(r.daily.temperature_2m_mean, i)
            let mn = rawMean ?? ((lo != nil && hi != nil) ? (lo! + hi!) / 2 : nil)
            let pr = optAt(r.daily.precipitation_sum, i)

            if lo != nil || hi != nil || mn != nil || pr != nil {
                startYear = min(startYear, y)
                endYear = max(endYear, y)
                lastDate = dayStr
            }

            let mdKey = String(format: "%02d-%02d", m, d)
            let ymKey = y * 100 + m
            if lo != nil || hi != nil || mn != nil || pr != nil {
                rawDays[dayStr] = DayStat(min: lo, mean: mn, max: hi, precip: pr, norm: nil)
                historyMap[mdKey, default: []].append(HistoricalDayEntry(year: y, min: lo, mean: mn, max: hi, precip: pr))
            }
            var mr = monthRecords[m] ?? MonthClimateRecords()

            if let dayLow = lo ?? mn {
                if mr.minTempDay == nil || dayLow < mr.minTempDay!.value {
                    mr.minTempDay = RecordDay(value: dayLow, year: y, month: m, day: d)
                }
                if allMinTemp == nil || dayLow < allMinTemp!.value {
                    allMinTemp = RecordDay(value: dayLow, year: y, month: m, day: d)
                }
            }
            if let dayHigh = hi ?? mn {
                if mr.maxTempDay == nil || dayHigh > mr.maxTempDay!.value {
                    mr.maxTempDay = RecordDay(value: dayHigh, year: y, month: m, day: d)
                }
                if allMaxTemp == nil || dayHigh > allMaxTemp!.value {
                    allMaxTemp = RecordDay(value: dayHigh, year: y, month: m, day: d)
                }
            }
            if let pr {
                if mr.maxPrecipDay == nil || pr > mr.maxPrecipDay!.value {
                    mr.maxPrecipDay = RecordDay(value: pr, year: y, month: m, day: d)
                }
                if allMaxPrecip == nil || pr > allMaxPrecip!.value {
                    allMaxPrecip = RecordDay(value: pr, year: y, month: m, day: d)
                }
                var mb = monthBuckets[ymKey] ?? (0, 0, 0, 0)
                mb.precipSum += pr
                mb.precipCount += 1
                monthBuckets[ymKey] = mb

                var yb = yearBuckets[y] ?? (0, 0, 0, 0)
                yb.precipSum += pr
                yb.precipCount += 1
                yearBuckets[y] = yb

                if (1991...2020).contains(y) {
                    normMonthPrecip[ymKey, default: 0] += pr
                }
            }
            if let mn {
                var mb = monthBuckets[ymKey] ?? (0, 0, 0, 0)
                mb.tempSum += mn
                mb.tempCount += 1
                monthBuckets[ymKey] = mb

                var yb = yearBuckets[y] ?? (0, 0, 0, 0)
                yb.tempSum += mn
                yb.tempCount += 1
                yearBuckets[y] = yb

                if (1991...2020).contains(y) {
                    let old = normTempSums[mdKey] ?? (0, 0)
                    normTempSums[mdKey] = (old.0 + mn, old.1 + 1)
                }
            }
            monthRecords[m] = mr
        }

        guard !normTempSums.isEmpty, endYear >= 1950 else { return nil }

        let tempNormResult = normTempSums.mapValues { $0.0 / Double($0.1) }
        var mNormSums: [Int: (Double, Int)] = [:]
        for (ym, total) in normMonthPrecip {
            let m = ym % 100
            if (1...12).contains(m) {
                let old = mNormSums[m] ?? (0, 0)
                mNormSums[m] = (old.0 + total, old.1 + 1)
            }
        }
        let precipNormResult = mNormSums.mapValues { $0.0 / Double($0.1) }

        var allWettestMonth: RecordMonth?
        var allDriestMonth: RecordMonth?
        for (ym, b) in monthBuckets {
            let y = ym / 100
            let m = ym % 100
            let expected = daysInMonth(year: y, month: m)
            var mr = monthRecords[m] ?? MonthClimateRecords()

            if b.tempCount >= expected {
                let mMean = b.tempSum / Double(b.tempCount)
                if mr.coldestMonth == nil || mMean < mr.coldestMonth!.value {
                    mr.coldestMonth = RecordYear(value: mMean, year: y)
                }
                if mr.warmestMonth == nil || mMean > mr.warmestMonth!.value {
                    mr.warmestMonth = RecordYear(value: mMean, year: y)
                }
            }
            if b.precipCount > 0 {
                if mr.wettestMonth == nil || b.precipSum > mr.wettestMonth!.value {
                    mr.wettestMonth = RecordYear(value: b.precipSum, year: y)
                }
                if allWettestMonth == nil || b.precipSum > allWettestMonth!.value {
                    allWettestMonth = RecordMonth(value: b.precipSum, year: y, month: m)
                }
                if b.precipCount >= expected {
                    if mr.driestMonth == nil || b.precipSum < mr.driestMonth!.value {
                        mr.driestMonth = RecordYear(value: b.precipSum, year: y)
                    }
                    if allDriestMonth == nil || b.precipSum < allDriestMonth!.value {
                        allDriestMonth = RecordMonth(value: b.precipSum, year: y, month: m)
                    }
                }
            }
            monthRecords[m] = mr
        }

        var coldestYear: RecordYear?
        var warmestYear: RecordYear?
        var wettestYear: RecordYear?
        var driestYear: RecordYear?
        for (y, b) in yearBuckets {
            let expected = daysInYear(y)
            if b.tempCount >= expected {
                let yMean = b.tempSum / Double(b.tempCount)
                if coldestYear == nil || yMean < coldestYear!.value {
                    coldestYear = RecordYear(value: yMean, year: y)
                }
                if warmestYear == nil || yMean > warmestYear!.value {
                    warmestYear = RecordYear(value: yMean, year: y)
                }
            }
            if b.precipCount > 0 {
                if wettestYear == nil || b.precipSum > wettestYear!.value {
                    wettestYear = RecordYear(value: b.precipSum, year: y)
                }
                if b.precipCount >= expected {
                    if driestYear == nil || b.precipSum < driestYear!.value {
                        driestYear = RecordYear(value: b.precipSum, year: y)
                    }
                }
            }
        }

        let allTime = AllTimeClimateRecords(
            startYear: min(startYear, endYear),
            endYear: endYear,
            minTempDay: allMinTemp,
            maxTempDay: allMaxTemp,
            coldestYear: coldestYear,
            warmestYear: warmestYear,
            maxPrecipDay: allMaxPrecip,
            wettestMonth: allWettestMonth,
            driestMonth: allDriestMonth,
            wettestYear: wettestYear,
            driestYear: driestYear
        )
        let annual: [YearClimate] = yearBuckets.keys.sorted().map { y in
            let b = yearBuckets[y]!
            let mean: Double? = b.tempCount > 0 ? b.tempSum / Double(b.tempCount) : nil
            let precip: Double? = b.precipCount > 0 ? b.precipSum : nil
            return YearClimate(year: y, mean: mean, precip: precip, complete: b.tempCount >= daysInYear(y) - 5)
        }
        let sortedHistory = historyMap.mapValues { $0.sorted { $0.year > $1.year } }
        let climate = CityClimate(
            updatedAt: Date(),
            throughDate: lastDate,
            norms: CityNorms(temp: tempNormResult, monthPrecip: precipNormResult),
            monthRecords: monthRecords,
            allTime: allTime,
            annual: annual
        )
        return ClimatePackage(climate: climate, history: sortedHistory, rawDays: rawDays)
    }
}
