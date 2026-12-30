import Foundation

/// Вміст scan.json: якість і положення камери для кожного фото.
struct ScanInfo: Codable {
    struct Photo: Codable, Equatable {
        var file: String
        var width: Int
        var height: Int
        var fx: Float
        var fy: Float
        var cx: Float
        var cy: Float
        /// Матриця камера -> світ, 16 чисел по стовпцях. Камера дивиться вздовж -Z, Y вгору.
        var transform: [Float]

        /// Де стояла людина (x, z).
        var eye: SIMD2<Float> { transform.count == 16 ? SIMD2(transform[12], transform[14]) : .zero }
    }

    struct RoomInfo: Codable {
        var name: String
        var angle: Float
        var box: RoomBox?
        var floor: Float
        var height: Float?
        /// З версії 0.3: кути контуру в осях кімнати й двері та вікна у світі.
        var outline: [SIMD2<Float>]?
        var openings: [Opening]?
    }

    var version = 2
    var quality: Quality
    var createdAt: Date
    var rawTriangles: Int
    var triangles: Int
    var photos: [Photo]
    var rooms: [RoomInfo]
}
