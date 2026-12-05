import SwiftUI

@main
struct CuratorApp: App {
    @StateObject private var store = Store()
    @State private var tab = 0
    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                AppsView().tabItem { Label("Приложения", systemImage: "square.grid.2x2") }.tag(0)
                GitHubView().tabItem { Label("GitHub", systemImage: "icloud.and.arrow.up") }.tag(1)
                HistoryView().tabItem { Label("История", systemImage: "clock") }.tag(2)
                SettingsView().tabItem { Label("Настройки", systemImage: "gear") }.tag(3)
            }
            .environmentObject(store)
            .onOpenURL { url in
                // «Поделиться → Куратор» из Файлов
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
                let scoped = url.startAccessingSecurityScopedResource()
                try? FileManager.default.removeItem(at: tmp)
                try? FileManager.default.copyItem(at: url, to: tmp)
                if scoped { url.stopAccessingSecurityScopedResource() }
                tab = 1
                store.pendingURL = tmp
            }
        }
    }
}
