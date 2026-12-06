import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: WeatherStore
    @State private var selectedID: Int?
    @State private var showCities = false
    @AppStorage("theme") private var themeID = "auto"

    var body: some View {
        GeometryReader { geo in
            let current = store.cities.first { $0.id == selectedID } ?? store.cities[0]
            let f = store.forecasts[current.id]
            let code = f?.current.weather_code ?? 0
            let day = (f?.current.is_day ?? 1) == 1
            ZStack {
                SkyBackground(palette: Palette.make(theme: themeID, code: code, isDay: day), code: code, isDay: day)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 0) {
                        ForEach(store.cities) { city in
                            CityPage(city: city, onCities: { showCities = true })
                                .containerRelativeFrame(.horizontal)
                                .id(city.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $selectedID)
                .ignoresSafeArea()

                if store.cities.count > 1 {
                    VStack {
                        Spacer()
                        HStack(spacing: 7) {
                            ForEach(store.cities) { city in
                                Circle()
                                    .fill(Color.primary.opacity(city.id == current.id ? 0.7 : 0.25))
                                    .frame(width: city.id == current.id ? 8 : 6, height: city.id == current.id ? 8 : 6)
                            }
                        }
                        .animation(.smooth, value: current.id)
                        .padding(.bottom, max(geo.safeAreaInsets.bottom, 8))
                    }
                    .allowsHitTesting(false)
                }
            }
            .environment(\.screenInsets, geo.safeAreaInsets)
        }
        .onAppear { if selectedID == nil { selectedID = store.cities.first?.id } }
        .sheet(isPresented: $showCities) {
            CitiesView(selected: Binding(get: { selectedID ?? 0 }, set: { id in
                withAnimation(.smooth) { selectedID = id }
            }))
        }
    }
}

struct CitiesView: View {
    @EnvironmentObject var store: WeatherStore
    @Environment(\.dismiss) private var dismiss
    @Binding var selected: Int
    @State private var query = ""
    @State private var results: [City] = []

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    ForEach(store.cities) { city in
                        Button { open(city) } label: {
                            VStack(alignment: .leading) {
                                Text(city.name).font(.headline)
                                if let t = store.forecasts[city.id]?.current.temperature_2m {
                                    Text(deg(t)).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onDelete { offsets in
                        if store.cities.count > offsets.count { store.cities.remove(atOffsets: offsets) }
                    }
                    .onMove { store.cities.move(fromOffsets: $0, toOffset: $1) }
                } else {
                    ForEach(results) { city in
                        Button {
                            store.add(city)
                            open(city)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(city.name)
                                Text([city.admin1, city.country].compactMap { $0 }.joined(separator: ", "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .tint(.primary)
            .navigationTitle("Города")
            .toolbar { EditButton() }
            .searchable(text: $query, prompt: "Поиск города")
            .task(id: query) {
                results = []
                guard query.count >= 2 else { return }
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                results = await store.search(query)
            }
        }
    }

    private func open(_ city: City) {
        selected = city.id
        dismiss()
    }
}

struct SettingsView: View {
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    @AppStorage("theme") private var themeID = "auto"

    private func swatch(_ id: String) -> some View {
        let pal = Palette.make(theme: id == "auto" ? "lilac" : id, code: 0, isDay: true)
        return Circle()
            .fill(id == "auto"
                  ? AnyShapeStyle(AngularGradient(colors: [Palette.lilac.accent, Palette.mint.accent, Palette.peach.accent, Palette.dark.bg[0], Palette.lilac.accent], center: .center))
                  : AnyShapeStyle(LinearGradient(colors: pal.bg, startPoint: .topLeading, endPoint: .bottomTrailing)))
            .frame(width: 34, height: 34)
            .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Оформление").font(.system(size: 22, weight: .heavy))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 44, height: 44)
                        .background(p.chip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Закрыть")
            }
            ForEach(Palette.themes) { theme in
                Button {
                    withAnimation(.smooth) { themeID = theme.id }
                } label: {
                    HStack(spacing: 14) {
                        swatch(theme.id)
                        Text(theme.name).font(.system(size: 17, weight: .bold))
                        Spacer()
                        if themeID == theme.id {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(p.accent)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(themeID == theme.id ? p.chip : p.inner, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(18)
        .foregroundStyle(p.ink)
        .background(p.solid.ignoresSafeArea())
        .presentationDetents([.medium])
        .presentationCornerRadius(34)
    }
}
