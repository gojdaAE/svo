import SwiftUI
import WidgetKit

/// Одна страница пейджера: город и вкладка (0 — прогноз, 1 — месяц, 2 — год).
/// Все страницы лежат в одной горизонтальной ленте, поэтому свайп листает
/// «Прогноз → Месяц → Год → следующий город» без вложенных жестов.
struct PageID: Hashable {
    let city: Int
    let tab: Int
}

struct ContentView: View {
    @EnvironmentObject var store: WeatherStore
    @EnvironmentObject var monitor: MonitorStore
    @EnvironmentObject var modal: ModalRouter
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("theme") private var themeID = "auto"
    @AppStorage("glassOpacity") private var glassOpacity = 0.72
    @AppStorage("glassBlur") private var glassBlur = 18.0
    @State private var page: PageID?
    @Namespace private var pill

    private var pages: [PageID] {
        store.cities.flatMap { [PageID(city: $0.id, tab: 0), PageID(city: $0.id, tab: 1)] }
    }

    private var current: PageID {
        if let page, pages.contains(page) { return page }
        return pages[0]
    }

    private var city: City {
        store.cities.first { $0.id == current.city } ?? store.cities[0]
    }

    private var palette: Palette {
        let f = store.forecasts[city.id]
        return Palette.make(theme: themeID, code: f?.current.weather_code ?? 0, isDay: (f?.current.is_day ?? 1) == 1)
            .withOpacity(glassOpacity, blur: glassBlur)
    }

    var body: some View {
        let pal = palette
        let f = store.forecasts[city.id]

        GeometryReader { geo in
            let modalOpen = modal.active != nil
            let bgBlur: CGFloat = modalOpen ? CGFloat(glassBlur) : 0

            ZStack {
                SkyBackground(palette: pal, code: f?.current.weather_code ?? 0, isDay: (f?.current.is_day ?? 1) == 1)

                ZStack {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 0) {
                            ForEach(pages, id: \.self) { pg in
                                if let c = store.cities.first(where: { $0.id == pg.city }) {
                                    CityPage(city: c, tab: pg.tab) { targetTab in
                                        withAnimation(.smooth(duration: 0.45)) { page = PageID(city: c.id, tab: targetTab) }
                                    }
                                    .containerRelativeFrame(.horizontal)
                                    .id(pg)
                                }
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $page)
                    .ignoresSafeArea()

                    // Шапка и точки сами добавляют отступ на вырез/«чёлку» (safeAreaInsets),
                    // поэтому сами игнорируют безопасную зону — иначе отступ считается дважды
                    // и шапка уезжает вниз на контент.
                    topBar(pal, top: geo.safeAreaInsets.top)
                        .ignoresSafeArea()
                    dots(pal, bottom: geo.safeAreaInsets.bottom)
                        .ignoresSafeArea()
                }
                .blur(radius: bgBlur)
                .allowsHitTesting(!modalOpen)
                .animation(.easeOut(duration: 0.24), value: modalOpen)

                if let activeModal = modal.active {
                    GlassModalContainer(topInset: geo.safeAreaInsets.top,
                                        bottomInset: geo.safeAreaInsets.bottom,
                                        onDismiss: { modal.dismiss() }) {
                        switch activeModal {
                        case let .chart(f, air, c, metric, day):
                            ChartSheet(forecast: f, air: air, city: c, metric: metric, day: day) {
                                modal.dismiss()
                            }
                        case let .archiveDay(c, target):
                            ArchiveDaySheet(city: c, target: target) {
                                modal.dismiss()
                            }
                        case .settings:
                            SettingsView { modal.dismiss() }
                        case .cities:
                            CitiesView(selected: Binding(get: { city.id }, set: { id in
                                withAnimation(.smooth) { page = PageID(city: id, tab: current.tab) }
                            })) {
                                modal.dismiss()
                            }
                        }
                    }
                    .ignoresSafeArea()
                    .zIndex(50)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .environment(\.palette, pal)
            .environment(\.screenInsets, geo.safeAreaInsets)
            .foregroundStyle(pal.ink)
            .preferredColorScheme(pal.isDark ? .dark : .light)
        }
        .onAppear { if page == nil { page = pages.first } }
        .task(id: city.id) {
            monitor.ensureClimate(city)
            await store.refreshIfStale(city)
        }
        .task(id: store.cities) {
            // Виджет: список городов для выбора, первый город по умолчанию и та же тема.
            SharedStore.saveCities(store.cities)
            if let first = store.cities.first { SharedStore.saveCity(first) }
            SharedStore.saveTheme(themeID)
            WidgetCenter.shared.reloadAllTimelines()
        }
        .onChange(of: themeID) { _, new in
            SharedStore.saveTheme(new)
            WidgetCenter.shared.reloadAllTimelines()
        }
        .onChange(of: glassOpacity) { _, new in
            SharedStore.saveGlassOpacity(new)
            WidgetCenter.shared.reloadAllTimelines()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.refreshIfStale(city) } }
        }
        .onChange(of: store.cities) { _, _ in
            if let p = page, !pages.contains(p) { page = pages.first }
        }
    }

