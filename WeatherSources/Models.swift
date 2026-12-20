import Foundation

struct City: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let latitude: Double
    let longitude: Double
    var country: String?
    var admin1: String?

    static let ekb = City(id: 1486209, name: "Екатеринбург", latitude: 56.8519, longitude: 60.6122,
                          country: "Россия", admin1: "Свердловская область")
}

struct SearchResponse: Codable { let results: [City]? }

struct Forecast: Codable {
    let utc_offset_seconds: Int
    let current: Current
    let hourly: Hourly
    let daily: Daily

    struct Current: Codable {
        let time: Int
        let temperature_2m: Double
        let apparent_temperature: Double
        let relative_humidity_2m: Double
        let is_day: Int
        let weather_code: Int
        let pressure_msl: Double
        let wind_speed_10m: Double
        let wind_direction_10m: Double
        let wind_gusts_10m: Double
        let precipitation: Double
    }

    struct Hourly: Codable {
        let time: [Int]
        let temperature_2m: [Double?]
        let apparent_temperature: [Double?]
        let weather_code: [Int?]
        let is_day: [Int?]
        let precipitation: [Double?]
        let snowfall: [Double?]
        let wind_speed_10m: [Double?]
        let wind_gusts_10m: [Double?]
        let relative_humidity_2m: [Double?]
        let pressure_msl: [Double?]
        let uv_index: [Double?]
    }

    struct Daily: Codable {
        let time: [Int]
        let weather_code: [Int?]
        let temperature_2m_max: [Double?]
        let temperature_2m_min: [Double?]
        let sunrise: [Int]
        let sunset: [Int]
        let precipitation_sum: [Double?]
        let snowfall_sum: [Double?]
    }

    var zone: TimeZone { TimeZone(secondsFromGMT: utc_offset_seconds) ?? .current }

    func format(_ time: Int, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.timeZone = zone
        f.dateFormat = pattern
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(time)))
    }

    /// Индекс текущего часа в почасовых массивах.
    var nowIndex: Int { hourly.time.lastIndex { $0 <= current.time } ?? 0 }

    func localHour(_ unix: Int) -> Double {
        let s = ((unix + utc_offset_seconds) % 86400 + 86400) % 86400
        return Double(s) / 3600
    }

    func hourlyValue(_ array: [Double?], _ i: Int) -> Double? {
        array.indices.contains(i) ? array[i] : nil
    }

    /// Высота солнца относительно горизонта в градусах (отрицательная — солнце за горизонтом).
    func sunElevation(day: Int, hour: Double, latitude: Double, longitude: Double = 0) -> Double {
        guard daily.time.indices.contains(day) else { return 0 }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let midDay = Date(timeIntervalSince1970: TimeInterval(daily.time[day] + utc_offset_seconds + 43200))
        let n = Double(cal.ordinality(of: .day, in: .year, for: midDay) ?? 1)
        let decl = (-23.44 * cos(2 * .pi * (n + 10) / 365.24)) * .pi / 180
        let phi = latitude * .pi / 180
        let aGeom = sin(phi) * sin(decl)
        let b = cos(phi) * cos(decl)

        let dayStart = daily.time[day]
        let rise = daily.sunrise.indices.contains(day) ? Double(daily.sunrise[day] - dayStart) / 3600 : 6
        let down = daily.sunset.indices.contains(day) ? Double(daily.sunset[day] - dayStart) / 3600 : 18
        let span = down - rise

        let noon: Double
        let a: Double
        if span > 0.2 && span < 23.8 {
            let h0 = .pi * span / 24
            let aCal = -b * cos(h0)
            if abs(aCal - aGeom) < 0.06 {
                noon = (rise + down) / 2
                a = aCal
            } else {
                noon = 12 + Double(utc_offset_seconds) / 3600 - longitude / 15
                a = aGeom
            }
        } else {
            noon = 12 + Double(utc_offset_seconds) / 3600 - longitude / 15
            a = aGeom
        }

        let hAngle = .pi * (hour - noon) / 12
        let sinAlt = min(1, max(-1, a + b * cos(hAngle)))
        return asin(sinAlt) * 180 / .pi
    }

    static func sunPhaseName(_ deg: Double) -> String {
        if deg >= 6 { return "День" }
        if deg >= 0 { return "Золотой час" }
        if deg >= -6 { return "Гражданские сумерки" }
        if deg >= -12 { return "Навигационные сумерки" }
        if deg >= -18 { return "Астрономические сумерки" }
        return "Ночь"
    }

    func twilightCrossings(day: Int, threshold: Double, latitude: Double, longitude: Double = 0) -> (morning: String?, evening: String?) {
        let steps = 288
        let dt = 24.0 / Double(steps)
        var morning: String?
        var evening: String?
        var prev = sunElevation(day: day, hour: 0, latitude: latitude, longitude: longitude)
        for i in 1...steps {
            let h = Double(i) * dt
            let cur = sunElevation(day: day, hour: h, latitude: latitude, longitude: longitude)
            if prev < threshold && cur >= threshold && morning == nil {
                let frac = (threshold - prev) / max(1e-6, cur - prev)
                morning = formatHour((Double(i - 1) + frac) * dt)
            } else if prev >= threshold && cur < threshold && evening == nil {
                let frac = (prev - threshold) / max(1e-6, prev - cur)
                evening = formatHour((Double(i - 1) + frac) * dt)
            }
            prev = cur
        }
        return (morning, evening)
    }

    private func formatHour(_ hour: Double) -> String {
        let mins = Int((hour * 60).rounded()) % 1440
        let safe = (mins + 1440) % 1440
        return String(format: "%02d:%02d", safe / 60, safe % 60)
    }
}

struct AirResponse: Codable {
    let hourly: Hourly
    struct Hourly: Codable {
        let time: [Int]
        let us_aqi: [Double?]
    }
}

enum Condition {
    static func symbol(_ code: Int, day: Bool) -> String {
        switch code {
        case 0: return day ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func text(_ code: Int) -> String {
        switch code {
        case 0: return "Ясно"
        case 1: return "Малооблачно"
        case 2: return "Переменная облачность"
        case 3: return "Пасмурно"
        case 45, 48: return "Туман"
        case 51...57: return "Морось"
        case 61...67, 80...82: return "Дождь"
        case 71...77, 85, 86: return "Снег"
        case 95...99: return "Гроза"
        default: return "—"
        }
    }

    static func isSnow(_ code: Int) -> Bool { (71...77).contains(code) || code == 85 || code == 86 }
}

// MARK: - Форматирование

func deg(_ value: Double?) -> String {
    guard let value else { return "—" }
    let r = Int(value.rounded())
    if r > 0 { return "+\(r)°" }
    if r < 0 { return "−\(abs(r))°" }
    return "0°"
}

func signed(_ value: Double, digits: Int = 1) -> String {
    let text = String(format: "%.\(digits)f", abs(value)).replacingOccurrences(of: ".", with: ",")
    if value > 0.049 { return "+" + text }
    if value < -0.049 { return "−" + text }
    return text
}

func num(_ value: Double, _ digits: Int = 1) -> String {
    String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: ",")
}

func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

func windName(_ degrees: Double) -> String {
    let names = ["С", "СВ", "В", "ЮВ", "Ю", "ЮЗ", "З", "СЗ"]
    return names[Int((degrees / 45).rounded()) % 8]
}
