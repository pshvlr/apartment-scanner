import Security
import SwiftUI

/// Тримає телефон і сховище однаковими: після змін, після відкриття застосунку і за кнопкою.
final class Cloud: ObservableObject {
    enum Status: Equatable { case idle, working, done(Date), failed(String) }

    @Published private(set) var link: CloudLink?
    @Published var status: Status = .idle
    /// Готово файлів і всього, поки йде синхронізація.
    @Published var progress: (done: Int, total: Int)?
    var startedAt = Date()
    var isSlow: Bool { Date().timeIntervalSince(startedAt) > 2 }
    @Published private(set) var damaged: [String] = []
    /// Посилання, яке відкрили камерою, але ще не підтвердили.
    @Published var offered: CloudLink?
    @Published var sendsPhotos = UserDefaults.standard.bool(forKey: "cloudPhotos") {
        didSet { UserDefaults.standard.set(sendsPhotos, forKey: "cloudPhotos"); soon() }
    }

    private let queue = DispatchQueue(label: "cloud", qos: .utility)
    private weak var store: FlatStore?
    private var timer: DispatchWorkItem?
    private var again = false
    private let stateFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("cloud.json")

    init() { link = Self.loadLink() }

    func start(_ store: FlatStore) {
        self.store = store
        sync()
    }