    // MARK: Плавающая шапка

    private func topBar(_ palette: Palette, top: CGFloat) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                header(palette)
                switcher(palette)
            }
            .padding(.horizontal, Layout.side)
            .padding(.top, top + 8)
            .padding(.bottom, 20)
            .background {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                                 .init(color: .black, location: 0.72),
                                                 .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
            }
            Spacer(minLength: 0)
        }
    }

    private func header(_ palette: Palette) -> some View {
        HStack {
            Button { modal.present(.cities) } label: {
                HStack(spacing: 8) {
                    Text(city.name)
                        .font(.system(size: 26, weight: .heavy))
                        .lineLimit(1)
                        .id(city.id)
                        .transition(.opacity)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.muted)
                }
                .padding(.vertical, 6)
                .padding(.leading, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Выбрать город, сейчас \(city.name)")
            Spacer()
            Button { modal.present(.settings) } label: {
                Image(systemName: "paintpalette")
                    .font(.system(size: 18, weight: .bold))
                    .frame(width: 48, height: 48)
                    .inner(radius: 24)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Оформление")
        }
        .animation(.smooth(duration: 0.3), value: city.id)
    }

    private func switcher(_ palette: Palette) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(["Прогноз", "Архив"].enumerated()), id: \.offset) { i, name in
                Button {
                    withAnimation(.smooth(duration: 0.45)) { page = PageID(city: city.id, tab: i) }
                } label: {
                    Text(name)
                        .font(.system(size: 14, weight: .heavy))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background {
                            if current.tab == i {
                                RoundedRectangle(cornerRadius: 19, style: .continuous)
                                    .fill(palette.chip)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .inner(radius: 24)
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: current.tab)
        .sensoryFeedback(.selection, trigger: current)
    }

    // MARK: Точки городов

    @ViewBuilder
    private func dots(_ palette: Palette, bottom: CGFloat) -> some View {
        if store.cities.count > 1 {
            VStack {
                Spacer()
                HStack(spacing: 7) {
                    ForEach(store.cities) { c in
                        Capsule()
                            .fill(palette.ink.opacity(c.id == city.id ? 0.75 : 0.25))
                            .frame(width: c.id == city.id ? 18 : 6, height: 6)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .animation(.smooth, value: city.id)
                .padding(.bottom, max(bottom, 8))
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Города

struct CitiesView: View {
    @EnvironmentObject var store: WeatherStore
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    @Environment(\.sheetPull) private var sheetPull
    @Binding var selected: Int
    var onClose: (() -> Void)? = nil
    @State private var query = ""
    @State private var results: [City] = []

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Города").font(.system(size: 22, weight: .heavy))
                    Spacer()
                    Button { close() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(p.chip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Закрыть")
                }

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(p.muted)
                    TextField("Поиск города", text: $query)
                        .textInputAutocapitalization(.words)
                        .disableAutocorrection(true)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(p.muted)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                .inner(radius: 16)

                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    VStack(spacing: 8) {
                        ForEach(Array(store.cities.enumerated()), id: \.element.id) { index, city in
                            HStack(spacing: 10) {
                                Button { open(city) } label: {
                                    HStack(spacing: 12) {
                                        if let f = store.forecasts[city.id] {
                                            WeatherIcon(code: f.current.weather_code, day: f.current.is_day == 1, size: 26)
                                                .frame(width: 34)
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(city.name).font(.system(size: 16, weight: .heavy))
                                            if index == 0 {
                                                Text("в виджете").font(.system(size: 12)).foregroundStyle(p.muted)
                                            }
                                        }
                                        Spacer()
                                        if let t = store.forecasts[city.id]?.current.temperature_2m {
                                            Text(deg(t)).font(.system(size: 18, weight: .heavy))
                                        }
                                        if city.id == selected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 14, weight: .bold))
                                                .foregroundStyle(p.accent)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PressStyle())

                                if index > 0 {
                                    Button {
                                        withAnimation(.smooth) {
                                            let moved = store.cities.remove(at: index)
                                            store.cities.insert(moved, at: 0)
                                        }
                                    } label: {
                                        Image(systemName: "arrow.up.to.line")
                                            .font(.system(size: 13, weight: .bold))
                                            .frame(width: 34, height: 34)
                                            .background(p.chip, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    }
                                    .buttonStyle(PressStyle())
                                    .accessibilityLabel("Сделать главным для виджета")
                                }

                                if store.cities.count > 1 {
                                    Button {
                                        withAnimation(.smooth) {
                                            store.cities.removeAll { $0.id == city.id }
                                        }
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 13, weight: .bold))
                                            .frame(width: 34, height: 34)
                                            .background(p.chip, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    }
                                    .buttonStyle(PressStyle())
                                    .accessibilityLabel("Удалить")
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .inner(radius: 18)
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        ForEach(results) { city in
                            Button {
                                store.add(city)
                                open(city)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(city.name).font(.system(size: 16, weight: .heavy))
                                        Text([city.admin1, city.country].compactMap { $0 }.joined(separator: ", "))
                                            .font(.system(size: 12))
                                            .foregroundStyle(p.muted)
                                    }
                                    Spacer()
                                    Chip(text: "Выбрать")
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .inner(radius: 18)
                            }
                            .buttonStyle(PressStyle())
                        }
                    }
                }
            }
            .padding(18)
            .background(SheetPullDownHook(onDrag: sheetPull.onDrag, onEnd: sheetPull.onEnd))
        }
        .contentMargins(.vertical, 12, for: .scrollIndicators)
        .foregroundStyle(p.ink)
        .task(id: query) {
            results = []
            guard query.count >= 2 else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            results = await store.search(query)
        }
    }

    private func open(_ city: City) {
        selected = city.id
        close()
    }
}

// MARK: - Оформление

struct SettingsView: View {
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    @Environment(\.sheetPull) private var sheetPull
    @AppStorage("theme") private var themeID = "auto"
    @AppStorage("glassOpacity") private var glassOpacity = 0.72
    @AppStorage("glassBlur") private var glassBlur = 18.0
    var onClose: (() -> Void)? = nil

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private var transparencyBinding: Binding<Double> {
        Binding(
            get: { 1.0 - glassOpacity },
            set: { glassOpacity = min(1.0, max(0.08, 1.0 - $0)) }
        )
    }

    var body: some View {
        let pct = Int(((1.0 - glassOpacity) * 100).rounded())
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Оформление").font(.system(size: 22, weight: .heavy))
                    Spacer()
                    Button { close() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(p.chip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Закрыть")
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Прозрачность").font(.system(size: 15, weight: .heavy))
                        Spacer()
                        Text("\(pct)%")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(p.muted)
                            .contentTransition(.numericText())
                    }
                    Slider(value: transparencyBinding, in: 0.0...0.92, step: 0.01)
                        .tint(p.accent)

                    HStack {
                        Text("Размытие фона").font(.system(size: 15, weight: .heavy))
                        Spacer()
                        Text("\(Int(glassBlur.rounded())) pt")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(p.muted)
                            .contentTransition(.numericText())
                    }
                    .padding(.top, 4)
                    Slider(value: $glassBlur, in: 0.0...36.0, step: 1.0)
                        .tint(p.accent)

                    HStack(spacing: 6) {
                        presetChip("Плотный", alpha: 0.90, blur: 10)
                        presetChip("Стекло", alpha: 0.65, blur: 18)
                        presetChip("Воздух", alpha: 0.40, blur: 22)
                        presetChip("Кристалл", alpha: 0.15, blur: 24)
                    }
                }
                .padding(14)
                .inner(radius: 22)

                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(Palette.themes) { theme in card(theme) }
                }
            }
            .padding(18)
            .background(SheetPullDownHook(onDrag: sheetPull.onDrag, onEnd: sheetPull.onEnd))
        }
        .contentMargins(.vertical, 12, for: .scrollIndicators)
        .foregroundStyle(p.ink)
        .sensoryFeedback(.selection, trigger: themeID)
    }

    private func presetChip(_ title: String, alpha: Double, blur: Double) -> some View {
        let on = abs(glassOpacity - alpha) < 0.04
        return Button {
            withAnimation(.smooth) {
                glassOpacity = alpha
                glassBlur = blur
            }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(on ? p.chip : p.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? p.accent : p.edge, lineWidth: 1))
        }
        .buttonStyle(PressStyle())
    }

    private func card(_ theme: ThemeOption) -> some View {
        let pal = Palette.table[theme.id] ?? .lilac
        let on = themeID == theme.id
        let fill: AnyShapeStyle = theme.id == "auto"
            ? AnyShapeStyle(AngularGradient(colors: [Palette.lilac.accent, Palette.mint.accent, Palette.peach.accent,
                                                     Palette.sky.accent, Palette.dark.bg[0], Palette.lilac.accent],
                                            center: .center))
            : AnyShapeStyle(LinearGradient(colors: pal.bg, startPoint: .topLeading, endPoint: .bottomTrailing))

        return Button {
            withAnimation(.smooth) { themeID = theme.id }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(fill)
                    .frame(height: 76)
                    .overlay(alignment: .bottomLeading) {
                        if theme.id != "auto" {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(pal.card)
                                .frame(width: 58, height: 32)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(pal.accent).frame(width: 30, height: 6).padding(.leading, 10)
                                }
                                .padding(8)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if on {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.3), radius: 3)
                                .padding(8)
                        }
                    }
                Text(theme.name)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(8)
            .background(on ? p.chip : p.inner, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(on ? p.accent : Color.clear, lineWidth: 2))
        }
        .buttonStyle(PressStyle())
    }
}
