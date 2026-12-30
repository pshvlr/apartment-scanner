import SwiftUI

@main
struct ScannerApp: App {
    @StateObject private var store = FlatStore()
    @StateObject private var cloud = Cloud()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .modifier(CloudHooks())
                .environmentObject(store)
                .environmentObject(cloud)
                .environment(\.locale, Locale(identifier: "uk"))
                .tint(.blue1)
        }
    }
}
