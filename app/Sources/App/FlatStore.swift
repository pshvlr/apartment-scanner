import Foundation

/// Квартира на диску: Application Support/flat/rooms/<id>/{room.json, mesh.bin, photos/}.
final class FlatStore: ObservableObject {
    @Published private(set) var rooms: [Room] = []
    @Published var settings: AppSettings {
        didSet { if settings != oldValue { try? CloudSync.encode(settings).write(to: settingsFile, options: .atomic) } }
    }

    private let root: URL
    private var settingsFile: URL { root.appendingPathComponent("settings.json") }

    init() {
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("flat")
        if let data = try? Data(contentsOf: root.appendingPathComponent("settings.json")),
            let saved = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = saved
        } else {
            settings = AppSettings()
            // До версії 0.4 тут була лише якість.
            if let old = UserDefaults.standard.string(forKey: "quality").flatMap(Quality.init) { settings.quality = old }
        }
        try? FileManager.default.createDirectory(
            at: root.appendingPathComponent("rooms"), withIntermediateDirectories: true)
        reload()
        remeasure()
    }

    /// Кімнати з версії 0.2 не мають контуру, дверей і вікон. Рахуємо їх зі збереженої сітки, знімати наново не треба.
    private func remeasure() {
        let old = rooms.filter { $0.outline == nil && !$0.photos.isEmpty }
        guard !old.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            for room in old {
                guard let mesh = try? mesh(room), mesh.triangleCount > 0 else { continue }
                let shape = RoomShape.find(in: mesh, eyes: room.photos.map(\.eye))
                DispatchQueue.main.sync {
                    // Поки рахували, кімнату могли перейменувати, дозняти або видалити.
                    guard var now = try? Self.read(folder(room.id)), now.updatedAt == room.updatedAt else { return }
                    now.take(shape)
                    now.outline = now.outline ?? []
                    try? write(now)
                    reload()
                }
            }
        }
    }

    func reload() {
        let list = (try? FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("rooms"), includingPropertiesForKeys: nil)) ?? []
        rooms = list.compactMap { try? Self.read($0) }.sorted { $0.name < $1.name }
    }

    // MARK: Файли кімнати (можна викликати з будь-якого потоку)

    func folder(_ id: String) -> URL { root.appendingPathComponent("rooms/\(id)") }
    func mapFile(_ space: Int) -> URL { root.appendingPathComponent("space-\(space).map") }

    private static func read(_ folder: URL) throws -> Room {
        try JSONDecoder().decode(Room.self, from: Data(contentsOf: folder.appendingPathComponent("room.json")))
    }

    func mesh(_ room: Room) throws -> Mesh {
        let file = folder(room.id).appendingPathComponent("mesh.bin")
        guard FileManager.default.fileExists(atPath: file.path) else { return Mesh() }
        return try Mesh(encoded: Data(contentsOf: file))
    }

    func write(_ room: Room, mesh: Mesh? = nil) throws {
        let folder = folder(room.id)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("photos"), withIntermediateDirectories: true)
        if let mesh {
            try mesh.encoded().write(to: folder.appendingPathComponent("mesh.bin"), options: .atomic)
        }
        try JSONEncoder().encode(room).write(to: folder.appendingPathComponent("room.json"), options: .atomic)
    }

    /// Фото, які лишилися від перерваної зйомки і нікому не належать.
    func removeOrphanPhotos(of room: Room) {
        let known = Set(room.photos.map(\.file))
        let photos = folder(room.id).appendingPathComponent("photos")
        for url in (try? FileManager.default.contentsOfDirectory(at: photos, includingPropertiesForKeys: nil)) ?? []
        where !known.contains("photos/\(url.lastPathComponent)") {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: Дії

    func delete(_ room: Room) {
        try? FileManager.default.removeItem(at: folder(room.id))
        if !rooms.contains(where: { $0.space == room.space && $0.id != room.id }) {
            try? FileManager.default.removeItem(at: mapFile(room.space))
        }
        reload()
    }

    func rename(_ room: Room, to name: String) {
        var room = room
        room.name = name
        try? write(room)
        reload()
    }

    func update(_ room: Room) {
        try? write(room)
        reload()
    }

    /// Правки зі сховища. Не бере їх, якщо кімнату тим часом змінили або дозняли.
    func take(_ edits: RoomEdits, for old: Room) -> Bool {
        guard var now = try? Self.read(folder(old.id)), now.edits == old.edits else { return false }
        now.edits = edits
        guard (try? write(now)) != nil else { return false }
        reload()
        return true
    }

    var newSpace: Int { (rooms.map(\.space).max() ?? -1) + 1 }

    /// Місце, у якому найбільше кімнат: до нього додаємо нові.
    var mainSpace: Int? {
        Dictionary(grouping: rooms, by: \.space).max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key
    }

    // MARK: Скан для переглядача і надсилання

    /// Складає кімнати в одну папку зі scan.json, mesh.glb і photos/.
    func export(_ rooms: [Room], quality: Quality) throws -> URL {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: out.appendingPathComponent("photos"), withIntermediateDirectories: true)
        var all = Mesh()
        var raw = 0
        var photos: [ScanInfo.Photo] = []
        for room in rooms {
            let mesh = try mesh(room)
            raw += mesh.triangleCount
            // Спрощуємо кожну кімнату окремо, щоб два боки тонкої стіни не злиплися.
            all.append(mesh.simplified(grid: quality.gridSize).moved(by: room.placement))
            for var photo in room.photos {
                let source = folder(room.id).appendingPathComponent(photo.file)
                photo.file = String(format: "photos/%04d.jpg", photos.count + 1)
                photo.transform = (room.placement * Placement(m: photo.transform)).m
                try FileManager.default.linkItem(at: source, to: out.appendingPathComponent(photo.file))
                photos.append(photo)
            }
        }
        try GLB.encode(all).write(to: out.appendingPathComponent("mesh.glb"))
        let info = ScanInfo(
            quality: quality, createdAt: rooms.map(\.updatedAt).max() ?? Date(),
            rawTriangles: raw, triangles: all.triangleCount, photos: photos, rooms: rooms.map(\.info))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(info).write(to: out.appendingPathComponent("scan.json"))
        return out
    }
}

/// Готові zip у «Документах»: скани версії 0.1.
enum OldScans {
    static func list() -> [URL] {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "zip" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func sizeText(_ url: URL) -> String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

/// Пакує папку в zip у тимчасовій папці. Система сама вміє zip, тож сторонні бібліотеки не потрібні.
func packZip(_ folder: URL, name: String) throws -> URL {
    let clean = name.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "-")
    let target = FileManager.default.temporaryDirectory.appendingPathComponent("\(clean).zip")
    try? FileManager.default.removeItem(at: target)
    var coordinatorError: NSError?
    var copyError: Error?
    NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinatorError) { zip in
        do { try FileManager.default.copyItem(at: zip, to: target) } catch { copyError = error }
    }
    if let error = coordinatorError ?? copyError { throw error }
    return target
}
