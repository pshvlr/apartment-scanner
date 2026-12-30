import Foundation

/// Контур кімнати за стелею. Її не затуляють меблі, а стіна над дверима відділяє кімнату від сусідньої,
/// тож форма виходить правильною і тоді, коли крізь відчинені двері видно далі.
///
/// Усе в осях кімнати (x, z). Кути йдуть від лівого верхнього за годинниковою стрілкою, якщо z дивиться вниз.
struct Outline {
    struct Face {
        var x: Float, y: Float, z: Float  // y від підлоги
        var nx: Float, ny: Float, nz: Float
        var area: Float
        var kind: UInt8
    }

    private static let step: Float = 0.05

    private(set) var points: [SIMD2<Float>] = []

    // MARK: Карта клітинками 5 см

    private struct Grid {
        let w: Int, h: Int
        var on: [Bool]

        init(_ w: Int, _ h: Int) { self.w = w; self.h = h; on = .init(repeating: false, count: w * h) }
        subscript(_ x: Int, _ y: Int) -> Bool {
            get { x >= 0 && y >= 0 && x < w && y < h && on[y * w + x] }
            set { if x >= 0, y >= 0, x < w, y < h { on[y * w + x] = newValue } }
        }

        /// Розширює (value = true) або звужує (value = false) плями на r клітинок.
        func spread(_ r: Int, _ value: Bool) -> Grid {
            var a = self, b = self
            for y in 0..<h { for x in 0..<w where on[y * w + x] == value {
                for i in max(0, x - r)...min(w - 1, x + r) { a.on[y * w + i] = value }
            } }
            b.on = a.on
            for y in 0..<h { for x in 0..<w where a.on[y * w + x] == value {
                for j in max(0, y - r)...min(h - 1, y + r) { b.on[j * w + x] = value }
            } }
            return b
        }
        func closed(_ r: Int) -> Grid { spread(r, true).spread(r, false) }
        func opened(_ r: Int) -> Grid { spread(r, false).spread(r, true) }

        /// Номери зв'язних плям зі значенням value, −1 поза ними.
        func parts(_ value: Bool) -> (labels: [Int], sizes: [Int]) {
            var labels = [Int](repeating: -1, count: w * h), sizes: [Int] = []
            for start in 0..<(w * h) where on[start] == value && labels[start] < 0 {
                var stack = [start], size = 0
                labels[start] = sizes.count
                while let c = stack.popLast() {
                    size += 1
                    let x = c % w, y = c / w
                    for (i, j) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
                    where i >= 0 && j >= 0 && i < w && j < h {
                        let n = j * w + i
                        if on[n] == value, labels[n] < 0 { labels[n] = sizes.count; stack.append(n) }
                    }
                }
                sizes.append(size)
            }
            return (labels, sizes)
        }
    }

