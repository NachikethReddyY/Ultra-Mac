import Foundation

/// Append-only record of every Cleaner action: one line per action.
public struct OperationLog: Sendable {
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/FunMac/cleaner-operations.log")
    }

    public let url: URL

    public init(url: URL = OperationLog.defaultURL) {
        self.url = url
    }

    /// Appends one line: ISO-8601 date, TAB, action, TAB, bytes, TAB, path. Creates the file and folder.
    public func append(action: String, bytes: Int64, path: String) {
        let date = ISO8601DateFormatter().string(from: Date())
        let safePath = path
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        let data = Data("\(date)\t\(action)\t\(bytes)\t\(safePath)\n".utf8)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: url.path) {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: url)
            }
        } catch {
            NSLog("Cleaner could not write its operations log: %@", error.localizedDescription)
        }
    }
}
