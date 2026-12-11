import Foundation

public enum UpdateSource: Hashable, Sendable {
    case developerFeed(URL)
    case appStore(trackID: Int)
}

public enum UpdateStatus: Hashable, Sendable {
    case upToDate(UpdateSource)
    case available(version: String, source: UpdateSource)
    case unknown(reason: String)
}

public struct AppUpdate: Identifiable, Hashable, Sendable {
    public var id: String { app.id }
    public let app: InstalledApp
    public let currentVersion: String
    public let status: UpdateStatus
}

public typealias UpdateTransport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

public enum UpdateNetwork {
    /// Ephemeral session: no cache, no cookies, 15 s timeouts, redirects only to https,
    /// header "User-Agent: UltraMac". Throws when the body exceeds 2 MB or the status is not 2xx.
    public static let transport: UpdateTransport = { request in
        var request = request
        request.setValue("UltraMac", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        guard data.count <= 2_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
        return (data, response)
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config, delegate: HTTPSOnlyRedirects(), delegateQueue: nil)
    }()
}

private final class HTTPSOnlyRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
    }
}

public struct AppBundleInfo: Hashable, Sendable {
    public let shortVersion: String?
    public let buildVersion: String?
    public let feedURL: URL?                // SUFeedURL, https only (http → nil, reported as insecure)
    public let hasInsecureFeed: Bool

    public static func read(app: URL) -> AppBundleInfo {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        let info: [String: Any] = {
            guard let data = try? Data(contentsOf: plist),
                  let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            else { return [:] }
            return object as? [String: Any] ?? [:]
        }()
        let feed = (info["SUFeedURL"] as? String).flatMap(URL.init(string:))
        let scheme = feed?.scheme?.lowercased()
        return AppBundleInfo(
            shortVersion: info["CFBundleShortVersionString"] as? String,
            buildVersion: info["CFBundleVersion"] as? String,
            feedURL: scheme == "https" ? feed : nil,
            hasInsecureFeed: scheme == "http")
    }
}

public struct UpdateChecker: Sendable {
    private let transport: UpdateTransport
    private let os: OperatingSystemVersion
    private let region: String

    public init(transport: @escaping UpdateTransport = UpdateNetwork.transport,
                os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
                region: String = Locale.current.region?.identifier.lowercased() ?? "us") {
        self.transport = transport
        self.os = os
        self.region = region
    }

    public func status(for app: InstalledApp, info: AppBundleInfo) async -> UpdateStatus {
        if app.isAppleApp { return .unknown(reason: "Updated with macOS.") }
        if app.isAppStoreApp { return await appStoreStatus(app, info: info) }
        if info.hasInsecureFeed { return .unknown(reason: "Its update feed is not secure, so it was not checked.") }
        guard let feed = info.feedURL else { return .unknown(reason: "This app updates itself or through another tool.") }
        let source = UpdateSource.developerFeed(feed)
        do {
            let items = AppcastParser.items(from: try await get(feed))
            guard let item = AppcastParser.latest(items, os: os) else {
                return .unknown(reason: "The update feed lists no version for this Mac.")
            }
            let shown = item.shortVersion ?? item.version ?? ""
            let newer: Bool
            if let remoteBuild = item.version, let localBuild = info.buildVersion {
                newer = VersionCompare.compare(remoteBuild, localBuild) == .orderedDescending
            } else {
                guard let local = info.shortVersion else { return .unknown(reason: "Could not check right now.") }
                newer = VersionCompare.compare(shown, local) == .orderedDescending
            }
            return newer ? .available(version: shown, source: source) : .upToDate(source)
        } catch {
            return .unknown(reason: "Could not check right now.")
        }
    }

    /// At most 4 requests at once. Results keyed by app id.
    public func check(_ apps: [InstalledApp]) async -> [String: AppUpdate] {
        let limit = 4
        return await withTaskGroup(of: AppUpdate.self, returning: [String: AppUpdate].self) { group in
            for app in apps.prefix(limit) {
                group.addTask { await self.update(for: app) }
            }
            var next = min(limit, apps.count)
            var results: [String: AppUpdate] = [:]
            for await update in group {
                results[update.app.id] = update
                if next < apps.count {
                    let app = apps[next]
                    next += 1
                    group.addTask { await self.update(for: app) }
                }
            }
            return results
        }
    }

    private func update(for app: InstalledApp) async -> AppUpdate {
        let info = AppBundleInfo.read(app: app.url)
        return AppUpdate(app: app, currentVersion: info.shortVersion ?? app.version,
                         status: await status(for: app, info: info))
    }

    private func appStoreStatus(_ app: InstalledApp, info: AppBundleInfo) async -> UpdateStatus {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [
            URLQueryItem(name: "bundleId", value: app.bundleID),
            URLQueryItem(name: "country", value: region),
            URLQueryItem(name: "entity", value: "macSoftware"),
        ]
        guard let url = components?.url else { return .unknown(reason: "Could not check right now.") }
        do {
            let lookup = try JSONDecoder().decode(Lookup.self, from: try await get(url))
            guard let entry = lookup.results.first, let version = entry.version, let trackID = entry.trackId else {
                return .unknown(reason: "Not found in the App Store.")
            }
            guard let local = info.shortVersion else { return .unknown(reason: "Could not check right now.") }
            let source = UpdateSource.appStore(trackID: trackID)
            return VersionCompare.compare(version, local) == .orderedDescending
                ? .available(version: version, source: source) : .upToDate(source)
        } catch {
            return .unknown(reason: "Could not check right now.")
        }
    }

    private func get(_ url: URL) async throws -> Data {
        try await transport(URLRequest(url: url)).0
    }

    private struct Lookup: Decodable {
        struct Entry: Decodable {
            let version: String?
            let trackId: Int?
        }
        let results: [Entry]
    }
}
