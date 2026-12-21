import Foundation

// Этот файл входит в оба таргета: приложение и виджет.

enum OpenMeteo {
    /// Прогноз на 10 дней: текущая погода, по часам и по дням.
    static func forecastURL(_ city: City) -> URL {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(city.latitude)),
            .init(name: "longitude", value: String(city.longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,is_day,weather_code,pressure_msl,wind_speed_10m,wind_direction_10m,wind_gusts_10m,precipitation"),
            .init(name: "hourly", value: "temperature_2m,apparent_temperature,weather_code,is_day,precipitation,snowfall,wind_speed_10m,wind_gusts_10m,relative_humidity_2m,pressure_msl,uv_index"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,precipitation_sum,snowfall_sum"),
            .init(name: "forecast_days", value: "10"),
            .init(name: "wind_speed_unit", value: "ms"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime")
        ]
        return c.url!
    }

    /// Поиск города по названию (используется виджетом, когда город введён текстом).
    static func geocodeURL(_ name: String, count: Int = 1) -> URL {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [
            .init(name: "name", value: name),
            .init(name: "count", value: String(count)),
            .init(name: "language", value: "ru")
        ]
        return c.url!
    }
}

/// Общее хранилище приложения и виджета (App Group).
/// Если App Group не включена, виджет покажет Екатеринбург и автотему.
enum SharedStore {
    /// Замени на свой идентификатор и включи такую же группу в обоих таргетах.
    static let group = "group.com.example.weather.shared"

    /// `UserDefaults(suiteName:)` на iOS не возвращает nil, даже если App Group вырезана или переименована при
    /// переподписи (бесплатный Apple ID, Sideloadly и т. п.): тогда читается «мёртвый» контейнер, а запись молча теряется.
    /// Поэтому доступность группы проверяем через FileManager и без неё работаем с обычным `.standard`.
    private static let defaults: UserDefaults = {
        for id in groupCandidates() {
            if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) != nil,
               let shared = UserDefaults(suiteName: id) {
                return shared
            }
        }
        return .standard
    }()

    /// SideStore/AltStore переименовывают группу (`group.…shared` → `group.…shared.<TeamID>`).
    /// Реальные группы читаем из `embedded.mobileprovision` самого бандла (приложение и виджет видят одно и то же),
    /// а затем пробуем вариант с Team ID. Так приложение и расширение приходят к одной и той же группе.
    private static func groupCandidates() -> [String] {
        var out: [String] = []
        func add(_ s: String) { if !s.isEmpty, !out.contains(s) { out.append(s) } }

        if let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
           let data = try? Data(contentsOf: url),
           let start = data.range(of: Data("<?xml".utf8)),
           let end = data.range(of: Data("</plist>".utf8)),
           start.lowerBound < end.upperBound,
           let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound),
                                                                    options: [], format: nil) as? [String: Any],
           let ent = plist["Entitlements"] as? [String: Any] {
            let groups = (ent["com.apple.security.application-groups"] as? [String]) ?? []
            for g in groups where g.hasPrefix(group) { add(g) }
            for g in groups { add(g) }
            if let team = (ent["com.apple.developer.team-identifier"] as? String)
                ?? (plist["TeamIdentifier"] as? [String])?.first {
                add(group + "." + team)
            }
        }
        add(group)
        if let tail = Bundle.main.bundleIdentifier?.split(separator: ".").last {
            add(group + "." + tail)
        }
        return out
    }

    static func saveCity(_ city: City) {
        if let data = try? JSONEncoder().encode(city) { defaults.set(data, forKey: "widget.city") }
    }

    /// Все города приложения: из них пользователь выбирает город в настройках виджета.
    static func saveCities(_ cities: [City]) {
        if let data = try? JSONEncoder().encode(cities) { defaults.set(data, forKey: "widget.cities") }
    }

    static func loadCities() -> [City] {
        guard let data = defaults.data(forKey: "widget.cities"),
              let cities = try? JSONDecoder().decode([City].self, from: data) else { return [] }
        return cities
    }

    static func loadCity() -> City {
        guard let data = defaults.data(forKey: "widget.city"),
              let city = try? JSONDecoder().decode(City.self, from: data) else { return .ekb }
        return city
    }

    static func saveTheme(_ id: String) { defaults.set(id, forKey: "widget.theme") }

    static func theme() -> String { defaults.string(forKey: "widget.theme") ?? "auto" }

    static func saveGlassOpacity(_ value: Double) { defaults.set(value, forKey: "widget.glassOpacity") }

    static func glassOpacity() -> Double {
        let obj = defaults.object(forKey: "widget.glassOpacity")
        if let v = obj as? Double { return min(1.0, max(0.08, v)) }
        return 0.72
    }

    /// Последний удачный ответ: виджет показывает его, если сети нет.
    static func saveForecast(_ data: Data, city: City) {
        defaults.set(data, forKey: "widget.cache.\(city.id)")
    }

    static func cachedForecast(city: City) -> Forecast? {
        guard let data = defaults.data(forKey: "widget.cache.\(city.id)") else { return nil }
        return try? JSONDecoder().decode(Forecast.self, from: data)
    }
}
