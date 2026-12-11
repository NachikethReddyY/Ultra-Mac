import Foundation
import ImageIO

/// Optimises one still image for the folder batch. Uses `pngquant` when installed (PNG only), otherwise the
/// Apple ImageIO engine. Each step runs through the router; a step nobody can perform skips the file.
public struct ImageFileOptimiser: FileOptimiser {
    public let id = "batch-image"
    public let categories: Set<FileCategory> = [.image]
    public var isAvailable: Bool { true }

    private let router: EngineRouter

    public init(router: EngineRouter = EngineRouter(engines: [PNGQuantEngine(), AppleImageEngine()])) {
        self.router = router
    }

    public func optimise(input: URL, output: URL, options: BatchOptions) async throws {
        let kind = ImageKind(pathExtension: input.pathExtension)
        guard kind != .other else { throw BatchSkip(.unsupported) }
        // The engines write one frame only, so animation must never reach them.
        if Self.isAnimated(input) { throw BatchSkip(.animated) }

        var steps: [Step] = [.optimise(options.quality)]
        if options.stripImageMetadata { steps.append(.stripMetadata) }
        let plan: [(step: Step, engine: any ImageEngine)] = try steps.map { step in
            guard let engine = router.engine(for: step, on: kind) else { throw BatchSkip(.unsupported) }
            return (step, engine)
        }

        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("ultramac-image-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        var current = input
        for (index, entry) in plan.enumerated() {
            let isLast = index == plan.count - 1
            // Intermediate files keep the extension so every engine sees the same format.
            let target = isLast ? output : scratch.appendingPathComponent("step\(index).\(input.pathExtension)")
            try entry.engine.perform(entry.step, input: current, output: target)
            current = target
        }
    }

    private static func isAnimated(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetCount(source) > 1
    }
}
