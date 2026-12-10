import AppKit
import Foundation

/// Moves items to the real Trash through Finder's rules (`FileManager.trashItem`).
public struct SystemTrasher: Trashing {
    public init() {}

    public func trash(_ url: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        guard let destination = resulting as URL? else {
            throw CocoaError(.fileWriteUnknown)
        }
        return destination
    }
}

/// Tests only: moves items into `folder` (created on demand), using unique names.
public struct FolderTrasher: Trashing {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public func trash(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = url.lastPathComponent
        var destination = folder.appendingPathComponent(name)
        var counter = 2
        while ItemSnapshot.capture(destination) != nil {
            destination = folder.appendingPathComponent("\(name) \(counter)")
            counter += 1
        }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }
}

/// True while an app with the bundle id is open.
public struct WorkspaceRunningApps: RunningAppChecking {
    public init() {}

    public func isRunning(bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }
}
