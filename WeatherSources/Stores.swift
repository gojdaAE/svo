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

// MARK: - Монитор месяца

struct DayStat {
    var min: Double?
    var mean: Double?
    var max: Double?
    var precip: Double?
    var norm: Double?

    var deviation: Double? {
        guard let mean, let norm else { return nil }
        return mean - norm
    }
}

private struct DailyResponse: Decodable {
    let daily: Daily
    struct Daily: Decodable {
        let time: [String]
        let temperature_2m_max: [Double?]?
        let temperature_2m_min: [Double?]?
        let temperature_2m_mean: [Double?]
        let precipitation_sum: [Double?]?
    }
}

/// Данные для «монитора»: суточные температуры месяца и отклонение от нормы.
/// Норма = среднее за 1991–2020 для этого же числа по реанализу (не данные метеостанции).
@MainActor
final class MonitorStore: ObservableObject {
    @Published var months: [String: [DayStat]] = [:]
    @Published var loading = false
    private var norms: [Int: [String: Double]] = [:]

    func key(_ city: City, _ year: Int, _ month: Int) -> String { "\(city.id)-\(year)-\(month)" }

    func load(city: City, year: Int, month: Int) async {
        let k = key(city, year, month)
        loading = true
        defer { loading = false }
        // Норма необязательна: если её не удалось получить, всё равно показываем температуры.
        let norm = await loadNorm(city) ?? [:]

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let first = cal.date(from: DateComponents(year: year, month: month, day: 1))!
        let length = cal.range(of: .day, in: .month, for: first)!.count
        let comps = cal.dateComponents([.year, .month], from: Date())
        let monthEnd = cal.date(byAdding: .day, value: length - 1, to: first)!
        // Архив отстаёт на несколько дней, поэтому недавние месяцы берём из прогнозного API
        // (92 дня назад и 16 дней вперёд) — так в календаре нет пустых дней.
        let useForecast = monthEnd >= (cal.date(byAdding: .day, value: -85, to: Date()) ?? Date())
            && first <= (cal.date(byAdding: .day, value: 15, to: Date()) ?? Date())

        var rows = Array(repeating: DayStat(), count: length)
        let url: URL?
        if useForecast {
            var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
            c.queryItems = [
                .init(name: "latitude", value: String(city.latitude)),
                .init(name: "longitude", value: String(city.longitude)),
                .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,temperature_2m_mean,precipitation_sum"),
                .init(name: "past_days", value: "92"),
                .init(name: "forecast_days", value: "16"),
                .init(name: "timezone", value: "auto")
            ]
            url = c.url
        } else {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.timeZone = TimeZone(identifier: "UTC")
            f.locale = Locale(identifier: "en_US_POSIX")
            let last = cal.date(byAdding: .day, value: length - 1, to: first)!
            let yesterday = cal.date(byAdding: .day, value: -1, to: Date())!
            let end = min(last, yesterday)
            guard end >= first else { months[k] = rows; return }
            var c = URLComponents(string: "https://archive-api.open-meteo.com/v1/archive")!
            c.queryItems = [
                .init(name: "latitude", value: String(city.latitude)),
                .init(name: "longitude", value: String(city.longitude)),
                .init(name: "start_date", value: f.string(from: first)),
                .init(name: "end_date", value: f.string(from: end)),
                .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,temperature_2m_mean,precipitation_sum"),
                .init(name: "timezone", value: "auto")
            ]
            url = c.url
        }
        guard let url, let (data, _) = try? await URLSession.shared.data(from: url),
              let r = try? JSONDecoder().decode(DailyResponse.self, from: data) else {
            // Не оставляем «вечную» загрузку: пустой месяц, повторится при следующем открытии.
            if months[k] == nil { months[k] = rows }
            return
        }

        let prefix = String(format: "%04d-%02d-", year, month)
        for (i, day) in r.daily.time.enumerated() where day.hasPrefix(prefix) {
            guard let d = Int(day.suffix(2)), d >= 1, d <= length else { continue }
            rows[d - 1] = DayStat(
                min: r.daily.temperature_2m_min?[i],
                mean: r.daily.temperature_2m_mean[i],
                max: r.daily.temperature_2m_max?[i],
                precip: r.daily.precipitation_sum?[i],
                norm: norm[String(day.dropFirst(5))])
        }
        months[k] = rows
    }

    private func loadNorm(_ city: City) async -> [String: Double]? {
        if let n = norms[city.id] { return n }
        let cacheKey = "norm-\(city.id)"
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let n = try? JSONDecoder().decode([String: Double].self, from: data) {
            norms[city.id] = n
            return n
        }
        var c = URLComponents(string: "https://archive-api.open-meteo.com/v1/archive")!
        c.queryItems = [
            .init(name: "latitude", value: String(city.latitude)),
            .init(name: "longitude", value: String(city.longitude)),
            .init(name: "start_date", value: "1991-01-01"),
            .init(name: "end_date", value: "2020-12-31"),
            .init(name: "daily", value: "temperature_2m_mean"),
            .init(name: "timezone", value: "auto")
        ]
        guard let (data, _) = try? await URLSession.shared.data(from: c.url!),
              let r = try? JSONDecoder().decode(DailyResponse.self, from: data) else { return nil }
        var sums: [String: (Double, Int)] = [:]
        for (i, day) in r.daily.time.enumerated() {
            guard let v = r.daily.temperature_2m_mean[i] else { continue }
            let k = String(day.dropFirst(5))
            let old = sums[k] ?? (0, 0)
            sums[k] = (old.0 + v, old.1 + 1)
        }
        let result = sums.mapValues { $0.0 / Double($0.1) }
        norms[city.id] = result
        UserDefaults.standard.set(try? JSONEncoder().encode(result), forKey: cacheKey)
        return result
    }
}
