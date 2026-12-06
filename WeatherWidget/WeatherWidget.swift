import WidgetKit
import SwiftUI

// Таргет WeatherWidget. Нужны файлы: Models.swift, Theme.swift, Sky.swift, Shared.swift и этот.

struct WeatherEntry: TimelineEntry {
    let date: Date
    let city: City
    let forecast: Forecast?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> WeatherEntry {
        WeatherEntry(date: Date(), city: .ekb, forecast: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (WeatherEntry) -> Void) {
        fetch(completion)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WeatherEntry>) -> Void) {
        fetch { entry in
            let next = Date().addingTimeInterval(30 * 60)
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }

    private func fetch(_ done: @escaping (WeatherEntry) -> Void) {
        let city = SharedStore.loadCity()
        URLSession.shared.dataTask(with: OpenMeteo.forecastURL(city)) { data, _, _ in
            if let data, let forecast = try? JSONDecoder().decode(Forecast.self, from: data) {
                SharedStore.saveForecast(data, city: city)
                done(WeatherEntry(date: Date(), city: city, forecast: forecast))
            } else {
                // Нет сети: показываем последний удачный ответ.
                done(WeatherEntry(date: Date(), city: city, forecast: SharedStore.cachedForecast(city: city)))
            }
        }.resume()
    }
}

struct WeatherWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WeatherEntry

    private var palette: Palette {
        let c = entry.forecast?.current
        return Palette.make(theme: SharedStore.theme(), code: c?.weather_code ?? 0, isDay: (c?.is_day ?? 1) == 1)
    }

    var body: some View {
        let p = palette
        Group {
            if let f = entry.forecast {
                switch family {
                case .accessoryInline: inline(f)
                case .accessoryCircular: circular(f)
                case .accessoryRectangular: rectangular(f)
                case .systemMedium: medium(f, p)
                case .systemLarge: large(f, p)
                default: small(f, p)
                }
            } else {
                Text("Нет данных")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(p.ink)
            }
        }
        .containerBackground(for: .widget) {
            LinearGradient(colors: p.bg, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    // MARK: Домашний экран

    private func highLow(_ f: Forecast) -> String {
        "\(deg(f.daily.temperature_2m_max.first ?? nil)) / \(deg(f.daily.temperature_2m_min.first ?? nil))"
    }

    private func small(_ f: Forecast, _ p: Palette) -> some View {
        let c = f.current
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(entry.city.name).font(.system(size: 13, weight: .bold)).lineLimit(1)
                Spacer(minLength: 4)
                WeatherIcon(code: c.weather_code, day: c.is_day == 1, size: 22)
            }
            Spacer(minLength: 0)
            Text(deg(c.temperature_2m))
                .font(.system(size: 44, weight: .heavy))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(Condition.text(c.weather_code)).font(.system(size: 13, weight: .bold)).lineLimit(1)
            Text(highLow(f)).font(.system(size: 12)).foregroundStyle(p.muted)
        }
        .foregroundStyle(p.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(_ f: Forecast, _ p: Palette) -> some View {
        let c = f.current
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.city.name).font(.system(size: 13, weight: .bold)).lineLimit(1)
                Text(deg(c.temperature_2m)).font(.system(size: 40, weight: .heavy))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                WeatherIcon(code: c.weather_code, day: c.is_day == 1, size: 30)
                Text(Condition.text(c.weather_code)).font(.system(size: 13, weight: .bold)).lineLimit(1)
                Text(highLow(f)).font(.system(size: 12)).foregroundStyle(p.muted)
            }
        }
    }

    private func hourColumns(_ f: Forecast, _ p: Palette, count: Int) -> some View {
        let start = f.nowIndex
        let end = min(start + count, f.hourly.time.count)
        return HStack(spacing: 0) {
            ForEach(start..<end, id: \.self) { i in
                VStack(spacing: 4) {
                    Text(i == start ? "сейчас" : f.format(f.hourly.time[i], "HH"))
                        .font(.system(size: 11))
                        .foregroundStyle(p.muted)
                    WeatherIcon(code: f.hourly.weather_code[i] ?? 3, day: (f.hourly.is_day[i] ?? 1) == 1, size: 18)
                    Text(deg(f.hourly.temperature_2m[i])).font(.system(size: 14, weight: .heavy))
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func medium(_ f: Forecast, _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header(f, p)
            Spacer(minLength: 0)
            hourColumns(f, p, count: 6)
        }
        .foregroundStyle(p.ink)
    }

    private func large(_ f: Forecast, _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(f, p)
            hourColumns(f, p, count: 6)
            VStack(spacing: 8) {
                ForEach(0..<min(5, f.daily.time.count), id: \.self) { i in
                    HStack(spacing: 10) {
                        Text(i == 0 ? "Сегодня" : capitalized(f.format(f.daily.time[i], "EEEE")))
                            .font(.system(size: 14, weight: .bold))
                            .frame(width: 110, alignment: .leading)
                        WeatherIcon(code: f.daily.weather_code[i] ?? 3, day: true, size: 20)
                        Spacer()
                        Text(deg(f.daily.temperature_2m_max[i])).font(.system(size: 15, weight: .heavy))
                        Text(deg(f.daily.temperature_2m_min[i]))
                            .font(.system(size: 14))
                            .foregroundStyle(p.muted)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(p.ink)
    }

    // MARK: Экран блокировки

    private func circular(_ f: Forecast) -> some View {
        VStack(spacing: 0) {
            Image(systemName: Condition.symbol(f.current.weather_code, day: f.current.is_day == 1))
                .font(.system(size: 16))
            Text(deg(f.current.temperature_2m)).font(.system(size: 15, weight: .bold))
        }
        .widgetAccentable()
    }

    private func rectangular(_ f: Forecast) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(entry.city.name).font(.system(size: 13, weight: .bold)).lineLimit(1)
            Text("\(deg(f.current.temperature_2m)) · \(Condition.text(f.current.weather_code))")
                .font(.system(size: 13))
                .lineLimit(1)
            Text(highLow(f)).font(.system(size: 12))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetAccentable()
    }

    private func inline(_ f: Forecast) -> some View {
        Text("\(entry.city.name) \(deg(f.current.temperature_2m)) \(Condition.text(f.current.weather_code))")
    }
}

@main
struct WeatherWidgetBundle: WidgetBundle {
    var body: some Widget { WeatherWidget() }
}

struct WeatherWidget: Widget {
    let kind = "WeatherWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            WeatherWidgetView(entry: entry)
        }
        .configurationDisplayName("Погода")
        .description("Погода первого города из списка. Тема — как в приложении.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
