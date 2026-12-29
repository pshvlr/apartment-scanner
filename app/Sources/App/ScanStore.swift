import Foundation

enum ScanStore {
    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func list() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "zip" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func sizeText(_ url: URL) -> String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    /// Тимчасова папка, у яку пишуться фото під час скану.
    static func makeWorkFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: url.appendingPathComponent("photos"), withIntermediateDirectories: true)
        return url
    }

    /// Пакує папку в zip у «Документах». Система сама вміє zip, тож сторонні бібліотеки не потрібні.
    static func pack(_ work: URL, date: Date) throws -> URL {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let target = folder.appendingPathComponent("Скан \(format.string(from: date)).zip")

        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: work, options: .forUploading, error: &coordinatorError) { zip in
            do { try FileManager.default.copyItem(at: zip, to: target) } catch { copyError = error }
        }
        if let error = coordinatorError ?? copyError { throw error }
        return target
    }
}