    /// - faces: полігони в осях кімнати, eyes: де стояла людина.
    init?(faces: [Face], height: Float, eyes: [SIMD2<Float>]) {
        let s = Self.step
        let ceiling = faces.filter { $0.ny < -0.8 && abs($0.y - height) < 0.12 }
        guard !ceiling.isEmpty, !eyes.isEmpty else { return nil }
        let x0 = (ceiling.map(\.x).min() ?? 0) - 0.6, z0 = (ceiling.map(\.z).min() ?? 0) - 0.6
        let w = Int(((ceiling.map(\.x).max() ?? 0) - x0 + 0.6) / s) + 1
        let h = Int(((ceiling.map(\.z).max() ?? 0) - z0 + 0.6) / s) + 1
        guard w * h < 1_000_000 else { return nil }
        func cell(_ x: Float, _ z: Float) -> (Int, Int) {
            (Int(((x - x0) / s).rounded(.down)), Int(((z - z0) / s).rounded(.down)))
        }

        var roof = Grid(w, h), wall = Grid(w, h)
        for f in ceiling { let (i, j) = cell(f.x, f.z); roof[i, j] = true }
        // Вище дверей стіна суцільна.
        for f in faces where abs(f.ny) < 0.5 && f.y > min(2.12, height - 0.3) && f.y < height - 0.08 {
            let (i, j) = cell(f.x, f.z)
            wall[i, j] = true
        }
        roof = roof.closed(4)
        wall = wall.closed(1)
        var room = roof
        for i in room.on.indices where wall.on[i] { room.on[i] = false }
        let (labels, sizes) = room.parts(true)
        guard !sizes.isEmpty else { return nil }
        var votes = [Int](repeating: 0, count: sizes.count)
        for e in eyes {
            let (i, j) = cell(e.x, e.y)
            if i >= 0, j >= 0, i < w, j < h, labels[j * w + i] >= 0 { votes[labels[j * w + i]] += 1 }
        }
        guard let most = votes.max(), most > 0, let mine = votes.firstIndex(of: most) else { return nil }
        for i in room.on.indices { room.on[i] = labels[i] == mine }
        // Люстри й дрібні пропуски.
        let gaps = room.parts(false)
        for i in room.on.indices where gaps.labels[i] >= 0 && gaps.labels[i] != gaps.labels[0]
            && Float(gaps.sizes[gaps.labels[i]]) * s * s < 1 { room.on[i] = true }
        room = room.closed(3).opened(4)
        guard Float(room.on.filter { $0 }.count) * s * s > 0.7 else { return nil }

        let xs = Self.lines(room, vertical: true), zs = Self.lines(room, vertical: false)
        guard xs.count > 1, zs.count > 1 else { return nil }
        var inside = [[Bool]](repeating: .init(repeating: false, count: xs.count - 1), count: zs.count - 1)
        for j in 0..<(zs.count - 1) { for i in 0..<(xs.count - 1) {
            let a = Int(xs[i].rounded()), b = Int(xs[i + 1].rounded())
            let c = Int(zs[j].rounded()), d = Int(zs[j + 1].rounded())
            var hit = 0
            for y in c..<d { for x in a..<b where room[x, y] { hit += 1 } }
            inside[j][i] = hit * 2 > (b - a) * (d - c)
        } }
        let px = xs.map { $0 * s + x0 }, pz = zs.map { $0 * s + z0 }
        let walls = faces.filter { abs($0.ny) < 0.35 && $0.y > 0.1 }
        Self.dropGhosts(&inside, px, pz, walls, eyes)
        guard Self.evidence(inside, px, pz, walls, all: inside) > 0.6 else { return nil }

        var corners = Self.trace(inside).map { SIMD2(px[$0.0], pz[$0.1]) }
        guard corners.count >= 4 else { return nil }
        Self.refine(&corners, walls)
        points = corners
    }

    // MARK: Кроки

    /// Прямі ділянки краю плями щонайменше 30 см завдовжки, у клітинках.
    private static func lines(_ g: Grid, vertical: Bool) -> [Float] {
        let n = vertical ? g.w : g.h, m = vertical ? g.h : g.w
        func at(_ i: Int, _ k: Int) -> Bool { vertical ? g[i, k] : g[k, i] }
        var found: [(at: Float, length: Float)] = []
        for rising in [true, false] {
            var count = [Float](repeating: 0, count: n + 1)
            for i in 0...n { for k in 0..<m where at(i, k) != at(i - 1, k) && at(i, k) == rising { count[i] += 1 } }
            while true {
                func near(_ i: Int) -> ClosedRange<Int> { max(0, i - 2)...min(n, i + 2) }
                let sums = (0...n).map { near($0).reduce(Float(0)) { $0 + count[$1] } }
                guard let best = sums.max(), best * step >= 0.3, let i = sums.firstIndex(of: best) else { break }
                let r = near(i)
                found.append((r.reduce(Float(0)) { $0 + count[$1] * Float($1) } / best, best))
                for k in r { count[k] = 0 }
            }
        }
        found.sort { $0.at < $1.at }
        var out: [(at: Float, length: Float)] = []
        for f in found {
            if let last = out.last, f.at - last.at < 3 {
                if f.length > last.length { out[out.count - 1] = f }
            } else {
                out.append(f)
            }
        }
        return out.map(\.at)
    }

