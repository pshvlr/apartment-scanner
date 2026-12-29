import Foundation

/// Трикутна сітка у світових координатах: метри, вісь Y вгору.
struct Mesh {
    var positions: [SIMD3<Float>] = []
    /// По три індекси на трикутник.
    var indices: [UInt32] = []
    /// Клас поверхні на кожен трикутник, номери як в ARMeshClassification.
    var faceClasses: [UInt8] = []

    var triangleCount: Int { indices.count / 3 }

    /// Зливає вершини, що потрапили в одну клітинку, і прибирає вироджені та повторні трикутники.
    func simplified(grid: Float) -> Mesh {
        guard grid > 0, !positions.isEmpty else { return self }

        var clusterOfCell: [SIMD3<Int32>: UInt32] = [:]
        var sums: [SIMD3<Float>] = []
        var counts: [Float] = []
        var remap = [UInt32](repeating: 0, count: positions.count)

        for (i, p) in positions.enumerated() {
            let q = p / grid
            let cell = SIMD3<Int32>(
                Int32(q.x.rounded(.down)), Int32(q.y.rounded(.down)), Int32(q.z.rounded(.down)))
            if let c = clusterOfCell[cell] {
                sums[Int(c)] += p
                counts[Int(c)] += 1
                remap[i] = c
            } else {
                let c = UInt32(sums.count)
                clusterOfCell[cell] = c
                sums.append(p)
                counts.append(1)
                remap[i] = c
            }
        }

        var out = Mesh()
        out.positions = zip(sums, counts).map { $0 / $1 }
        var seen = Set<SIMD3<UInt32>>()
        for f in 0..<triangleCount {
            let a = remap[Int(indices[f * 3])]
            let b = remap[Int(indices[f * 3 + 1])]
            let c = remap[Int(indices[f * 3 + 2])]
            if a == b || b == c || a == c { continue }
            let s = [a, b, c].sorted()
            guard seen.insert(SIMD3(s[0], s[1], s[2])).inserted else { continue }
            out.indices += [a, b, c]
            out.faceClasses.append(faceClasses[f])
        }
        return out
    }

