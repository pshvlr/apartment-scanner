import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok   \(name)" : "FAIL \(name)")
    if !ok { failures += 1 }
}

// Рівна підлога 2 x 2 м із кроком 2 см.
var floor = Mesh()
let n = 101
for z in 0..<n { for x in 0..<n { floor.positions.append(SIMD3(Float(x) * 0.02, 0.01, Float(z) * 0.02)) } }
for z in 0..<(n - 1) {
    for x in 0..<(n - 1) {
        let i = UInt32(z * n + x), w = UInt32(n)
        floor.indices += [i, i + w, i + 1, i + 1, i + w, i + w + 1]
        floor.faceClasses += [2, 2]
    }
}

func area(_ m: Mesh) -> Float {
    var sum: Float = 0
    for f in 0..<m.triangleCount {
        let a = m.positions[Int(m.indices[f * 3])]
        let u = m.positions[Int(m.indices[f * 3 + 1])] - a
        let v = m.positions[Int(m.indices[f * 3 + 2])] - a
        sum += abs(u.x * v.z - u.z * v.x) / 2
    }
    return sum
}

let low = floor.simplified(grid: Quality.low.gridSize)
check(floor.simplified(grid: 0).triangleCount == floor.triangleCount, "висока якість не змінює сітку")
check(low.triangleCount < floor.triangleCount / 8, "низька якість сильно зменшує кількість полігонів")
check(abs(area(low) - 4) < 0.3, "площа підлоги майже не змінилась: \(area(low))")
check(low.faceClasses.count == low.triangleCount, "клас є в кожного полігона")
check(low.indices.allSatisfy { Int($0) < low.positions.count }, "індекси не виходять за межі")
check(low.positions.allSatisfy { abs($0.y - 0.01) < 0.0001 }, "підлога лишилась рівною")

let glb = try GLB.encode(low)
func word(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(glb[at + $1]) << (8 * $1) } }
check(word(0) == 0x4654_6C67 && word(4) == 2 && word(8) == glb.count, "заголовок GLB правильний")
let json = try JSONSerialization.jsonObject(with: glb[20..<(20 + word(12))]) as! [String: Any]
check((json["materials"] as! [[String: Any]])[0]["name"] as? String == "floor", "клас записано в матеріал")
check((try? GLB.encode(Mesh())) == nil, "порожня сітка дає помилку")

if CommandLine.arguments.count > 1 { try glb.write(to: URL(fileURLWithPath: CommandLine.arguments[1])) }
exit(failures == 0 ? 0 : 1)
