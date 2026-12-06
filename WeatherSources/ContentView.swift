import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: WeatherStore
    @State private var selected = 0
    @State private var showCities = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            TabView(selection: $selected) {
                ForEach(store.cities) { city in
                    CityPage(city: city).tag(city.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea(edges: .bottom)

            Button { showCities = true } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 20, weight: .bold))
                    .frame(width: 52, height: 52)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .tint(.primary)
            .padding(.trailing, 20)
            .padding(.bottom, 12)
            .accessibilityLabel("Города")
        }
        .onAppear {
            if selected == 0, let first = store.cities.first { selected = first.id }
        }
        .sheet(isPresented: $showCities) {
            CitiesView(selected: $selected)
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
