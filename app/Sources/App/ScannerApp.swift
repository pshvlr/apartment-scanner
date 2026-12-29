import ARKit
import SwiftUI

@main
struct ScannerApp: App {
    var body: some Scene {
        WindowGroup { HomeView() }
    }
}

struct HomeView: View {
    @AppStorage("quality") private var quality: Quality = .low
    @State private var scanning = false
    @State private var scans: [URL] = []

    private var hasLidar: Bool {
        ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Якість", selection: $quality) {
                        ForEach(Quality.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text(quality.details).font(.subheadline).foregroundStyle(.secondary)
                    Button { scanning = true } label: {
                        Label("Почати скан", systemImage: "viewfinder")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasLidar)
                    if !hasLidar {
                        Text("На цьому пристрої немає лідара, сканувати не вийде.").foregroundStyle(.red)
                    }
                } header: {
                    Text("Новий скан")
                } footer: {
                    Text("Увімкніть світло, відчиніть двері й почніть з однієї кімнати.")
                }

                Section("Збережені скани") {
                    if scans.isEmpty { Text("Поки порожньо").foregroundStyle(.secondary) }
                    ForEach(scans, id: \.self) { url in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(url.deletingPathExtension().lastPathComponent)
                                Text(ScanStore.sizeText(url)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Поділитися сканом")
                        }
                    }
                    .onDelete { rows in
                        for row in rows { try? FileManager.default.removeItem(at: scans[row]) }
                        scans = ScanStore.list()
                    }
                }
            }
            .navigationTitle("Сканер квартири")
            .onAppear { scans = ScanStore.list() }
            .fullScreenCover(isPresented: $scanning, onDismiss: { scans = ScanStore.list() }) {
                ScanView(quality: quality)
            }
        }
    }
}
