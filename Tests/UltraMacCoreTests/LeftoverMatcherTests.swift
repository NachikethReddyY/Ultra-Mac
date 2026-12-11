import Foundation
import Testing
@testable import UltraMacCore

struct LeftoverMatcherTests {
    private let id = "com.example.App"

    @Test(arguments: [
        "com.example.App.plist",
        "com.example.App.savedState",
        "com.example.App.helper",
        "com.example.app.plist",
        "ABCDE12345.com.example.App",
        "com.example.App.0A1B2C3D-1234-5678-9ABC-DEF012345678.plist",
    ])
    func strictMatchesCoverBundleIDVariants(fileName: String) {
        #expect(LeftoverMatcher.match(fileName: fileName, bundleID: id, appName: "Example App", tier: .strict) == .strict)
    }

    @Test(arguments: [
        "com.example.Application.plist",
        "com.evil.exampleapp",
        "com.example.plist",
        "com.example",
    ])
    func nonMatchesStayOut(fileName: String) {
        #expect(LeftoverMatcher.match(fileName: fileName, bundleID: id, appName: "Example App", tier: .enhanced) == nil)
    }

    @Test func appleIdentifiersNeverMatch() {
        #expect(LeftoverMatcher.match(fileName: "com.apple.Safari.plist", bundleID: "com.apple.Safari",
                                      appName: "Safari", tier: .enhanced) == nil)
    }

    @Test func enhancedMatchesAppNameOnlyWhenAllowed() {
        #expect(LeftoverMatcher.match(fileName: "Example App", bundleID: id, appName: "Example App", tier: .strict) == nil)
        #expect(LeftoverMatcher.match(fileName: "Example App", bundleID: id, appName: "Example App", tier: .enhanced) == .enhanced)
    }

    @Test func genericNamesNeverMatchByName() {
        #expect(LeftoverMatcher.match(fileName: "Google", bundleID: "com.google.Chrome",
                                      appName: "Google", tier: .enhanced) == nil)
    }

    @Test func stemStripsSuffixesAndByHostUUID() {
        #expect(LeftoverMatcher.stem(of: "com.example.App.plist") == "com.example.App")
        #expect(LeftoverMatcher.stem(of: "com.example.App.savedState") == "com.example.App")
        #expect(LeftoverMatcher.stem(of: "com.example.App.binarycookies") == "com.example.App")
        #expect(LeftoverMatcher.stem(of: "com.example.App.0A1B2C3D-1234-5678-9ABC-DEF012345678.plist") == "com.example.App")
    }

    @Test(arguments: ["com.example.App", "ABCDE12345.com.example.App", "com.x.y-z.w"])
    func bundleIDShapeAccepted(text: String) {
        #expect(LeftoverMatcher.looksLikeBundleID(text))
    }

    @Test(arguments: ["example", "com.example", "com.ex ample.App", "com.example.App!", "com..App"])
    func bundleIDShapeRejected(text: String) {
        #expect(!LeftoverMatcher.looksLikeBundleID(text))
    }
}
