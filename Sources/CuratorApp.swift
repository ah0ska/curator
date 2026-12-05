import SwiftUI

@main
struct CuratorApp: App {
    @StateObject private var store = Store()
    var body: some Scene {
        WindowGroup {
            TabView {
                AppsView().tabItem { Label("Приложения", systemImage: "square.grid.2x2") }
                GitHubView().tabItem { Label("GitHub", systemImage: "icloud.and.arrow.up") }
                HistoryView().tabItem { Label("История", systemImage: "clock") }
                SettingsView().tabItem { Label("Настройки", systemImage: "gear") }
            }
            .environmentObject(store)
        }
    }
}
