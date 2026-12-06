import SwiftUI

@main
struct WeatherApp: App {
    @StateObject private var store = WeatherStore()
    @StateObject private var monitor = MonitorStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(monitor)
        }
    }
}
