import Foundation

/// Записує сітку у стандартний файл .glb, окремий матеріал на кожен клас поверхні.
enum GLB {
    static let classNames = ["none", "wall", "floor", "ceiling", "table", "seat", "window", "door", "mirror"]
    static let classColors: [[Double]] = [
        [0.55, 0.62, 0.72, 1], [0.93, 0.94, 0.96, 1], [0.70, 0.80, 0.93, 1], [0.45, 0.60, 0.82, 1],
        [1.00, 0.74, 0.62, 1], [1.00, 0.58, 0.43, 1], [0.55, 0.92, 0.88, 1], [1.00, 0.86, 0.48, 1],
        [0.37, 0.72, 1.00, 1],
    ]

    enum Failure: Error { case emptyMesh }

    static func encode(_ mesh: Mesh) throws -> Data {
        guard mesh.triangleCount > 0 else { throw Failure.emptyMesh }

        var bin = Data()
        var lo = SIMD3<Float>(repeating: .infinity)
        var hi = SIMD3<Float>(repeating: -.infinity)
        for p in mesh.positions {
            for axis in 0..<3 {
                lo[axis] = min(lo[axis], p[axis])
                hi[axis] = max(hi[axis], p[axis])
                append(p[axis].bitPattern, to: &bin)
            }
        }

        var views: [[String: Any]] = [
            ["buffer": 0, "byteOffset": 0, "byteLength": bin.count, "target": 34962]
        ]
        var accessors: [[String: Any]] = [[
            "bufferView": 0, "componentType": 5126, "count": mesh.positions.count, "type": "VEC3",
            "min": [Double(lo.x), Double(lo.y), Double(lo.z)],
            "max": [Double(hi.x), Double(hi.y), Double(hi.z)],
        ]]
        var materials: [[String: Any]] = []
        var primitives: [[String: Any]] = []

        var byClass = [[UInt32]](repeating: [], count: classNames.count)
        for f in 0..<mesh.triangleCount {
            let c = min(Int(mesh.faceClasses[f]), classNames.count - 1)
            byClass[c] += mesh.indices[(f * 3)..<(f * 3 + 3)]
        }
        for (c, list) in byClass.enumerated() where !list.isEmpty {
            let start = bin.count
            for i in list { append(i, to: &bin) }
            views.append(["buffer": 0, "byteOffset": start, "byteLength": bin.count - start, "target": 34963])
            accessors.append([
                "bufferView": views.count - 1, "componentType": 5125, "count": list.count, "type": "SCALAR",
            ])
            materials.append([
                "name": classNames[c], "doubleSided": true,
                "pbrMetallicRoughness": [
                    "baseColorFactor": classColors[c], "metallicFactor": 0, "roughnessFactor": 1,
                ] as [String: Any],
            ])
            primitives.append([
                "attributes": ["POSITION": 0], "indices": accessors.count - 1, "material": materials.count - 1,
            ])
        }

        let document: [String: Any] = [
            "asset": ["version": "2.0", "generator": "Apartment Scanner"],
            "scene": 0,
            "scenes": [["nodes": [0]]],
            "nodes": [["mesh": 0]],
            "meshes": [["primitives": primitives]],
            "materials": materials,
            "accessors": accessors,
            "bufferViews": views,
            "buffers": [["byteLength": bin.count]],
        ]
        var json = try JSONSerialization.data(withJSONObject: document)
        while json.count % 4 != 0 { json.append(0x20) }

        var out = Data()
        append(UInt32(0x4654_6C67), to: &out)
        append(UInt32(2), to: &out)
        append(UInt32(12 + 8 + json.count + 8 + bin.count), to: &out)
        append(UInt32(json.count), to: &out)
        append(UInt32(0x4E4F_534A), to: &out)
        out.append(json)
        append(UInt32(bin.count), to: &out)
        append(UInt32(0x004E_4942), to: &out)
        out.append(bin)
        return out
    }

    private static func append(_ value: UInt32, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}
