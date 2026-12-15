import Foundation

/// Optional engine that uses `pngquant` when the user has it installed (Homebrew). Never bundled with the app,
/// so the app ships no GPL code (decision D1). When it is missing, the Apple engine does the work instead.
public struct PNGQuantEngine: ImageEngine {
    public let id = "pngquant"
    public let displayName = "pngquant"

    private let executable: URL?

    public init(executable: URL? = PNGQuantEngine.locate()) {
        self.executable = executable
    }

    /// The first pngquant found in the usual Homebrew locations.
    public static func locate() -> URL? {
        ["/opt/homebrew/bin/pngquant", "/usr/local/bin/pngquant"]
            .map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public var isAvailable: Bool { executable != nil }

    public func canPerform(_ step: Step, on kind: ImageKind) -> Bool {
        guard kind == .png, case .optimise = step else { return false }
        return true
    }

    public func perform(_ step: Step, input: URL, output: URL) throws {
        guard let executable else { throw EngineError("pngquant is not installed") }
        guard case .optimise(let quality) = step else { throw EngineError("pngquant only optimises") }
        // Near-lossless keeps quality high; smaller accepts more visible loss.
        let range = quality == .nearLossless ? "90-100" : "60-85"
        let arguments = ["--quality=\(range)", "--force", "--skip-if-larger", "--output", output.path, input.path]
        let result = try ProcessRunner.run(executable, arguments)
        // pngquant returns 98 for a larger output and 99 for an unmet quality target.
        if result.status == 98 || result.status == 99 {
            try FileManager.default.copyItem(at: input, to: output)
            return
        }
        guard result.status == 0 else {
            throw EngineError("pngquant failed (\(result.status)) \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        // With --skip-if-larger, pngquant writes nothing when the result is not smaller. Keep the input then.
        if !FileManager.default.fileExists(atPath: output.path) {
            try FileManager.default.copyItem(at: input, to: output)
        }
    }
}