    /// Яку частку краю клітинок підтверджують полігони стін.
    private static func evidence(
        _ part: [[Bool]], _ xs: [Float], _ zs: [Float], _ walls: [Face], all: [[Bool]]
    ) -> Float {
        var total: Float = 0, proven: Float = 0
        func has(_ j: Int, _ i: Int) -> Bool { all.indices.contains(j) && all[j].indices.contains(i) && all[j][i] }
        func add(_ axis: Int, _ p: Float, _ lo: Float, _ hi: Float, _ sign: Float) {
            var seen = Set<Int>()
            for f in walls {
                let n = axis == 0 ? f.nx : f.nz, o = ((axis == 0 ? f.x : f.z) - p) * sign, a = axis == 0 ? f.z : f.x
                if n * sign > 0.9, o < 0.15, o > -0.25, a > lo, a < hi { seen.insert(Int((a - lo) / 0.1)) }
            }
            total += hi - lo
            proven += min(hi - lo, Float(seen.count) * 0.1)
        }
        for j in part.indices { for i in part[j].indices where part[j][i] {
            if !has(j, i - 1) { add(0, xs[i], zs[j], zs[j + 1], 1) }
            if !has(j, i + 1) { add(0, xs[i + 1], zs[j], zs[j + 1], -1) }
            if !has(j - 1, i) { add(1, zs[j], xs[i], xs[i + 1], 1) }
            if !has(j + 1, i) { add(1, zs[j + 1], xs[i], xs[i + 1], -1) }
        } }
        return total > 0 ? proven / total : 0
    }

    /// Прибирає виступи без стін, де ніхто не стояв: це відображення в непозначеному дзеркалі.
    private static func dropGhosts(
        _ inside: inout [[Bool]], _ xs: [Float], _ zs: [Float], _ walls: [Face], _ eyes: [SIMD2<Float>]
    ) {
        let rows = inside.count, columns = inside[0].count
        var stood = [[Bool]](repeating: .init(repeating: false, count: columns), count: rows)
        for e in eyes {
            for j in 0..<rows where e.y > zs[j] && e.y <= zs[j + 1] {
                for i in 0..<columns where e.x > xs[i] && e.x <= xs[i + 1] { stood[j][i] = true }
            }
        }
        func cutOne() -> Bool {
            for (axis, cuts) in [(0, columns), (1, rows)] where cuts > 1 {
                for cut in 1..<cuts {
                    var seen = [[Bool]](repeating: .init(repeating: false, count: columns), count: rows)
                    var pieces: [[(Int, Int)]] = []
                    for j in 0..<rows { for i in 0..<columns where inside[j][i] && !seen[j][i] {
                        var stack = [(j, i)], piece: [(Int, Int)] = []
                        seen[j][i] = true
                        while let (b, a) = stack.popLast() {
                            piece.append((b, a))
                            for (d, c) in [(b - 1, a), (b + 1, a), (b, a - 1), (b, a + 1)]
                            where d >= 0 && c >= 0 && d < rows && c < columns && inside[d][c] && !seen[d][c] {
                                let crosses = axis == 0
                                    ? (a != c && max(a, c) == cut) : (b != d && max(b, d) == cut)
                                if !crosses { seen[d][c] = true; stack.append((d, c)) }
                            }
                        }
                        pieces.append(piece)
                    } }
                    guard pieces.count > 1 else { continue }
                    for piece in pieces where !piece.contains(where: { stood[$0.0][$0.1] }) {
                        var part = [[Bool]](repeating: .init(repeating: false, count: columns), count: rows)
                        for (j, i) in piece { part[j][i] = true }
                        if evidence(part, xs, zs, walls, all: inside) < 0.35 {
                            for (j, i) in piece { inside[j][i] = false }
                            return true
                        }
                    }
                }
            }
            return false
        }
        while cutOne() {}
    }

