import SwiftUI

struct MonthView: View {
    @EnvironmentObject var monitor: MonitorStore
    @Environment(\.palette) private var p
    let city: City

    @State private var year: Int
    @State private var month: Int
    @State private var day: Int?

    private let monthNames = ["Январь", "Февраль", "Март", "Апрель", "Май", "Июнь", "Июль",
                              "Август", "Сентябрь", "Октябрь", "Ноябрь", "Декабрь"]
    private let genitive = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля",
                            "августа", "сентября", "октября", "ноября", "декабря"]

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    init(city: City) {
        self.city = city
        let comps = Self.calendar.dateComponents([.year, .month], from: Date())
        _year = State(initialValue: comps.year ?? 2026)
        _month = State(initialValue: comps.month ?? 1)
    }

    private var now: (year: Int, month: Int, day: Int) {
        let c = Self.calendar.dateComponents([.year, .month, .day], from: Date())
        return (c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    private var isCurrent: Bool { year == now.year && month == now.month }

    private var rows: [DayStat]? { monitor.months[monitor.key(city, year, month)] }

    private var length: Int {
        let first = Self.calendar.date(from: DateComponents(year: year, month: month, day: 1))!
        return Self.calendar.range(of: .day, in: .month, for: first)!.count
    }

    private var selectedDay: Int {
        min(day ?? defaultDay, length)
    }

    private var defaultDay: Int {
        if isCurrent { return max(1, now.day) }
        return 1
    }

    var body: some View {
        VStack(spacing: 14) {
            dayCard.appear(0)
            calendarCard.appear(0.08)
            summaryCard.appear(0.16)
            Text("Норма — среднее за 1991–2020 по реанализу ERA5 для того же числа. Данные: Open-Meteo.com")
                .font(.system(size: 12))
                .foregroundStyle(p.muted)
                .multilineTextAlignment(.center)
        }
        .animation(.smooth, value: selectedDay)
        .animation(.smooth, value: month)
        .sensoryFeedback(.selection, trigger: selectedDay)
        .task(id: "\(year)-\(month)") {
            day = nil
            await monitor.load(city: city, year: year, month: month)
        }
    }

    // MARK: Выбранный день

    private var dayCard: some View {
        let stat = rows.flatMap { $0.indices.contains(selectedDay - 1) ? $0[selectedDay - 1] : nil }
        return VStack(alignment: .leading, spacing: 4) {
            Label13(text: "\(city.name) · \(selectedDay) \(genitive[month - 1]) \(year)")
            Text(stat?.deviation.map { signed($0) + "°" } ?? (monitor.loading ? "…" : "—"))
                .font(.system(size: 56, weight: .heavy))
                .padding(.top, 6)
                .contentTransition(.numericText())
            Text(words(stat?.deviation))
                .font(.system(size: 15, weight: .heavy))
            HStack(spacing: 8) {
                statBox("минимум", stat?.min)
                statBox("средняя", stat?.mean)
                statBox("максимум", stat?.max)
            }
            .padding(.top, 10)
            HStack {
                Text("осадки \(stat?.precip.map { num($0) + " мм" } ?? "—")")
                Spacer()
                Text("норма дня \(stat?.norm.map { signed($0) + "°" } ?? "—")")
            }
            .font(.system(size: 13))
            .foregroundStyle(p.muted)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }

    private func words(_ d: Double?) -> String {
        guard let d else { return "данных пока нет" }
        if d < -0.05 { return "холоднее нормы дня" }
        if d > 0.05 { return "теплее нормы дня" }
        return "ровно норма"
    }

    private func statBox(_ title: String, _ value: Double?) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 12)).foregroundStyle(p.muted)
            Text(value.map { signed($0) + "°" } ?? "—").font(.system(size: 18, weight: .heavy))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .inner()
    }

    // MARK: Календарь

    private var calendarCard: some View {
        let first = Self.calendar.date(from: DateComponents(year: year, month: month, day: 1))!
        let offset = (Self.calendar.component(.weekday, from: first) + 5) % 7
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        let weekdays = ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"]

        return VStack(spacing: 10) {
            HStack(spacing: 6) {
                navButton("chevron.left.2", label: "Предыдущий год", action: { shift(-12) }, enabled: true)
                navButton("chevron.left", label: "Предыдущий месяц", action: { shift(-1) }, enabled: true)
                Text("\(monthNames[month - 1]) \(String(year))")
                    .font(.system(size: 17, weight: .heavy))
                    .frame(maxWidth: .infinity)
                    .contentTransition(.numericText())
                navButton("chevron.right", label: "Следующий месяц", action: { shift(1) }, enabled: canMove(1))
                navButton("chevron.right.2", label: "Следующий год", action: { shift(12) }, enabled: canMove(12))
            }
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(weekdays, id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(p.muted) }
                ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(1...length, id: \.self) { d in cell(d) }
            }
            HStack(alignment: .center) {
                Text("В клетке отклонение от нормы: синий холоднее, оранжевый теплее")
                    .font(.system(size: 12))
                    .foregroundStyle(p.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !isCurrent {
                    Button {
                        withAnimation(.smooth) { year = now.year; month = now.month }
                    } label: {
                        Chip(text: "Сегодня")
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .padding(14)
        .glass()
    }

    private func navButton(_ symbol: String, label: String, action: @escaping () -> Void, enabled: Bool) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .frame(width: 44, height: 44)
                .background(p.chip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func cell(_ d: Int) -> some View {
        let stat = rows.flatMap { $0.indices.contains(d - 1) ? $0[d - 1] : nil }
        let dev = stat?.deviation
        let strong = (dev.map { abs($0) > 3 }) ?? false
        let fill: Color = {
            guard let dev else { return p.inner }
            if dev < 0 { return strong ? Color(hex: 0x1F5FBF) : Color(hex: 0xBCD6FB) }
            return strong ? Color(hex: 0xB4530F) : Color(hex: 0xFFD8A8)
        }()
        let text: Color = dev == nil ? p.muted : (strong ? .white : Color(hex: 0x10233F))
        return Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { day = d } } label: {
            VStack(spacing: 0) {
                Text("\(d)").font(.system(size: dev == nil ? 14 : 11))
                if let dev { Text(signed(dev)).font(.system(size: 12, weight: .heavy)) }
            }
            .opacity(dev == nil ? 0.55 : 1)
            .foregroundStyle(text)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selectedDay == d ? p.ink : Color.clear, lineWidth: 2))
        }
        .buttonStyle(PressStyle())
    }

    private func canMove(_ delta: Int) -> Bool {
        (year * 12 + month - 1 + delta) <= (now.year * 12 + now.month - 1)
    }

    private func shift(_ delta: Int) {
        var index = year * 12 + month - 1 + delta
        index = min(index, now.year * 12 + now.month - 1)
        index = max(index, 1950 * 12)
        year = index / 12
        month = index % 12 + 1
    }

    // MARK: Сводка за месяц

    private var summaryCard: some View {
        let data = (rows ?? []).filter { $0.mean != nil }
        let devs = data.compactMap(\.deviation)
        let means = data.compactMap(\.mean)
        let norms = data.compactMap(\.norm)
        return VStack(alignment: .leading, spacing: 4) {
            Label13(text: "За месяц")
            if devs.isEmpty {
                Text("данных пока нет").font(.system(size: 15, weight: .heavy)).padding(.top, 4)
            } else {
                let avgDev = devs.reduce(0, +) / Double(devs.count)
                Text("\(signed(avgDev))° к норме")
                    .font(.system(size: 18, weight: .heavy))
                    .padding(.top, 4)
                Text("средняя \(signed(means.reduce(0, +) / Double(means.count)))° · норма \(signed(norms.reduce(0, +) / Double(max(1, norms.count))))° · дней с данными: \(data.count)")
                    .font(.system(size: 13))
                    .foregroundStyle(p.muted)
                let lows = data.compactMap(\.min), highs = data.compactMap(\.max)
                let rain = data.compactMap(\.precip).reduce(0, +)
                Text("мин \(signed(lows.min() ?? 0))° · макс \(signed(highs.max() ?? 0))° · осадки \(num(rain)) мм")
                    .font(.system(size: 13))
                    .foregroundStyle(p.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glass()
    }
}
