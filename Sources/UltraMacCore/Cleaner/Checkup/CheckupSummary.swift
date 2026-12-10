import Foundation

/// Plain numbers the summary is built from; the service fills it.
public struct CheckupInput: Hashable, Sendable {
    public var junkBytes: Int64 = 0        // all categories except trash
    public var junkSafeBytes: Int64 = 0    // junkReviewItems total
    public var junkItems: Int = 0
    public var findings: Int = 0
    public var likelyAdware: Int = 0
    public var tasks: Int = 0
    public var updates: Int = 0
    public var updateNames: [String] = []
    public var duplicateGroups: Int = 0
    public var duplicateBytes: Int64 = 0   // sum of reclaimableBytes
    public var similarGroups: Int = 0
    public var largeOldCount: Int = 0
    public var largeOldBytes: Int64 = 0
    public init() {}
}

public struct AreaResult: Identifiable, Hashable, Sendable {
    public let area: CleanerArea
    public var id: CleanerArea { area }
    public let hasFindings: Bool
    public let headline: String   // "6.9 GB", "3", "2"
    public let unit: String       // "of junk", "items worth a look", "tasks", "updates", "of clutter"
    public let detail: String
}

public struct CheckupSummary: Hashable, Sendable {
    public let results: [AreaResult]           // always five, in CleanerArea order
    public var withFindings: [AreaResult] { results.filter(\.hasFindings) }
    public var cleanAreas: [CleanerArea] { results.filter { !$0.hasFindings }.map(\.area) }

    public static func make(_ input: CheckupInput) -> CheckupSummary {
        CheckupSummary(results: [
            cleanup(input),
            protection(input),
            performance(input),
            applications(input),
            clutter(input),
        ])
    }

    private static let emptyDetail = "Nothing to do"

    private static func result(_ area: CleanerArea, hasFindings: Bool, headline: String = "",
                               unit: String = "", detail: String = "") -> AreaResult {
        guard hasFindings else {
            return AreaResult(area: area, hasFindings: false, headline: "", unit: "", detail: emptyDetail)
        }
        return AreaResult(area: area, hasFindings: true, headline: headline, unit: unit, detail: detail)
    }

    private static func cleanup(_ input: CheckupInput) -> AreaResult {
        result(.cleanup, hasFindings: input.junkBytes >= 1_048_576,
               headline: bytes(input.junkBytes), unit: "of junk",
               detail: "\(bytes(input.junkSafeBytes)) safe to remove")
    }

    private static func protection(_ input: CheckupInput) -> AreaResult {
        result(.protection, hasFindings: input.findings > 0,
               headline: "\(input.findings)",
               unit: input.findings == 1 ? "item worth a look" : "items worth a look",
               detail: input.likelyAdware > 0
                   ? "\(input.likelyAdware) likely adware"
                   : "In login programs, extensions and apps")
    }

    private static func performance(_ input: CheckupInput) -> AreaResult {
        result(.performance, hasFindings: input.tasks > 0,
               headline: "\(input.tasks)",
               unit: input.tasks == 1 ? "task" : "tasks",
               detail: "Suggestions to keep your Mac running well")
    }

    private static func applications(_ input: CheckupInput) -> AreaResult {
        result(.applications, hasFindings: input.updates > 0,
               headline: "\(input.updates)",
               unit: input.updates == 1 ? "update" : "updates",
               detail: updateNames(input.updateNames))
    }

    private static func clutter(_ input: CheckupInput) -> AreaResult {
        let count = input.duplicateGroups + input.similarGroups + input.largeOldCount
        return result(.clutter, hasFindings: count > 0,
                      headline: bytes(input.duplicateBytes + input.largeOldBytes),
                      unit: "of clutter",
                      detail: "\(input.duplicateGroups) duplicate sets, \(input.largeOldCount) large or old files")
    }

    /// "A, B" for up to two names, "A, B and 1 more" beyond that.
    private static func updateNames(_ names: [String]) -> String {
        guard !names.isEmpty else { return "Apps with a newer version" }
        if names.count <= 2 { return names.joined(separator: ", ") }
        return "\(names[0]), \(names[1]) and \(names.count - 2) more"
    }

    private static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: value)
    }
}
