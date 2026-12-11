import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Images that look alike. Nothing in a group is ever selected here.
public struct SimilarGroup: Identifiable, Hashable, Sendable {
    public let id: String
    /// Source `.similarImage(groupID: id, copies: items.count)`.
    public var items: [CleanableItem]
}

/// Groups visually similar still images with Vision feature prints. Read-only.
public struct SimilarImageFinder: Sendable {
    private let threshold: Float
    private let maxImages: Int
    private let minBytes: Int64

    public init(threshold: Float = 0.35, maxImages: Int = 2000, minBytes: Int64 = 50 * 1024) {
        self.threshold = threshold
        self.maxImages = maxImages
        self.minBytes = minBytes
    }

    public func find(in roots: [URL], excludingPaths: Set<String> = [], sizer: DirectorySizer,
                     progress: @escaping @Sendable (Int) -> Void = { _ in }) async throws -> [SimilarGroup] {
        try Task.checkCancellation()
        let candidates = try CandidateWalk.files(in: roots, excluded: [], minBytes: minBytes) { url in
            ImageKind(pathExtension: url.pathExtension) != .other
                && !excludingPaths.contains(url.path)
                && !Self.isAnimated(url)
        }
        let images = Array(candidates.sorted { $0.size > $1.size }.prefix(maxImages))

        var prints: [(file: FileCandidate, print: VNFeaturePrintObservation)] = []
        for image in images {
            try Task.checkCancellation()
            if let print = try? Self.featurePrint(image.url) {
                prints.append((image, print))
            }
            progress(prints.count)
        }

        // Union-find over every pair closer than the threshold.
        var parent = Array(prints.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index {
                parent[index] = parent[parent[index]]
                index = parent[index]
            }
            return index
        }
        for i in prints.indices {
            for j in prints.indices where j > i {
                try Task.checkCancellation()
                var distance: Float = 0
                guard (try? prints[i].print.computeDistance(&distance, to: prints[j].print)) != nil,
                      distance < threshold else { continue }
                parent[root(j)] = root(i)
            }
        }

        let members = Dictionary(grouping: prints.indices, by: { root($0) })
        var groups: [SimilarGroup] = []
        for indices in members.values where indices.count > 1 {
            let files = indices.map { prints[$0].file }
            let id = CandidateWalk.digest(files.map { $0.url.path }.sorted().joined(separator: "\n"))
            let items = try await CandidateWalk.groupItems(files, groupID: id, kind: .similar, sizer: sizer)
            if !items.isEmpty {
                groups.append(SimilarGroup(id: id, items: items))
            }
        }
        return groups.sorted { $0.items.count > $1.items.count }
    }

    /// Vision feature-print distance between two images. Lower means more alike.
    static func distance(_ a: URL, _ b: URL) throws -> Float {
        var distance: Float = 0
        try featurePrint(a).computeDistance(&distance, to: featurePrint(b))
        return distance
    }

    private static func featurePrint(_ url: URL) throws -> VNFeaturePrintObservation {
        let request = VNGenerateImageFeaturePrintRequest()
        try VNImageRequestHandler(url: url).perform([request])
        guard let print = request.results?.first as? VNFeaturePrintObservation else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return print
    }

    /// More than one frame: animated GIFs and multi-frame images are never compared.
    private static func isAnimated(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetCount(source) > 1
    }
}