    /// Обходить найбільшу пляму клітинок. Повертає лише справжні кути: номери ліній (x, z).
    private static func trace(_ inside: [[Bool]]) -> [(Int, Int)] {
        struct Node: Hashable { var x: Int, z: Int }
        func has(_ j: Int, _ i: Int) -> Bool { inside.indices.contains(j) && inside[j].indices.contains(i) && inside[j][i] }
        var next: [Node: [Node]] = [:]
        for j in inside.indices { for i in inside[j].indices where inside[j][i] {
            if !has(j - 1, i) { next[Node(x: i, z: j), default: []].append(Node(x: i + 1, z: j)) }
            if !has(j, i + 1) { next[Node(x: i + 1, z: j), default: []].append(Node(x: i + 1, z: j + 1)) }
            if !has(j + 1, i) { next[Node(x: i + 1, z: j + 1), default: []].append(Node(x: i, z: j + 1)) }
            if !has(j, i - 1) { next[Node(x: i, z: j + 1), default: []].append(Node(x: i, z: j)) }
        } }
        var best: [Node] = [], bestArea = 0
        for start in next.keys.sorted(by: { ($0.z, $0.x) < ($1.z, $1.x) }) {
            while next[start]?.isEmpty == false {
                var loop = [start], at = next[start]!.removeLast()
                while at != start, let to = next[at]?.popLast() { loop.append(at); at = to }
                let n = loop.count
                var area = 0
                for k in 0..<n { let a = loop[k], b = loop[(k + 1) % n]; area += a.x * b.z - b.x * a.z }
                if abs(area) > bestArea { bestArea = abs(area); best = loop }
            }
        }
        let n = best.count
        return (0..<n).filter { k in
            let a = best[(k + n - 1) % n], b = best[k], c = best[(k + 1) % n]
            return !(a.x == b.x && b.x == c.x) && !(a.z == b.z && b.z == c.z)
        }.map { (best[$0].x, best[$0].z) }
    }

    /// Ставить кожен край точно на площину стіни.
    private static func refine(_ corners: inout [SIMD2<Float>], _ walls: [Face]) {
        let old = corners, n = old.count
        for k in 0..<n {
            let a = old[k], b = old[(k + 1) % n], axis = abs(a.x - b.x) < 1e-4 ? 0 : 1
            // Нормаль усередину: (−dz, dx).
            let sign: Float = axis == 0 ? (b.y > a.y ? -1 : 1) : (b.x > a.x ? 1 : -1)
            let lo = min(a[1 - axis], b[1 - axis]), hi = max(a[1 - axis], b[1 - axis])
            var near: [(at: Float, area: Float)] = [], sure: [(at: Float, area: Float)] = []
            for f in walls where (axis == 0 ? f.nx : f.nz) * sign > 0.95 {
                let p = axis == 0 ? f.x : f.z, along = axis == 0 ? f.z : f.x, o = (p - a[axis]) * sign
                guard along > lo, along < hi, o < 0.12, o > -0.25 else { continue }
                if o > -0.16 { near.append((p, f.area)) }
                if f.kind == 1 { sure.append((p, f.area)) }
            }
            // Клас «стіна» важливіший: він не плутає стіну зі шторою.
            let used = sure.reduce(0) { $0 + $1.area } > 0.4 ? sure : near
            guard used.reduce(0, { $0 + $1.area }) > 0.15 else { continue }
            var bins: [Int: Float] = [:]
            for f in used { bins[Int((f.at / 0.02).rounded()), default: 0] += f.area }
            func sum(_ i: Int) -> Float { (bins[i - 1] ?? 0) + (bins[i] ?? 0) + (bins[i + 1] ?? 0) }
            guard let peak = bins.keys.max(by: { (sum($0), $0) < (sum($1), $1) }) else { continue }
            let on = used.filter { abs($0.at - Float(peak) * 0.02) < 0.04 }
            let at = on.reduce(0) { $0 + $1.at * $1.area } / on.reduce(0) { $0 + $1.area }
            corners[k][axis] = at
            corners[(k + 1) % n][axis] = at
        }
    }

    // MARK: Двері й вікна

    struct Gap: Equatable {
        var edge: Int
        /// Уздовж краю від меншої координати.
        var from: Float, to: Float
        var y0: Float, y1: Float
        var isWindow: Bool
    }

