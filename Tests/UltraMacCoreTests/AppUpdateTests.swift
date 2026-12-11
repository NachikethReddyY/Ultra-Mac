import Foundation
import Testing
@testable import UltraMacCore

/// Records every request a fake transport sees. No test touches the network.
private actor RequestLog {
    private(set) var urls: [URL] = []
    var count: Int { urls.count }
    func record(_ url: URL) { urls.append(url) }
}

private func fakeTransport(_ log: RequestLog, _ respond: @escaping @Sendable (URL) throws -> Data) -> UpdateTransport {
    { request in
        guard let url = request.url else { throw URLError(.badURL) }
        await log.record(url)
        let data = try respond(url)
        return (data, URLResponse(url: url, mimeType: nil, expectedContentLength: data.count, textEncodingName: nil))
    }
}

private let feedURL = URL(string: "https://example.com/appcast.xml")!

private let appcast = """
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
<item>
<title>Version 2.0</title>
<sparkle:version>2050</sparkle:version>
<sparkle:shortVersionString>2.0</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
</item>
<item>
<title>Version 2.1 beta</title>
<sparkle:version>2100</sparkle:version>
<sparkle:shortVersionString>2.1</sparkle:shortVersionString>
<sparkle:channel>beta</sparkle:channel>
</item>
<item>
<title>Version 3.0</title>
<sparkle:version>3000</sparkle:version>
<sparkle:shortVersionString>3.0</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>
</item>
</channel>
</rss>
"""

private let attributeAppcast = """
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
<item>
<title>Version 1.5</title>
<enclosure url="https://example.com/app.zip" sparkle:version="1500" sparkle:shortVersionString="1.5" length="1" type="application/octet-stream"/>
</item>
</channel>
</rss>
"""

private let os15 = OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)

/// Writes `Name.app/Contents/Info.plist` into the tree and returns the app and its bundle info.
private func makeApp(_ tree: TempTree, name: String = "Demo", short: String? = "1.9", build: String? = nil,
                     feed: String? = nil, bundleID: String = "com.example.demo",
                     apple: Bool = false, store: Bool = false) throws -> (InstalledApp, AppBundleInfo) {
    var plist: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleName": name]
    if let short { plist["CFBundleShortVersionString"] = short }
    if let build { plist["CFBundleVersion"] = build }
    if let feed { plist["SUFeedURL"] = feed }
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try tree.dir("\(name).app/Contents")
    try data.write(to: tree.url("\(name).app/Contents/Info.plist"))
    let app = InstalledApp(url: tree.url("\(name).app"), bundleID: bundleID, name: name, version: short ?? "",
                           bytes: 0, lastUsed: nil, isAppleApp: apple, isAppStoreApp: store, isRemovable: true)
    return (app, AppBundleInfo.read(app: app.url))
}

@Suite("Version comparison")
struct VersionCompareTests {
    @Test func comparesNumericAndTextParts() {
        #expect(VersionCompare.compare("1.10", "1.9") == .orderedDescending)
        #expect(VersionCompare.compare("2", "2.0") == .orderedSame)
        #expect(VersionCompare.compare("1.0b2", "1.0") == .orderedAscending)
        #expect(VersionCompare.compare("123", "1000") == .orderedAscending)
        #expect(VersionCompare.compare("", "1") == .orderedAscending)
    }
}

@Suite("Appcast parsing")
struct AppcastParserTests {
    @Test func readsElementForm() {
        let items = AppcastParser.items(from: Data(appcast.utf8))
        #expect(items.count == 3)
        #expect(items[0].title == "Version 2.0")
        #expect(items[0].version == "2050")
        #expect(items[0].shortVersion == "2.0")
        #expect(items[0].minimumSystemVersion == "13.0")
        #expect(items[1].channel == "beta")
    }

    @Test func readsEnclosureAttributeForm() {
        let items = AppcastParser.items(from: Data(attributeAppcast.utf8))
        #expect(items.count == 1)
        #expect(items[0].version == "1500")
        #expect(items[0].shortVersion == "1.5")
    }

    @Test func latestIgnoresBetaAndNewerSystemItems() throws {
        let items = AppcastParser.items(from: Data(appcast.utf8))
        let latest = try #require(AppcastParser.latest(items, os: os15))
        #expect(latest.title == "Version 2.0")
        #expect(AppcastParser.latest([], os: os15) == nil)
    }
}

@Suite("App bundle info")
struct AppBundleInfoTests {
    @Test func httpsFeedIsUsed() throws {
        let tree = try TempTree("bundle-https")
        defer { tree.remove() }
        let (_, info) = try makeApp(tree, short: "1.0", build: "100", feed: "https://example.com/appcast.xml")
        #expect(info.feedURL == feedURL)
        #expect(info.hasInsecureFeed == false)
        #expect(info.shortVersion == "1.0")
        #expect(info.buildVersion == "100")
    }

    @Test func httpFeedIsInsecureAndUnused() throws {
        let tree = try TempTree("bundle-http")
        defer { tree.remove() }
        let (_, info) = try makeApp(tree, feed: "http://example.com/appcast.xml")
        #expect(info.feedURL == nil)
        #expect(info.hasInsecureFeed)
    }

