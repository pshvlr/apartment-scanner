import SwiftUI

@main
struct ScannerApp: App {
    @StateObject private var store = FlatStore()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .environment(\.locale, Locale(identifier: "uk"))
                .tint(.blue1)
        }
    }
}
