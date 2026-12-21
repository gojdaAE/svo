import Foundation

enum Metric: String, CaseIterable, Identifiable {
    case temp, rain, wind, humidity, pressure, uv, sun, air
    var id: String { rawValue }

    var title: String {
        switch self {
        case .temp: return "Температура"
        case .rain: return "Осадки"
        case .wind: return "Ветер"
        case .humidity: return "Влажность"
        case .pressure: return "Давление"
        case .uv: return "УФ"
        case .sun: return "Солнце"
        case .air: return "Воздух"
        }
    }
}

struct Pt: Identifiable {
    let id: Int
    let x: Double
    let y: Double
}

struct RefLine: Identifiable {
    let id: String
    let y: Double
    let label: String
    let prominent: Bool
    /// Короткая подпись для плашки на графике солнца.
    var short: String = ""
    /// Цвет линии и плашки (RGB).
    var color: UInt32 = 0xFFFFFF
    /// Плашка прижата к правому краю (чтобы подписи не налезали друг на друга).
    var rightSide = false
}

struct Series {
    var main: [Pt] = []
    var second: [Pt] = []
    var lo: Double = 0
    var hi: Double = 1
    var bars = false
    var zeroLine = false
    var refLines: [RefLine] = []
    var secondName = ""
    var legend = ""
    var format: (Double) -> String = { String($0) }
}

extension Forecast {
    /// Суточный ряд по часам (0…23) для выбранного дня и показателя.
    func series(_ metric: Metric, day: Int, air: [Int: Double], latitude: Double, longitude: Double = 0) -> Series {
        let start = day * 24
        let idx = Array(start..<min(start + 24, hourly.time.count))
        func pts(_ a: [Double?], _ scale: Double = 1) -> [Pt] {
            idx.enumerated().compactMap { k, i in
                guard let v = hourlyValue(a, i) else { return nil }
                return Pt(id: k, x: Double(k), y: v * scale)
            }
        }
        var s = Series()
        switch metric {
        case .temp:
            s.main = pts(hourly.temperature_2m)
            s.second = pts(hourly.apparent_temperature)
            s.secondName = "по ощущениям"
            let all = (s.main + s.second).map(\.y)
            s.lo = (all.min() ?? 0) - 1
            s.hi = (all.max() ?? 1) + 1
            s.format = { deg($0) }
            s.legend = "Сплошная линия: температура. Пунктир: по ощущениям."
        case .rain:
            let snowy = (day < daily.snowfall_sum.count ? daily.snowfall_sum[day] ?? 0 : 0) > 0.05
            s.main = snowy ? pts(hourly.snowfall) : pts(hourly.precipitation)
            s.bars = true
            s.lo = 0
            s.hi = max(snowy ? 1 : 0.5, (s.main.map(\.y).max() ?? 0) * 1.3)
            s.format = snowy ? { num($0) + " см" } : { num($0) + " мм" }
            s.legend = snowy
                ? "Снег: высота выпавшего снежного покрова за час, см."
                : "Количество осадков за час, мм."
        case .wind:
            s.main = pts(hourly.wind_speed_10m)
            s.second = pts(hourly.wind_gusts_10m)
            s.secondName = "порывы"
            s.lo = 0
            s.hi = (s.second.map(\.y).max() ?? 5) + 1
            s.format = { num($0, 0) + " м/с" }
            s.legend = "Сплошная линия: ветер. Пунктир: порывы."
        case .humidity:
            s.main = pts(hourly.relative_humidity_2m)
            s.lo = 0; s.hi = 100
            s.format = { num($0, 0) + "%" }
            s.legend = "Относительная влажность."
        case .pressure:
            s.main = pts(hourly.pressure_msl, 0.750062)
            let all = s.main.map(\.y)
            s.lo = (all.min() ?? 740) - 1
            s.hi = (all.max() ?? 760) + 1
            s.format = { num($0, 0) + " мм" }
            s.legend = "Давление, мм ртутного столба."
        case .uv:
            s.main = pts(hourly.uv_index)
            s.lo = 0
            s.hi = max(6, (s.main.map(\.y).max() ?? 0) + 1)
            s.format = { num($0, 0) }
            s.legend = "УФ-индекс."
        case .sun:
            // 97 точек с шагом 15 минут: от 00:00 до 24:00 включительно, кривая доходит до правого края.
            s.main = (0...96).map { k in
                let t = Double(k) * 0.25
                return Pt(id: k, x: t, y: sunElevation(day: day, hour: t, latitude: latitude, longitude: longitude))
            }
            let all = s.main.map(\.y)
            s.lo = min(-24, (all.min() ?? -20) - 4)
            s.hi = max(12, (all.max() ?? 15) + 4)
            s.zeroLine = true
            s.refLines = [
                RefLine(id: "golden", y: 6, label: "+6° Золотой час", prominent: false,
                        short: "Золотой час · +6°", color: 0xF5B041, rightSide: false),
                RefLine(id: "horizon", y: 0, label: "0° Горизонт", prominent: true,
                        short: "Горизонт · 0°", color: 0xFFFFFF, rightSide: true),
                RefLine(id: "civil", y: -6, label: "−6° Гражданские", prominent: false,
                        short: "Гражданские · −6°", color: 0x5AB0FF, rightSide: false),
                RefLine(id: "nautical", y: -12, label: "−12° Навигационные", prominent: false,
                        short: "Навигационные · −12°", color: 0x758BFD, rightSide: true),
                RefLine(id: "astro", y: -18, label: "−18° Астрономические", prominent: false,
                        short: "Астрономические · −18°", color: 0xA37BFF, rightSide: false)
            ]
            s.format = { deg($0) }
            s.legend = "Высота солнца над и под горизонтом: +6° золотой час, 0° горизонт, −6° гражданские, −12° навигационные, −18° астрономические сумерки."
        case .air:
            s.main = idx.enumerated().compactMap { k, i in
                guard let v = air[hourly.time[i]] else { return nil }
                return Pt(id: k, x: Double(k), y: v)
            }
            s.lo = 0
            s.hi = max(100, (s.main.map(\.y).max() ?? 0) + 10)
            s.format = { num($0, 0) }
            s.legend = "Индекс качества воздуха (US AQI): чем меньше, тем лучше."
        }
        return s
    }
}