    static func gaps(_ corners: [SIMD2<Float>], _ faces: [Face], height: Float) -> [Gap] {
        let s = step, n = corners.count
        var out: [Gap] = []
        for k in 0..<n {
            let a = corners[k], b = corners[(k + 1) % n], axis = abs(a.x - b.x) < abs(a.y - b.y) ? 0 : 1
            let sign: Float = axis == 0 ? (b.y > a.y ? -1 : 1) : (b.x > a.x ? 1 : -1)
            let lo = min(a[1 - axis], b[1 - axis]), length = abs(a[1 - axis] - b[1 - axis])
            let columns = max(1, Int((length / s).rounded())), rows = Int(2.4 / s)
            var cover = Grid(columns, rows), door = Grid(columns, rows), glass = Grid(columns, rows)
            var ground = [Bool](repeating: false, count: columns)
            for f in faces {
                let along = (axis == 0 ? f.z : f.x) - lo, o = ((axis == 0 ? f.x : f.z) - a[axis]) * sign
                guard along > 0, along < length, o > -0.45, o < 0.25 else { continue }
                let i = min(columns - 1, Int(along / s)), j = min(rows - 1, max(0, Int(f.y / s)))
                if abs(f.ny) < 0.5, f.y > 0 {
                    if abs(o) < 0.12 {
                        cover[i, j] = true
                        if f.kind == 7, o < 0.06 { door[i, j] = true }
                    }
                    if f.kind == 6 { glass[i, j] = true }
                }
                // Підлога на лінії стіни: там прохід, а не шафа.
                if abs(o) < 0.15, abs(f.y) < 0.08 {
                    for q in max(0, i - 2)...min(columns - 1, i + 2) { ground[q] = true }
                }
            }
            cover = cover.closed(1)
            // Над дверима є стіна. Де її немає, там просто ще не знято або шафа з дзеркалом.
            func hasLintel(_ d: Range<Int>) -> Bool { d.reduce(Float(0)) { $0 + share(cover, $1, 2.1, 2.3) } > 0.22 * Float(d.count) }
            func share(_ g: Grid, _ i: Int, _ y0: Float, _ y1: Float) -> Float {
                let r = Int(y0 / s)..<Int(y1 / s)
                return Float(r.filter { g[i, $0] }.count) / Float(r.count)
            }
            var doors = runs((0..<columns).map { ground[$0] && share(cover, $0, 0.3, 1.8) < 0.35 }, 2)
                + runs((0..<columns).map { share(door, $0, 0.3, 1.8) > 0.4 }, 2)
            doors = doors.filter { let l = Float($0.count) * s; return l >= 0.5 && l <= 2.4 && hasLintel($0) }
                .sorted { $0.lowerBound < $1.lowerBound }
            var joined: [Range<Int>] = []
            for d in doors {
                if let last = joined.last, d.lowerBound <= last.upperBound + 2,
                    Float(max(d.upperBound, last.upperBound) - last.lowerBound) * s < 2.4 {
                    joined[joined.count - 1] = last.lowerBound..<max(d.upperBound, last.upperBound)
                } else {
                    joined.append(d)
                }
            }
            for d in joined {
                out.append(Gap(
                    edge: k, from: Float(d.lowerBound) * s, to: min(length, Float(d.upperBound) * s),
                    y0: 0, y1: min(2.05, height), isWindow: false))
            }
            for r in runs((0..<columns).map { share(glass, $0, 0.9, 2) > 0.25 }, 4) where Float(r.count) * s >= 0.4 {
                let shared = joined.reduce(0) { $0 + max(0, min($1.upperBound, r.upperBound) - max($1.lowerBound, r.lowerBound)) }
                if Float(shared) > Float(r.count) * 0.6 { continue }
                let seen = (0..<rows).filter { j in r.filter { glass[$0, j] }.count * 4 > r.count }
                out.append(Gap(
                    edge: k, from: Float(r.lowerBound) * s, to: min(length, Float(r.upperBound) * s),
                    y0: Float(seen.first ?? 17) * s, y1: Float((seen.last ?? 43) + 1) * s, isWindow: true))
            }
        }
        return out
    }

    /// Суцільні ділянки, пропуски до 2·gap клітинок не рахуються.
    private static func runs(_ on: [Bool], _ gap: Int) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var i = 0
        while i < on.count {
            guard on[i] else { i += 1; continue }
            var j = i
            while j < on.count, on[j] { j += 1 }
            if let last = out.last, i - last.upperBound <= 2 * gap { out[out.count - 1] = last.lowerBound..<j } else { out.append(i..<j) }
            i = j
        }
        return out
    }
}
