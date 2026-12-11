import Foundation

/// What the Disk Analyzer scans: the home folder, the startup disk, or a folder the user picked.
public enum DiskTarget: Hashable, Sendable {
    case home, startupDisk, folder(URL)

    /// .home → home; .startupDisk → "/System/Volumes/Data" when it exists, else "/"; .folder → the url.
    public func scanRoot(home: URL, fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        switch self {
        case .home: return home
        case .startupDisk:
            let data = "/System/Volumes/Data"
            return fileExists(data) ? URL(fileURLWithPath: data, isDirectory: true) : URL(fileURLWithPath: "/", isDirectory: true)
        case .folder(let url): return url
        }
    }

    /// "Home Folder", the startup volume's localized name (or "Macintosh HD"), or the folder's name.
    public func title(home: URL) -> String {
        switch self {
        case .home: return "Home Folder"
        case .startupDisk:
            let name = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName
            return name ?? "Macintosh HD"
        case .folder(let url):
            let name = url.lastPathComponent
            return name.isEmpty ? url.path : name
        }
    }
}

public enum DiskPath {
    private static let dataRoot = "/System/Volumes/Data"

    /// "/System/Volumes/Data/Users/x" → "/Users/x"; "/System/Volumes/Data" → "/"; anything else unchanged.
    public static func userFacing(_ url: URL) -> URL {
        let path = url.path
        if path == dataRoot { return URL(fileURLWithPath: "/", isDirectory: true) }
        guard path.hasPrefix(dataRoot + "/") else { return url }
        return URL(fileURLWithPath: String(path.dropFirst(dataRoot.count)), isDirectory: url.hasDirectoryPath)
    }
}