    @Test func noFeedMeansNoFeed() throws {
        let tree = try TempTree("bundle-none")
        defer { tree.remove() }
        let (_, info) = try makeApp(tree)
        #expect(info.feedURL == nil)
        #expect(info.hasInsecureFeed == false)
    }
}

@Suite("App update checks")
struct AppUpdateTests {
    @Test func sparkleNewerBuildIsAvailableWithShortVersion() async throws {
        let tree = try TempTree("sparkle-new")
        defer { tree.remove() }
        let (app, info) = try makeApp(tree, short: "1.9", build: "2000", feed: feedURL.absoluteString)
        let log = RequestLog()
        let checker = UpdateChecker(transport: fakeTransport(log) { _ in Data(appcast.utf8) }, os: os15, region: "us")
        let status = await checker.status(for: app, info: info)
        #expect(status == .available(version: "2.0", source: .developerFeed(feedURL)))
        #expect(await log.count == 1)
    }

    @Test func sparkleSameBuildIsUpToDate() async throws {
        let tree = try TempTree("sparkle-same")
        defer { tree.remove() }
        let (app, info) = try makeApp(tree, short: "2.0", build: "2050", feed: feedURL.absoluteString)
        let checker = UpdateChecker(transport: fakeTransport(RequestLog()) { _ in Data(appcast.utf8) }, os: os15, region: "us")
        #expect(await checker.status(for: app, info: info) == .upToDate(.developerFeed(feedURL)))
    }

    @Test func transportErrorIsUnknown() async throws {
        let tree = try TempTree("sparkle-error")
        defer { tree.remove() }
        let (app, info) = try makeApp(tree, short: "1.9", build: "2000", feed: feedURL.absoluteString)
        let checker = UpdateChecker(transport: fakeTransport(RequestLog()) { _ in throw URLError(.notConnectedToInternet) },
                                    os: os15, region: "us")
        #expect(await checker.status(for: app, info: info) == .unknown(reason: "Could not check right now."))
    }

    @Test func appStoreNewerVersionIsAvailable() async throws {
        let tree = try TempTree("store-new")
        defer { tree.remove() }
        let (app, info) = try makeApp(tree, short: "3.1", store: true)
        let json = Data(#"{"resultCount":1,"results":[{"version":"3.2","trackId":12345}]}"#.utf8)
        let checker = UpdateChecker(transport: fakeTransport(RequestLog()) { _ in json }, os: os15, region: "us")
        #expect(await checker.status(for: app, info: info)
            == .available(version: "3.2", source: .appStore(trackID: 12345)))
    }

    @Test func appStoreEmptyResultsIsNotFound() async throws {
        let tree = try TempTree("store-empty")
        defer { tree.remove() }
        let (app, info) = try makeApp(tree, short: "3.1", store: true)
        let json = Data(#"{"resultCount":0,"results":[]}"#.utf8)
        let checker = UpdateChecker(transport: fakeTransport(RequestLog()) { _ in json }, os: os15, region: "us")
        #expect(await checker.status(for: app, info: info) == .unknown(reason: "Not found in the App Store."))
    }

    @Test func appleAppIsUnknownWithoutRequests() async throws {
        let tree = try TempTree("apple")
        defer { tree.remove() }
        let (app, info) = try makeApp(tree, name: "Notes", bundleID: "com.apple.Notes", apple: true)
        let log = RequestLog()
        let checker = UpdateChecker(transport: fakeTransport(log) { _ in Data() }, os: os15, region: "us")
        let updates = await checker.check([app])
        #expect(updates[app.id]?.status == .unknown(reason: "Updated with macOS."))
        #expect(await log.count == 0)
    }
}

@Suite("Updates store")
@MainActor
struct UpdatesStoreTests {
    @Test func offlineMakesNoRequests() async throws {
        let tree = try TempTree("store-offline")
        defer { tree.remove() }
        let (app, _) = try makeApp(tree, short: "1.9", build: "2000", feed: feedURL.absoluteString)
        let log = RequestLog()
        let store = UpdatesStore(checker: UpdateChecker(transport: fakeTransport(log) { _ in Data(appcast.utf8) },
                                                        os: os15, region: "us"))
        store.check(apps: [app], online: false)
        #expect(store.results[app.id]?.status == .unknown(reason: "Online update checks are off."))
        #expect(store.available.isEmpty)
        #expect(await log.count == 0)
    }

    @Test func onlineCheckFillsAvailableAndCachesResults() async throws {
        let tree = try TempTree("store-online")
        defer { tree.remove() }
        let (app, _) = try makeApp(tree, short: "1.9", build: "2000", feed: feedURL.absoluteString)
        let log = RequestLog()
        let store = UpdatesStore(checker: UpdateChecker(transport: fakeTransport(log) { _ in Data(appcast.utf8) },
                                                        os: os15, region: "us"))
        store.check(apps: [app], online: true)
        for _ in 0..<200 {
            if case .finished = store.phase { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(store.available.map(\.app.name) == ["Demo"])
        #expect(await log.count == 1)

        store.check(apps: [app], online: true)
        #expect(await log.count == 1)
    }
}
