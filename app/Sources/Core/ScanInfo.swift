import Foundation

/// Вміст scan.json: якість і положення камери для кожного фото.
struct ScanInfo: Codable {
    struct Photo: Codable {
        var file: String
        var width: Int
        var height: Int
        var fx: Float
        var fy: Float
        var cx: Float
        var cy: Float
        /// Матриця камера -> світ, 16 чисел по стовпцях. Камера дивиться вздовж -Z, Y вгору.
        var transform: [Float]
    }

    var version = 1
    var quality: Quality
    var createdAt: Date
    var rawTriangles: Int
    var triangles: Int
    var photos: [Photo]
}