    /// Центр, нормаль і площа полігона.
    func face(_ f: Int) -> (center: SIMD3<Float>, normal: SIMD3<Float>, area: Float) {
        let a = positions[Int(indices[f * 3])]
        let b = positions[Int(indices[f * 3 + 1])]
        let c = positions[Int(indices[f * 3 + 2])]
        let u = b - a, v = c - a
        let n = SIMD3<Float>(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
        let l = (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot()
        return ((a + b + c) / 3, l > 0 ? n / l : .zero, l / 2)
    }

    /// Лишає тільки потрібні полігони і вершини, на які вони спираються.
    func filtered(_ keep: (Int) -> Bool) -> Mesh {
        var out = Mesh()
        var remap = [UInt32](repeating: .max, count: positions.count)
        for f in 0..<triangleCount where keep(f) {
            for j in 0..<3 {
                let old = Int(indices[f * 3 + j])
                if remap[old] == .max {
                    remap[old] = UInt32(out.positions.count)
                    out.positions.append(positions[old])
                }
                out.indices.append(remap[old])
            }
            out.faceClasses.append(faceClasses[f])
        }
        return out
    }

    mutating func append(_ other: Mesh) {
        let base = UInt32(positions.count)
        positions += other.positions
        indices += other.indices.map { $0 + base }
        faceClasses += other.faceClasses
    }

    func moved(by t: Placement) -> Mesh {
        guard !t.isIdentity else { return self }
        var out = self
        out.positions = positions.map(t.apply)
        return out
    }

    // MARK: Накладання сіток

    /// Клітинка 10 см разом із боком поверхні. Бік потрібен, бо тонка стіна між кімнатами має дві сторони.
    struct Patch: Hashable {
        var cell: SIMD3<Int32>
        var side: Int8
    }

    func patch(_ f: Int) -> Patch {
        let (c, n, _) = face(f)
        let q = c / 0.1
        let a = SIMD3<Float>(abs(n.x), abs(n.y), abs(n.z))
        let axis = a.x >= a.y && a.x >= a.z ? 0 : (a.y >= a.z ? 1 : 2)
        return Patch(
            cell: SIMD3(Int32(q.x.rounded(.down)), Int32(q.y.rounded(.down)), Int32(q.z.rounded(.down))),
            side: Int8(axis * 2 + (n[axis] < 0 ? 1 : 0)))
    }

    func patches() -> Set<Patch> {
        var out = Set<Patch>()
        for f in 0..<triangleCount { out.insert(patch(f)) }
        return out
    }

    /// Без того, що вже належить іншим кімнатам.
    func free(of claimed: Set<Patch>) -> Mesh {
        claimed.isEmpty ? self : filtered { !claimed.contains(patch($0)) }
    }

    /// Нова зйомка заміняє стару там, де вони збігаються. Решта старої лишається.
    func merged(over old: Mesh) -> Mesh {
        guard old.triangleCount > 0 else { return self }
        let mine = patches()
        var out = self
        out.append(old.filtered { !mine.contains(old.patch($0)) })
        return out
    }
}

extension Mesh {
    // MARK: Файл

    private static let magic: UInt32 = 0x4853_4D41

    func encoded() -> Data {
        var d = Data(capacity: 12 + positions.count * 12 + indices.count * 4 + faceClasses.count)
        func put(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        put(Self.magic); put(UInt32(positions.count)); put(UInt32(triangleCount))
        for p in positions { put(p.x.bitPattern); put(p.y.bitPattern); put(p.z.bitPattern) }
        for i in indices { put(i) }
        d.append(contentsOf: faceClasses)
        return d
    }

    enum FileError: Error { case damaged }

    init(encoded d: Data) throws {
        self.init()
        let bytes = [UInt8](d)
        func get(_ i: Int) -> UInt32 {
            bytes.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: i, as: UInt32.self)) }
        }
        guard bytes.count >= 12, get(0) == Self.magic else { throw FileError.damaged }
        let v = Int(get(4)), t = Int(get(8))
        guard bytes.count == 12 + v * 12 + t * 13 else { throw FileError.damaged }
        positions.reserveCapacity(v)
        for i in 0..<v {
            let at = 12 + i * 12
            positions.append(SIMD3(
                Float(bitPattern: get(at)), Float(bitPattern: get(at + 4)), Float(bitPattern: get(at + 8))))
        }
        let start = 12 + v * 12
        indices.reserveCapacity(t * 3)
        for i in 0..<(t * 3) { indices.append(get(start + i * 4)) }
        guard indices.allSatisfy({ $0 < UInt32(v) }) else { throw FileError.damaged }
        faceClasses = Array(bytes[(start + t * 12)...])
    }
}

/// Жорсткий рух: 16 чисел по стовпцях, як у simd_float4x4.
struct Placement: Codable, Equatable {
    var m: [Float]

    static let identity = Placement(m: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])
    var isIdentity: Bool { self == .identity }

    func apply(_ p: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(
            m[0] * p.x + m[4] * p.y + m[8] * p.z + m[12],
            m[1] * p.x + m[5] * p.y + m[9] * p.z + m[13],
            m[2] * p.x + m[6] * p.y + m[10] * p.z + m[14])
    }

    static func * (a: Placement, b: Placement) -> Placement {
        var out = [Float](repeating: 0, count: 16)
        for c in 0..<4 { for r in 0..<4 { for k in 0..<4 { out[c * 4 + r] += a.m[k * 4 + r] * b.m[c * 4 + k] } } }
        return Placement(m: out)
    }

    /// Обернений рух. Годиться лише для повороту зі зсувом.
    var inverse: Placement {
        var o = [Float](repeating: 0, count: 16)
        for c in 0..<3 { for r in 0..<3 { o[c * 4 + r] = m[r * 4 + c] } }
        for r in 0..<3 { o[12 + r] = -(o[r] * m[12] + o[4 + r] * m[13] + o[8 + r] * m[14]) }
        o[15] = 1
        return Placement(m: o)
    }
}
