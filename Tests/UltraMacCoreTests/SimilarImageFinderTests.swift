import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import UltraMacCore

@Suite struct SimilarImageFinderTests {
    /// Smooth colour ramp: a structured picture.
    private func gradient(_ size: Int) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for x in 0..<size {
            for y in stride(from: 0, to: size, by: 4) {
                context.setFillColor(red: CGFloat(x) / CGFloat(size), green: CGFloat(y) / CGFloat(size), blue: 0.5, alpha: 1)
                context.fill(CGRect(x: x, y: y, width: 1, height: 4))
            }
        }
        return try #require(context.makeImage())
    }

    /// Random 4-pixel blocks: unrelated to the gradient.
    private func noise(_ size: Int) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for x in stride(from: 0, to: size, by: 4) {
            for y in stride(from: 0, to: size, by: 4) {
                context.setFillColor(red: .random(in: 0...1), green: .random(in: 0...1), blue: .random(in: 0...1), alpha: 1)
                context.fill(CGRect(x: x, y: y, width: 4, height: 4))
            }
        }
        return try #require(context.makeImage())
    }

    private func scaled(_ image: CGImage, by factor: CGFloat) throws -> CGImage {
        let width = Int(CGFloat(image.width) * factor)
        let height = Int(CGFloat(image.height) * factor)
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    private func write(_ image: CGImage, to url: URL, type: UTType, quality: CGFloat? = nil) throws {
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        var options: [CFString: Any] = [:]
        if let quality { options[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }

    @Test func scaledJPEGIsCloserThanNoiseAndOnlyTheCopiesGroup() async throws {
        let tree = try TempTree("similar")
        defer { tree.remove() }
        let picture = try gradient(400)
        let original = tree.url("a.png")
        try write(picture, to: original, type: .png)
        let copy = tree.url("a-copy.jpg")
        try write(try scaled(picture, by: 0.9), to: copy, type: .jpeg, quality: 0.5)
        let other = tree.url("b.png")
        try write(try noise(400), to: other, type: .png)

        let near = try SimilarImageFinder.distance(original, copy)
        let far = try SimilarImageFinder.distance(original, other)
        #expect(near < far)

        let threshold = (near + far) / 2
        let groups = try await SimilarImageFinder(threshold: threshold, minBytes: 0)
            .find(in: [tree.root], sizer: DirectorySizer())
        #expect(groups.count == 1)
        let group = try #require(groups.first)
        #expect(Set(group.items.map(\.name)) == ["a.png", "a-copy.jpg"])
        #expect(group.items.allSatisfy { $0.risk == .caution })
    }

    @Test func excludedPathsAreNeverGrouped() async throws {
        let tree = try TempTree("similar-excluded")
        defer { tree.remove() }
        let picture = try gradient(400)
        let original = tree.url("a.png")
        try write(picture, to: original, type: .png)
        let copy = tree.url("a-copy.jpg")
        try write(try scaled(picture, by: 0.9), to: copy, type: .jpeg, quality: 0.5)
        let other = tree.url("b.png")
        try write(try noise(400), to: other, type: .png)

        let near = try SimilarImageFinder.distance(original, copy)
        let far = try SimilarImageFinder.distance(original, other)
        let groups = try await SimilarImageFinder(threshold: (near + far) / 2, minBytes: 0)
            .find(in: [tree.root], excludingPaths: [original.path], sizer: DirectorySizer())
        #expect(groups.isEmpty)
    }
}
