import Darwin
import Foundation

/// A throwaway folder for file tests. `root` is canonical (`/private/var/…`), so
/// path-safety checks see no symlinked ancestors. Call `remove()` in a `defer`.
struct TempTree {
    let root: URL

    init(_ label: String = "tree") throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ultramac-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        guard let real = realpath(base.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(real) }
        root = URL(fileURLWithPath: String(cString: real), isDirectory: true)
    }

    func url(_ relative: String) -> URL { root.appendingPathComponent(relative) }

    @discardableResult
    func dir(_ relative: String) throws -> URL {
        let url = url(relative)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes `bytes` bytes. `random: true` writes incompressible data.
    @discardableResult
    func file(_ relative: String, bytes: Int, fill: UInt8 = 0x41, random: Bool = false, modified: Date? = nil) throws -> URL {
        let url = url(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = random ? Data((0..<bytes).map { _ in UInt8.random(in: 0...255) }) : Data(repeating: fill, count: bytes)
        try data.write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        return url
    }

    @discardableResult
    func text(_ relative: String, _ contents: String) throws -> URL {
        let url = url(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }

    @discardableResult
    func symlink(_ relative: String, to destination: URL) throws -> URL {
        let url = url(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: destination)
        return url
    }

    @discardableResult
    func hardLink(_ relative: String, to existing: URL) throws -> URL {
        let url = url(relative)
        try FileManager.default.linkItem(at: existing, to: url)
        return url
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
