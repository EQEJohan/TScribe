import Foundation

/// En tillfällig mapp som tas bort när testet är klart.
final class TillfalligMapp {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tscribe-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func mapp(_ namn: String, filer: [String] = []) throws -> URL {
        let m = url.appendingPathComponent(namn, isDirectory: true)
        try FileManager.default.createDirectory(at: m, withIntermediateDirectories: true)
        for f in filer { FileManager.default.createFile(atPath: m.appendingPathComponent(f).path, contents: Data()) }
        return m
    }
}