    /// Кілька змін поспіль надсилаємо одним разом.
    func soon() {
        guard link != nil else { return }
        timer?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sync() }
        timer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    func sync() {
        guard let link, let store else { return }
        if status == .working { again = true; return }
        status = .working
        startedAt = Date()
        let snapshot = Snapshot(store), photos = sendsPhotos, file = stateFile
        queue.async {
            let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(SyncState.self, from: $0) }
            let drive = HTTPDrive(link)
            var sync = CloudSync(drive: drive, state: saved ?? SyncState(), sendsPhotos: photos)
            sync.onProgress = { done, total in DispatchQueue.main.async { self.progress = (done, total) } }
            var result = Status.done(Date())
            do { try sync.run(snapshot) } catch CloudError.changed {
                result = .failed("Файли у сховищі саме змінювалися. Спробуйте ще раз.")
            } catch { result = .failed(error.localizedDescription) }
            drive.close()
            // Навіть після помилки пам'ятаємо, що вже надіслано.
            try? CloudSync.encode(sync.state).write(to: file, options: .atomic)
            DispatchQueue.main.async { [self] in
                damaged = sync.damaged
                progress = nil
                status = self.link == link ? result : .idle
                if again { again = false; self.sync() }
            }
        }
    }

    func connect(_ new: CloudLink) {
        guard Self.saveLink(new) else { status = .failed("Не вдалося зберегти ключ на телефоні"); return }
        forget()
        link = new
        sync()
    }

    /// Скани в хмарі й на телефоні лишаються.
    func disconnect() {
        _ = Self.saveLink(nil)
        link = nil
        status = .idle
        damaged = []
        forget()
    }

    func eraseCloud() {
        guard let link else { return }
        disconnect()
        status = .working
        queue.async {
            let drive = HTTPDrive(link)
            let result: Status
            do { try drive.erase(); result = .idle } catch { result = .failed("Не стерто: \(error.localizedDescription)") }
            drive.close()
            DispatchQueue.main.async { self.status = result }
        }
    }

    private func forget() { queue.async { [stateFile] in try? FileManager.default.removeItem(at: stateFile) } }

    // MARK: Ключ у Keychain, лише на цьому пристрої

    private static let slot: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "flat-cloud"]

    private static func loadLink() -> CloudLink? {
        var item: CFTypeRef?
        guard SecItemCopyMatching(slot.merging([kSecReturnData: true]) { $1 } as CFDictionary, &item) == errSecSuccess,
            let data = item as? Data
        else { return nil }
        return try? JSONDecoder().decode(CloudLink.self, from: data)
    }

    private static func saveLink(_ link: CloudLink?) -> Bool {
        SecItemDelete(slot as CFDictionary)
        guard let link else { return true }
        guard let data = try? JSONEncoder().encode(link) else { return false }
        let new: [CFString: Any] = [
            kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        return SecItemAdd(slot.merging(new) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}

/// Квартира, якою вона була на початку синхронізації. Записує лише те, чого людина не змінила тим часом.
private final class Snapshot: LocalFlat {
    let rooms: [Room], settings: AppSettings
    private let store: FlatStore

    init(_ store: FlatStore) { self.store = store; rooms = store.rooms; settings = store.settings }

    func mesh(of room: Room) throws -> Data {
        try Data(contentsOf: store.folder(room.id).appendingPathComponent("mesh.bin"))
    }
    func photo(_ file: String, of room: Room) throws -> Data {
        try Data(contentsOf: store.folder(room.id).appendingPathComponent(file))
    }
    func apply(_ new: AppSettings) -> Bool {
        DispatchQueue.main.sync {
            guard store.settings == settings else { return false }
            store.settings = new
            return true
        }
    }
    func apply(_ edits: RoomEdits, to room: Room) -> Bool {
        DispatchQueue.main.sync { store.take(edits, for: room) }
    }
}

/// Смужка й лічильник. Поки кількість файлів невідома, крутиться коліщатко.
struct CloudProgress: View {
    let progress: (done: Int, total: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let progress {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                Text("Синхронізую: \(progress.done) із \(progress.total) файлів").monospacedDigit()
                Text("Не закривайте застосунок. Якщо перервати, наступного разу продовжить із цього місця.")
                    .font(.subheadline).foregroundStyle(Color.quiet)
            } else {
                HStack(spacing: 10) { ProgressView(); Text("З'єднуюся зі сховищем…") }
            }
        }
    }
}

struct CloudView: View {
    @EnvironmentObject private var cloud: Cloud
    @Environment(\.dismiss) private var dismiss
    @State private var pasted = ""
    @State private var asksErase = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let link = cloud.link { connected(link) } else { setup }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .navigationTitle("Хмара")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрити") { dismiss() } } }
        }
        .confirmationDialog("Стерти все у сховищі?", isPresented: $asksErase, titleVisibility: .visible) {
            Button("Стерти й від'єднати", role: .destructive) { cloud.eraseCloud() }
            Button("Залишити", role: .cancel) {}
        } message: {
            Text("Скани на телефоні лишаться.")
        }
    }

    @ViewBuilder private var setup: some View {
        Text("Скани, план і налаштування можна тримати у вашому сховищі, щоб правити їх і з комп'ютера.")
        statusText
        Text("Наведіть камеру iPhone на QR-код, який створила програма встановлення сховища, або вставте посилання.")
            .foregroundStyle(Color.quiet)
        SecureField("flatscanner://…", text: $pasted)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(.horizontal, 14).frame(minHeight: 48)
            .background(.white, in: RoundedRectangle(cornerRadius: 12))
        Button("Під'єднати") { if let link = CloudLink(pasted) { pasted = ""; cloud.connect(link) } }
            .buttonStyle(BigButton())
            .disabled(CloudLink(pasted) == nil)
    }

    @ViewBuilder private func connected(_ link: CloudLink) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Під'єднано").font(.title2.bold())
            Text(link.host).font(.subheadline).foregroundStyle(Color.quiet)
            statusText
        }
        Button("Синхронізувати зараз") { cloud.sync() }
            .buttonStyle(BigButton())
            .disabled(cloud.status == .working)
        if !cloud.damaged.isEmpty {
            Text("Не вдалося прочитати зі сховища: \(cloud.damaged.joined(separator: ", ")). На телефоні нічого не змінено.")
                .font(.subheadline)
        }
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Надсилати й фото", isOn: $cloud.sendsPhotos).fontWeight(.semibold)
            Text("На фото видно квартиру й людей. Без них у сховищі будуть лише форма кімнат, розміри й налаштування.")
                .font(.subheadline).foregroundStyle(Color.quiet)
        }
        .padding(16)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        Button("Від'єднати телефон") { cloud.disconnect() }.buttonStyle(BigButton(kind: .quiet))
        Button("Стерти все у сховищі", role: .destructive) { asksErase = true }
            .frame(maxWidth: .infinity, minHeight: 44)
    }

    @ViewBuilder private var statusText: some View {
        switch cloud.status {
        case .idle: EmptyView()
        case .working: CloudProgress(progress: cloud.progress)
        case .done(let date):
            Label("Оновлено о \(date.formatted(date: .omitted, time: .shortened))", systemImage: "checkmark.circle")
        case .failed(let text): Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        }
    }
}

/// Додається до головного екрана: слухає посилання, зміни у квартирі й повернення в застосунок.
struct CloudHooks: ViewModifier {
    @EnvironmentObject private var store: FlatStore
    @EnvironmentObject private var cloud: Cloud
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onAppear { cloud.start(store) }
            .onChange(of: phase) { _, now in if now == .active { cloud.sync() } }
            .onChange(of: store.rooms) { cloud.soon() }
            .onChange(of: store.settings) { cloud.soon() }
            .onOpenURL { cloud.offered = CloudLink($0.absoluteString) }
            .alert("Під'єднати сховище?", isPresented: .init(get: { cloud.offered != nil }, set: { if !$0 { cloud.offered = nil } })) {
                Button("Під'єднати") { if let link = cloud.offered { cloud.connect(link) } }
                Button("Скасувати", role: .cancel) {}
            } message: {
                Text("Скани й план надсилатимуться на \(cloud.offered?.host ?? ""). Погоджуйтеся, лише якщо це ваше сховище.")
            }
    }
}
