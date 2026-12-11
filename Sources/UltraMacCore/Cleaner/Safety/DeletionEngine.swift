import Darwin
import Foundation

/// THE only deleter in the Cleaner. Every removal goes through `delete`; `undo` moves trashed items back.
public struct DeletionEngine: Sendable {
    private let policy: CleanerPathPolicy
    private let trasher: any Trashing
    private let running: any RunningAppChecking
    private let log: OperationLog?

    public init(policy: CleanerPathPolicy, trasher: any Trashing, running: any RunningAppChecking, log: OperationLog?) {
        self.policy = policy
        self.trasher = trasher
        self.running = running
        self.log = log
    }

    public func delete(_ items: [CleanableItem], mode: DeletionMode, dryRun: Bool) -> DeletionReport {
        var report = DeletionReport(mode: mode, dryRun: dryRun)
        let requested = topLevel(items)
        let lastCopies = lastCopyIDs(in: requested)
        for item in requested {
            if lastCopies.contains(item.id) {
                skip(item, .lastCopy, into: &report)
            } else {
                process(item, mode: mode, dryRun: dryRun, into: &report)
            }
        }
        return report
    }

    public func undo(_ report: DeletionReport) -> (restored: [DeletionRecord], failed: [DeletionSkip]) {
        var restored: [DeletionRecord] = []
        var failed: [DeletionSkip] = []
        for record in report.removed {
            guard let trashedPath = record.trashedPath else { continue }
            let original = URL(fileURLWithPath: record.originalPath)
            let trashed = URL(fileURLWithPath: trashedPath)
            if let problem = undoProblem(original: original, trashed: trashed) {
                failed.append(DeletionSkip(id: record.id, path: record.originalPath, reason: .failed, detail: problem))
                write("SKIP", record.bytes, record.originalPath)
                continue
            }
            do {
                try FileManager.default.moveItem(at: trashed, to: original)
                restored.append(record)
                write("UNDO", record.bytes, record.originalPath)
            } catch {
                failed.append(DeletionSkip(id: record.id, path: record.originalPath, reason: classify(error),
                                           detail: error.localizedDescription))
                write("SKIP", record.bytes, record.originalPath)
            }
        }
        return (restored, failed)
    }

    // MARK: - Request shaping

    /// Drops items inside another requested item (the parent covers them) and repeated paths.
    private func topLevel(_ items: [CleanableItem]) -> [CleanableItem] {
        var kept: [CleanableItem] = []
        for item in items {
            let covered = items.contains { CleanerPath.isInside(item.url, $0.url) }
            let repeated = kept.contains { CleanerPath.key($0.url) == CleanerPath.key(item.url) }
            if !covered && !repeated {
                kept.append(item)
            }
        }
        return kept
    }

    /// When the request holds every copy of a duplicate or similar group, all of them are kept.
    private func lastCopyIDs(in items: [CleanableItem]) -> Set<UUID> {
        var counts: [String: Int] = [:]
        for item in items {
            if let group = copyGroup(item.source) {
                counts[group.key, default: 0] += 1
            }
        }
        return Set(items.compactMap { item -> UUID? in
            guard let group = copyGroup(item.source), counts[group.key, default: 0] >= group.copies else { return nil }
            return item.id
        })
    }

    private func copyGroup(_ source: CleanableSource) -> (key: String, copies: Int)? {
        switch source {
        case .duplicate(let groupID, let copies): ("duplicate:\(groupID)", copies)
        case .similarImage(let groupID, let copies): ("similar:\(groupID)", copies)
        default: nil
        }
    }

    // MARK: - Per item

    private func process(_ item: CleanableItem, mode: DeletionMode, dryRun: Bool, into report: inout DeletionReport) {
        if let reason = policy.check(item.url, source: item.source) {
            skip(item, reason, into: &report)
            return
        }
        guard let now = ItemSnapshot.capture(item.url) else {
            skip(item, .missing, into: &report)
            return
        }
        guard item.snapshot.matches(now) else {
            skip(item, .changedSinceScan, into: &report)
            return
        }
        if let owner = ownerBundleID(of: item), running.isRunning(bundleID: owner) {
            skip(item, .ownerRunning, into: &report)
            return
        }
        let isTrashItem = item.source == .junk(.trash)
        if isTrashItem && mode == .trash {
            skip(item, .alreadyInTrash, into: &report)
            return
        }
        if !isTrashItem && mode == .permanent {
            skip(item, .permanentNotAllowed, into: &report)
            return
        }

        let path = item.url.path
        if dryRun {
            report.removed.append(DeletionRecord(id: item.id, originalPath: path, trashedPath: nil, bytes: item.allocatedBytes))
            write("DRYRUN", item.allocatedBytes, path)
            return
        }
        do {
            switch mode {
            case .trash:
                let destination = try trasher.trash(item.url)
                report.removed.append(DeletionRecord(id: item.id, originalPath: path, trashedPath: destination.path,
                                                     bytes: item.allocatedBytes))
                write("TRASH", item.allocatedBytes, path)
            case .permanent:
                try FileManager.default.removeItem(at: item.url)
                report.removed.append(DeletionRecord(id: item.id, originalPath: path, trashedPath: nil,
                                                     bytes: item.allocatedBytes))
                write("DELETE", item.allocatedBytes, path)
            }
        } catch {
            skip(item, classify(error), detail: error.localizedDescription, into: &report)
        }
    }

    private func ownerBundleID(of item: CleanableItem) -> String? {
        if let owner = item.ownerBundleID { return owner }
        switch item.source {
        case .appBundle(let bundleID), .appLeftover(let bundleID): return bundleID
        default: return nil
        }
    }

    // MARK: - Undo

    /// Why the record cannot be moved back right now; nil when it can.
    private func undoProblem(original: URL, trashed: URL) -> String? {
        if ItemSnapshot.capture(original) != nil {
            return "Something new is at the original place."
        }
        if ItemSnapshot.capture(trashed) == nil {
            return "The item is no longer in the Trash."
        }
        if ItemSnapshot.capture(original.deletingLastPathComponent()) == nil {
            return "The original folder is gone."
        }
        return nil
    }

    // MARK: - Helpers

    private func skip(_ item: CleanableItem, _ reason: DeletionSkipReason, detail: String = "", into report: inout DeletionReport) {
        report.skipped.append(DeletionSkip(id: item.id, path: item.url.path, reason: reason, detail: detail))
        write("SKIP", item.allocatedBytes, item.url.path)
    }

    private func write(_ action: String, _ bytes: Int64, _ path: String) {
        log?.append(action: action, bytes: bytes, path: path)
    }

    /// Permission failures are reported as such; everything else is `failed` with the error text.
    private func classify(_ error: Error) -> DeletionSkipReason {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
           [NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError].contains(nsError.code) {
            return .noPermission
        }
        let posix = nsError.domain == NSPOSIXErrorDomain
            ? nsError
            : nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        if let posix, posix.domain == NSPOSIXErrorDomain,
           posix.code == Int(EACCES) || posix.code == Int(EPERM) {
            return .noPermission
        }
        return .failed
    }
}
