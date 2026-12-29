import Foundation

/// Якість скану: наскільки дрібні полігони і як часто робити фото.
enum Quality: String, CaseIterable, Identifiable, Codable {
    case low, medium, high

    var id: String { rawValue }

    /// Розмір клітинки спрощення сітки в метрах. 0 означає сітку лідара без змін.
    var gridSize: Float {
        switch self {
        case .low: return 0.08
        case .medium: return 0.04
        case .high: return 0
        }
    }

    var photoWidth: Int {
        switch self {
        case .low: return 960
        case .medium: return 1440
        case .high: return 1920
        }
    }

    /// Нове фото робиться, коли телефон змістився на стільки метрів...
    var photoDistance: Float {
        switch self {
        case .low: return 0.8
        case .medium: return 0.5
        case .high: return 0.35
        }
    }

    /// ...або повернувся на стільки радіанів.
    var photoAngle: Float {
        switch self {
        case .low: return 35 * .pi / 180
        case .medium: return 25 * .pi / 180
        case .high: return 18 * .pi / 180
        }
    }

    var title: String {
        switch self {
        case .low: return "Низька"
        case .medium: return "Середня"
        case .high: return "Висока"
        }
    }

    var details: String {
        switch self {
        case .low: return "Полігони близько 8 см, мало фото. Для проби."
        case .medium: return "Полігони близько 4 см. Вистачає для плану й прогулянки."
        case .high: return "Усі полігони лідара, найбільше фото. Файл буде великим."
        }
    }
}
