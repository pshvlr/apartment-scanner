import CryptoKit
import Foundation

/// Сховище файлів: власний сервер, Dropbox чи будь-що інше, що вміє ці три дії.
/// Позначка версії (tag) змінюється з кожним записом файла.
protocol CloudDrive {
    func list() throws -> [String: String]
    func read(_ path: String) throws -> (data: Data, tag: String)
    /// Пише, лише якщо у сховищі досі версія `replacing` (nil: файла ще немає). Інакше CloudError.changed.
    func write(_ path: String, _ data: Data, replacing tag: String?) throws -> String
}

enum CloudError: Error, Equatable { case changed }

/// Квартира на телефоні очима синхронізації.
protocol LocalFlat: AnyObject {
    var rooms: [Room] { get }
    var settings: AppSettings { get }
    func mesh(of room: Room) throws -> Data
    func photo(_ file: String, of room: Room) throws -> Data
    /// Повертають false, якщо людина встигла щось змінити: тоді спробуємо наступного разу.
    func apply(_ new: AppSettings) -> Bool
    func apply(_ edits: RoomEdits, to room: Room) -> Bool
}

/// Що було після останньої вдалої синхронізації. Лежить на телефоні.
struct SyncState: Codable, Equatable {
    var tags: [String: String] = [:]
    var hashes: [String: String] = [:]
    var edits: [String: RoomEdits] = [:]
    var settings: AppSettings?
}

/// Файли в хмарі:
///   flat.json                 які кімнати є зараз
///   settings.json             налаштування, можна правити
///   rooms/<id>/edits.json     назва, двері, вікна, рулетка, можна правити
///   rooms/<id>/room.json      виміряне телефоном, лише читати
///   rooms/<id>/mesh.bin       сітка, лише читати
///   rooms/<id>/photos/*.jpg   лише якщо людина дозволила
///
/// Телефон ніколи нічого не видаляє в хмарі, а хмара не може видалити скан із телефона.
struct CloudSync {
    let drive: CloudDrive
    var sendsPhotos = false
    private(set) var state: SyncState
    /// Файли з хмари, які не вдалося прочитати. Їх не перезаписуємо.
    private(set) var damaged: [String] = []
    /// Скільки файлів уже готово і скільки всього. Викликається з потоку синхронізації.
    var onProgress: ((Int, Int) -> Void)?

    init(drive: CloudDrive, state: SyncState = .init(), sendsPhotos: Bool = false) {
        self.drive = drive; self.state = state; self.sendsPhotos = sendsPhotos
    }

    private struct Index: Codable {
        struct Item: Codable { var id: String, name: String }
        var version = 1
        var rooms: [Item]
    }

    mutating func run(_ flat: LocalFlat) throws {
        damaged = []
        var remote = try drive.list()
        let rooms = flat.rooms
        let photos = !sendsPhotos ? 0 : rooms.reduce(0) { sum, room in
            sum + room.photos.filter { remote["rooms/\(room.id)/\($0.file)"] == nil }.count
        }
        let total = 2 + rooms.count * 3 + photos
        var done = 0
        let report = onProgress
        func step() { done += 1; report?(done, total) }
        report?(0, total)
        let base = state.settings, phone = flat.settings
        if let new = try share("settings.json", phone, base, &remote, merge: AppSettings.merge) {
            if new == phone || flat.apply(new) { state.settings = new } else { state.tags["settings.json"] = nil }
        }
        step()
        // Спершу легкі правки всіх кімнат, потім важкі сітки й фото.
        for room in rooms {
            let path = "rooms/\(room.id)/edits.json"
            if let new = try share(path, room.edits, state.edits[room.id], &remote, merge: RoomEdits.merge) {
                if new == room.edits || flat.apply(new, to: room) { state.edits[room.id] = new } else { state.tags[path] = nil }
            }
            step()
        }
        for room in rooms {
            let folder = "rooms/\(room.id)/"
            if sendsPhotos {
                for photo in room.photos where remote[folder + photo.file] == nil {
                    _ = try drive.write(folder + photo.file, flat.photo(photo.file, of: room), replacing: nil)
                    step()
                }
            }
            try send(folder + "mesh.bin", flat.mesh(of: room), remote)
            step()
            // Останнім, щоб room.json завжди описував сітку, яка вже на місці.
            try send(folder + "room.json", Self.encode(room), remote)
            step()
        }
        try send("flat.json", Self.encode(Index(rooms: flat.rooms.map { .init(id: $0.id, name: $0.name) })), remote)
        step()
    }

    /// Файл, який правлять обидві сторони. Повертає спільну версію або nil, якщо хмарна зіпсована.
    private mutating func share<T: Codable & Equatable>(
        _ path: String, _ phone: T, _ base: T?, _ remote: inout [String: String], merge: (T?, T, T) -> T
    ) throws -> T? {
        for attempt in 0..<3 {
            var cloud: T?, tag = remote[path]
            if tag != nil {
                if let base, tag == state.tags[path] {
                    cloud = base
                } else {
                    let file = try drive.read(path)
                    tag = file.tag
                    guard let value = try? JSONDecoder().decode(T.self, from: file.data) else {
                        damaged.append(path)
                        return nil
                    }
                    cloud = value
                }
            }
            let new = cloud.map { merge(base, phone, $0) } ?? phone
            if new == cloud { state.tags[path] = tag; return new }
            do {
                state.tags[path] = try drive.write(path, Self.encode(new), replacing: tag)
                return new
            } catch CloudError.changed where attempt < 2 {
                // Поки ми думали, файл змінили: читаємо наново і зводимо ще раз.
                remote = try drive.list()
                state.tags[path] = nil
            }
        }
        throw CloudError.changed
    }

    /// Файл, який пише лише телефон.
    private mutating func send(_ path: String, _ data: Data, _ remote: [String: String]) throws {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if remote[path] != nil, state.hashes[path] == hash { return }
        _ = try drive.write(path, data, replacing: remote[path])
        state.hashes[path] = hash
    }

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(value)
    }
}
