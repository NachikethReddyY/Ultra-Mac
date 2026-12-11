import Foundation

/// The Cleaner's pages, in sidebar order. ⌘1 to ⌘8 follow this order.
public enum CleanerPage: String, CaseIterable, Hashable, Sendable, Identifiable {
    case checkup, cleanup, protection, performance, applications, clutter, diskAnalyzer, settings
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .checkup: "Checkup"
        case .cleanup: "Cleanup"
        case .protection: "Protection"
        case .performance: "Performance"
        case .applications: "Applications"
        case .clutter: "Clutter"
        case .diskAnalyzer: "Disk Analyzer"
        case .settings: "Settings"
        }
    }
    public var symbol: String {
        switch self {
        case .checkup: "stethoscope"
        case .cleanup: "bubbles.and.sparkles"
        case .protection: "checkmark.shield"
        case .performance: "gauge.with.dots.needle.67percent"
        case .applications: "app.badge"
        case .clutter: "doc.on.doc"
        case .diskAnalyzer: "chart.pie"
        case .settings: "gearshape"
        }
    }
    /// The matching area; nil for checkup, disk analyzer and settings.
    public var area: CleanerArea? {
        switch self {
        case .cleanup: .cleanup
        case .protection: .protection
        case .performance: .performance
        case .applications: .applications
        case .clutter: .clutter
        case .checkup, .diskAnalyzer, .settings: nil
        }
    }
}

/// The five areas a checkup covers, in card order.
public enum CleanerArea: String, CaseIterable, Hashable, Sendable, Identifiable {
    case cleanup, protection, performance, applications, clutter
    public var id: String { rawValue }
    public var title: String { page.title }
    public var symbol: String { page.symbol }
    public var page: CleanerPage {
        switch self {
        case .cleanup: .cleanup
        case .protection: .protection
        case .performance: .performance
        case .applications: .applications
        case .clutter: .clutter
        }
    }
}

/// Artwork kinds for HeroOrb: the five areas plus the checkup and the disk analyzer.
public enum CleanerHeroKind: String, CaseIterable, Hashable, Sendable {
    case checkup, cleanup, protection, performance, applications, clutter, disk
    public var symbol: String {
        switch self {
        case .checkup: "stethoscope"
        case .cleanup: "bubbles.and.sparkles"
        case .protection: "checkmark.shield"
        case .performance: "gauge.with.dots.needle.67percent"
        case .applications: "app.badge"
        case .clutter: "doc.on.doc"
        case .disk: "chart.pie"
        }
    }
    public init(_ area: CleanerArea) {
        switch area {
        case .cleanup: self = .cleanup
        case .protection: self = .protection
        case .performance: self = .performance
        case .applications: self = .applications
        case .clutter: self = .clutter
        }
    }
}

public extension CleanerService.Phase {
    /// Named to avoid clashing with private helpers in older view files.
    var isRunning: Bool {
        if case .working = self { return true }
        return false
    }
    var isDone: Bool {
        if case .finished = self { return true }
        return false
    }
    var runningMessage: String? {
        if case .working(let message) = self { return message }
        return nil
    }
    var finishedDate: Date? {
        if case .finished(let date) = self { return date }
        return nil
    }
}
