import Foundation

/// Puts an optimised copy in place of the original, and only when it is smaller, the original is
/// unchanged since the scan, and the backup (when on) is kept. The original is removed only here.
public struct BatchReplacer: Sendable {
    private let backup: BatchBackup?

    public init(backup: BatchBackup?) {
        self.backup = backup
    }

    /// Puts `result` (a finished file beside `file.url`) in place of the original when worth it.
    /// Always deletes `result` when it is not used.
    public func commit(result: URL, file: BatchFile, before: BatchFileSignature, options: BatchOptions)
        async -> (outcome: BatchOutcome, finalURL: URL, backupPath: String?)
    {
        let after = BatchFileSignature(url: result)?.size ?? 0
        guard options.isWorthReplacing(before: file.bytes, after: after) else {
            discard(result)
            return (.skipped(.notSmaller), file.url, nil)
        }
        guard BatchFileSignature(url: file.url) == before else {
            discard(result)
            return (.skipped(.changedDuringRun), file.url, nil)
        }

        var backupPath: String?
        do {
            let stamps = try Stamps(original: file.url)
            XattrCopy.copyAll(from: file.url, to: result)
            stamps.apply(to: result, preserveDates: options.preserveDates)
            FileFactsReader.setMarker(result)

            if let backup {
                do {
                    backupPath = try await backup.save(file.url, relativePath: file.relativePath, result: result).path
                } catch {
                    discard(result)
                    if Task.isCancelled { return (.skipped(.cancelled), file.url, nil) }
                    return (.failed("Could not keep a copy of the original: \(error)"), file.url, nil)
                }
            }

            guard !Task.isCancelled, BatchFileSignature(url: file.url) == before else {
                discard(result)
                return (.skipped(Task.isCancelled ? .cancelled : .changedDuringRun), file.url, backupPath)
            }
            let final = try place(result: result, original: file.url)
            if final.path != file.url.path, let backup {
                await backup.recordFinal(originalPath: file.url.path, finalPath: final.path)
            }
            // Replacing can reset dates and the marker, so both are set again on the final file.
            stamps.apply(to: final, preserveDates: options.preserveDates)
            FileFactsReader.setMarker(final)
            return (.replaced(bytesAfter: BatchFileSignature(url: final)?.size ?? after), final, backupPath)
        } catch {
            discard(result)
            return (.failed(String(describing: error)), file.url, backupPath)
        }
    }

    /// Same extension: replace the original in place. Different extension: move the result to a free
    /// name beside the original, then remove the original.
    private func place(result: URL, original: URL) throws -> URL {
        let fm = FileManager.default
        if result.pathExtension.lowercased() == original.pathExtension.lowercased() {
            _ = try fm.replaceItemAt(original, withItemAt: result)
            return original
        }
        let folder = original.deletingLastPathComponent()
        let base = original.deletingPathExtension().lastPathComponent
        for index in 1...20 {
            let name = index == 1 ? base : "\(base) \(index)"
            let candidate = folder.appendingPathComponent(name).appendingPathExtension(result.pathExtension)
            if fm.fileExists(atPath: candidate.path) { continue }
            do {
                try fm.moveItem(at: result, to: candidate)
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
            try fm.removeItem(at: original)
            return candidate
        }
        throw CocoaError(.fileWriteFileExists)
    }

    private func discard(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// The original's permissions and dates, read before anything moves.
    private struct Stamps: Sendable {
        let permissions: Int?
        let created: Date?
        let modified: Date?

        init(original: URL) throws {
            let attributes = try FileManager.default.attributesOfItem(atPath: original.path)
            permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue
            created = attributes[.creationDate] as? Date
            modified = attributes[.modificationDate] as? Date
        }

        func apply(to url: URL, preserveDates: Bool) {
            var values: [FileAttributeKey: Any] = [:]
            if let permissions { values[.posixPermissions] = permissions }
            if preserveDates {
                if let created { values[.creationDate] = created }
                if let modified { values[.modificationDate] = modified }
            }
            try? FileManager.default.setAttributes(values, ofItemAtPath: url.path)
        }
    }
}
