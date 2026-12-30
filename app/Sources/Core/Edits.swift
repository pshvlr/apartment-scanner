import Foundation

/// Те, що людина вирішила про кімнату: назва, двері, вікна, дзеркала, розміри за рулеткою.
/// Лежить окремо від скану, тож правити це можна і на телефоні, і в хмарі.
struct RoomEdits: Codable, Equatable {
    var version = 1
    /// До якого скану належать координати. Після нової зйомки вони могли зсунутися.
    var scannedAt: Date
    var name: String
    var openings: [Opening]
    var tapes: [Tape]
    /// Внутрішні кути виступів, які насправді є шафами. Немає у файлах версії 0.5.
    var fills: [SIMD2<Float>]?

    /// Зводить дві копії, що розійшлися від спільної base. Змінене лише в одній береться звідти,
    /// змінене в обох лишається таким, як на телефоні.
    static func merge(base: RoomEdits?, phone: RoomEdits, cloud: RoomEdits) -> RoomEdits {
        var out = phone
        if let base, phone.name == base.name { out.name = cloud.name }
        // Хмарні правки до попереднього скану стали б не на свої місця.
        guard phone.scannedAt == cloud.scannedAt else { return out }
        out.openings = mergeLists(base?.openings, phone.openings, cloud.openings) { $0.id.uuidString }
        out.tapes = mergeLists(base?.tapes, phone.tapes, cloud.tapes, key: \.key)
        let fills = mergeLists(base.map { $0.fills ?? [] }, phone.fills ?? [], cloud.fills ?? []) { "\(Int(($0.x * 100).rounded())) \(Int(($0.y * 100).rounded()))" }
        out.fills = fills.isEmpty ? nil : fills
        return out
    }

    private static func mergeLists<T: Equatable>(_ base: [T]?, _ phone: [T], _ cloud: [T], key: (T) -> String) -> [T] {
        func find(_ list: [T], _ k: String) -> T? { list.first { key($0) == k } }
        var keys: [String] = []
        for k in (phone + cloud).map(key) where !keys.contains(k) { keys.append(k) }
        return keys.compactMap { k in
            let b = base.flatMap { find($0, k) }, p = find(phone, k), c = find(cloud, k)
            // Без спільної копії невідомо, хто що прибрав, тож лишаємо все.
            if base == nil { return p ?? c }
            return p == b ? c : p
        }
    }
}

extension Tape {
    /// Стіна, до якої належить розмір, з точністю до сантиметра.
    var key: String { [a.x, a.y, b.x, b.y].map { String(Int(($0 * 100).rounded())) }.joined(separator: " ") }
}

extension Room {
    var edits: RoomEdits {
        get { RoomEdits(scannedAt: updatedAt, name: name, openings: openings, tapes: tapes ?? [], fills: fills) }
        set { name = newValue.name; openings = newValue.openings; tapes = newValue.tapes.isEmpty ? nil : newValue.tapes; fills = newValue.fills }
    }
}

/// Налаштування, які можна змінити і в застосунку, і у файлі settings.json.
/// Адреси сервера, ключів і дозволу надсилати фото тут навмисно немає: їх змінює лише людина на телефоні.
struct AppSettings: Codable, Equatable {
    var quality: Quality = .medium
    /// Скільки фото робити за одну зйомку щонайбільше.
    var maxPhotos = 400
    /// Ближче за стільки метрів застосунок просить відійти від стіни.
    var closest: Float = 0.6
    /// Крутіше за стільки градусів просить дивитися на стіну прямо.
    var steepest: Float = 65
    /// Скільки секунд дати людині походити, перш ніж вести до незнятих місць.
    var quietSeconds: Double = 20
    var roomNames = ["Кухня", "Спальня", "Вітальня", "Коридор", "Ванна", "Туалет", "Дитяча", "Балкон"]

    init() {}

    /// Пропущене або зіпсоване значення не ламає решти, а число поза межами підтягується до них.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ old: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? old }
        quality = get(.quality, quality)
        maxPhotos = min(1000, max(20, get(.maxPhotos, maxPhotos)))
        closest = min(1.5, max(0.2, get(.closest, closest)))
        steepest = min(85, max(30, get(.steepest, steepest)))
        quietSeconds = min(120, max(0, get(.quietSeconds, quietSeconds)))
        let names = get(.roomNames, roomNames).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !names.isEmpty { roomNames = Array(names.prefix(30)) }
    }

    static func merge(base: AppSettings?, phone: AppSettings, cloud: AppSettings) -> AppSettings {
        let base = base ?? AppSettings()
        var out = phone
        func take<T: Equatable>(_ key: WritableKeyPath<AppSettings, T>) {
            if phone[keyPath: key] == base[keyPath: key] { out[keyPath: key] = cloud[keyPath: key] }
        }
        take(\.quality); take(\.maxPhotos); take(\.closest); take(\.steepest); take(\.quietSeconds); take(\.roomNames)
        return out
    }
}
