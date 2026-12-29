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
}
