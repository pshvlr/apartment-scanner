import SwiftUI
import WebKit

struct ViewRequest: Identifiable {
    let id = UUID()
    var title: String
    var rooms: [Room] = []
    /// Готовий zip версії 0.1 замість кімнат.
    var zip: URL?
}

struct ViewerScreen: View {
    let request: ViewRequest
    /// Дозняти кімнату. Є лише тоді, коли відкрито одну кімнату.
    var retake: ((Room) -> Void)?

    @EnvironmentObject private var store: FlatStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("quality") private var savedQuality: Quality = .medium
    @State private var quality: Quality = .medium
    @State private var folder: URL?
    @State private var problem: String?
    @State private var shared: SharedFile?
    @State private var isPacking = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.blue1.ignoresSafeArea()
                if let problem {
                    Text(problem).foregroundStyle(.white).multilineTextAlignment(.center).padding(32)
                } else if let zip = request.zip {
                    WebViewer(source: zip, isZip: true)
                } else if let folder {
                    WebViewer(source: folder, isZip: false).id(folder)
                } else {
                    ProgressView("Готую модель…").tint(.white).foregroundStyle(.white)
                }
                if isPacking {
                    ProgressView("Пакую скан…").padding(24).background(.white, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.blue1, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрити") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    if request.zip == nil {
                        Menu {
                            Picker("Якість", selection: $quality) {
                                ForEach(Quality.allCases) { Text($0.title).tag($0) }
                            }
                            if let room = request.rooms.first, request.rooms.count == 1, let retake {
                                Button("Дозняти", systemImage: "viewfinder") { retake(room) }
                            }
                        } label: { Image(systemName: "slider.horizontal.3").accessibilityLabel("Якість і зйомка") }
                    }
                    Button(action: share) { Image(systemName: "square.and.arrow.up").accessibilityLabel("Надіслати скан") }
                        .disabled(isPacking || (folder == nil && request.zip == nil))
                }
            }
            .tint(.white)
        }
        .onAppear { quality = savedQuality; if request.zip == nil { prepare() } }
        .onChange(of: quality) { if folder != nil { prepare() } }
        .onDisappear { if let folder { try? FileManager.default.removeItem(at: folder) } }
        .sheet(item: $shared) { ShareSheet(url: $0.url) }
    }

    private func prepare() {
        let old = folder, quality = quality, rooms = request.rooms, store = store
        folder = nil
        DispatchQueue.global(qos: .userInitiated).async {
            if let old { try? FileManager.default.removeItem(at: old) }
            let result = Result { try store.export(rooms, quality: quality) }
            DispatchQueue.main.async {
                switch result {
                case .success(let url): folder = url
                case .failure(let error): problem = "Не вдалося підготувати модель: \(error.localizedDescription)"
                }
            }
        }
    }

    private func share() {
        if let zip = request.zip { shared = SharedFile(url: zip); return }
        guard let folder else { return }
        isPacking = true
        let day = Date().formatted(.iso8601.year().month().day())
        let name = "\(request.title) \(day)"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try packZip(folder, name: name) }
            DispatchQueue.main.async {
                isPacking = false
                switch result {
                case .success(let url): shared = SharedFile(url: url)
                case .failure(let error): problem = "Не вдалося спакувати скан: \(error.localizedDescription)"
                }
            }
        }
    }
}

struct SharedFile: Identifiable {
    var url: URL
    var id: URL { url }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Той самий переглядач, що й у браузері, але вбудований у застосунок: працює без інтернету.
struct WebViewer: UIViewRepresentable {
    let source: URL
    let isZip: Bool

    func makeCoordinator() -> Files { Files(source: source, isZip: isZip) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(context.coordinator, forURLScheme: "scan")
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = UIColor(Color.blue1)
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.load(URLRequest(url: URL(string: "scan://app/viewer.html?app=\(isZip ? "zip" : "1")")!))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    /// Віддає сторінці лише сам переглядач і файли відкритого скану.
    final class Files: NSObject, WKURLSchemeHandler {
        private let source: URL
        private let isZip: Bool
        private var active = Set<ObjectIdentifier>()

        init(source: URL, isZip: Bool) { self.source = source; self.isZip = isZip }

        private func file(for url: URL) -> URL? {
            let path = url.path
            if path == "/viewer.html" { return Bundle.main.url(forResource: "viewer", withExtension: "html") }
            guard path.hasPrefix("/data/"), !path.contains("..") else { return nil }
            if isZip { return path == "/data/scan.zip" ? source : nil }
            return source.appendingPathComponent(String(path.dropFirst(6)))
        }

        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let url = task.request.url else { return }
            let id = ObjectIdentifier(task)
            active.insert(id)
            let file = file(for: url)
            DispatchQueue.global(qos: .userInitiated).async {
                let data = file.flatMap { try? Data(contentsOf: $0) }
                DispatchQueue.main.async {
                    guard self.active.remove(id) != nil else { return }
                    let types = ["html": "text/html; charset=utf-8", "json": "application/json", "jpg": "image/jpeg"]
                    let type = types[url.pathExtension] ?? "application/octet-stream"
                    task.didReceive(HTTPURLResponse(
                        url: url, statusCode: data == nil ? 404 : 200, httpVersion: "HTTP/1.1",
                        headerFields: ["Content-Type": type, "Content-Length": "\(data?.count ?? 0)"])!)
                    task.didReceive(data ?? Data())
                    task.didFinish()
                }
            }
        }

        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { active.remove(ObjectIdentifier(task)) }
    }
}

struct OldScansView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var scans = OldScans.list()
    @State private var viewing: ViewRequest?

    var body: some View {
        NavigationStack {
            List {
                if scans.isEmpty { Text("Старих сканів немає").foregroundStyle(.secondary) }
                ForEach(scans, id: \.self) { url in
                    Button {
                        viewing = ViewRequest(title: url.deletingPathExtension().lastPathComponent, zip: url)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(url.deletingPathExtension().lastPathComponent).foregroundStyle(Color.ink)
                            Text(OldScans.sizeText(url)).font(.subheadline).foregroundStyle(Color.quiet)
                        }
                    }
                }
                .onDelete { rows in
                    for row in rows { try? FileManager.default.removeItem(at: scans[row]) }
                    scans = OldScans.list()
                }
            }
            .navigationTitle("Скани версії 0.1")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Готово") { dismiss() } }
        }
        .fullScreenCover(item: $viewing) { ViewerScreen(request: $0) }
    }
}
