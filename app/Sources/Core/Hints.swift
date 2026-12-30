import Foundation

/// Підказка на екрані зйомки. Менший номер важливіший.
enum Hint: Int, Equatable {
    case tooFast, tooClose, tooSteep, turnLeft, turnRight, turnBack, aimAtGap, ceiling

    var title: String {
        switch self {
        case .tooFast: return "Рухайтеся повільніше"
        case .tooClose: return "Відійдіть від стіни"
        case .tooSteep: return "Дивіться на стіну прямо"
        case .turnLeft: return "Поверніться ліворуч"
        case .turnRight: return "Поверніться праворуч"
        case .turnBack: return "Поверніться назад"
        case .aimAtGap: return "Наведіть на жовте"
        case .ceiling: return "Наведіть на стелю"
        }
    }

    var details: String {
        switch self {
        case .tooFast: return "Інакше фото вийдуть змазаними"
        case .tooClose: return "Найкраще тримати 1–2 м"
        case .tooSteep: return "Збоку лідар лишає дірки"
        case .turnLeft, .turnRight, .turnBack: return "Там ще не знято"
        case .aimAtGap: return "Жовтим позначено, де немає полігонів"
        case .ceiling: return "Без неї не буде висоти кімнати"
        }
    }

    var symbol: String {
        switch self {
        case .tooFast: return "tortoise.fill"
        case .tooClose: return "arrow.down.backward.and.arrow.up.forward"
        case .tooSteep: return "viewfinder"
        case .turnLeft: return "arrow.left"
        case .turnRight: return "arrow.right"
        case .turnBack: return "arrow.uturn.down"
        case .aimAtGap: return "scope"
        case .ceiling: return "arrow.up"
        }
    }

    /// Куди повернутися, щоб побачити точку. forward і target у площині (x, z).
    static func direction(from eye: SIMD2<Float>, forward: SIMD2<Float>, to target: SIMD2<Float>) -> Hint {
        let d = target - eye
        let ahead = d.x * forward.x + d.y * forward.y
        let right = d.x * -forward.y + d.y * forward.x
        let a = atan2(right, ahead)
        if abs(a) < 0.5 { return .aimAtGap }
        if abs(a) > 2.4 { return .turnBack }
        return a > 0 ? .turnRight : .turnLeft
    }
}

/// Не дає підказкам блимати: нова має протриматися 0,7 с, показана висить щонайменше 1,5 с.
struct HintFilter {
    private(set) var shown: Hint?
    private var shownAt = -Double.infinity
    private var candidate: Hint?
    private var since = 0.0

    mutating func update(_ hint: Hint?, at time: Double) -> Hint? {
        if hint != candidate { candidate = hint; since = time }
        if candidate != shown, time - since >= 0.7, time - shownAt >= 1.5 {
            shown = candidate
            shownAt = time
        }
        return shown
    }
}
