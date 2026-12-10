import AppKit
import SwiftUI

/// Where the suggestion card goes, in AppKit global coordinates.
enum CardPlacement {
    private static let gap: CGFloat = 6

    /// Below the anchor (6 pt gap). Flips above when it would leave `screen`; clamped inside `screen` horizontally.
    static func origin(anchor: CGRect, size: CGSize, screen: CGRect) -> CGPoint {
        let x = max(screen.minX, min(anchor.minX, screen.maxX - size.width))
        var y = anchor.minY - gap - size.height
        if y < screen.minY {
            // The upper clamp only matters when neither side of the word has room.
            y = max(screen.minY, min(anchor.maxY + gap, screen.maxY - size.height))
        }
        return CGPoint(x: x, y: y)
    }
}

/// A small card of suggestions next to a flagged word. It never takes the
/// keyboard, so the app being typed in keeps its caret.
@MainActor
public final class SuggestionCardController: SuggestionCardPresenting {
    private static let cornerRadius: CGFloat = Look.Radius.tile

    private var panel: NSPanel?

    public init() {}

    public var isVisible: Bool { panel?.isVisible ?? false }

    public func show(_ content: SuggestionCardContent, anchor: CGRect, actions: SuggestionCardActions) {
        let panel = self.panel ?? Self.makePanel()
        self.panel = panel

        let hosting = makeContentView(content, actions: actions)
        let size = hosting.fittingSize
        hosting.sizingOptions = []

        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = Self.roundedMask(radius: Self.cornerRadius)
        hosting.frame = background.bounds
        hosting.autoresizingMask = [.width, .height]
        background.addSubview(hosting)
        panel.contentView = background

        let origin = CardPlacement.origin(anchor: anchor, size: size, screen: Self.visibleFrame(for: anchor))
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.invalidateShadow()
        panel.orderFront(nil)
    }

    public func hide() {
        panel?.orderOut(nil)
        // Drops the card's text and its actions.
        panel?.contentView = nil
    }

    /// Every action closes the card first, so one that shows another card keeps it.
    func makeContentView(_ content: SuggestionCardContent,
                         actions: SuggestionCardActions) -> NSHostingView<SuggestionCardView> {
        let dismissing = SuggestionCardActions(
            apply: { [weak self] suggestion in
                self?.hide()
                actions.apply(suggestion)
            },
            ignore: { [weak self] in
                self?.hide()
                actions.ignore()
            },
            learn: { [weak self] in
                self?.hide()
                actions.learn()
            },
            neverInApp: { [weak self] in
                self?.hide()
                actions.neverInApp()
            }
        )
        return FirstMouseHostingView(rootView: SuggestionCardView(content: content, actions: dismissing))
    }

    private static func makePanel() -> NSPanel {
        // A plain NSPanel without a title bar cannot become key.
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Spelling & Grammar Suggestions"
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        return panel
    }

    private static func visibleFrame(for anchor: CGRect) -> CGRect {
        let centre = CGPoint(x: anchor.midX, y: anchor.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(centre) }
            ?? NSScreen.screens.first { $0.frame.intersects(anchor) }
            ?? NSScreen.main
        return screen?.visibleFrame ?? anchor.insetBy(dx: -1_000, dy: -1_000)
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Takes the first click while another app is active.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct SuggestionCardView: View {
    static let width: CGFloat = 280
    private static let shownSuggestions = 3

    let content: SuggestionCardContent
    let actions: SuggestionCardActions

    private var issue: WritingIssue { content.issue }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            suggestions
            Divider()
            HStack(spacing: 6) {
                Button("Ignore") { actions.ignore() }
                if issue.kind == .spelling {
                    Button("Add to Dictionary") { actions.learn() }
                }
                Spacer(minLength: 0)
                Menu {
                    Button("Don't Check in \(content.appName ?? "This App")") { actions.neverInApp() }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: Self.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var header: some View {
        switch issue.kind {
        case .spelling:
            Text(issue.flagged)
                .strikethrough()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityLabel("Misspelled: \(issue.flagged)")
        case .grammar:
            Text(issue.message ?? "Possible grammar mistake.")
                .font(.callout)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var suggestions: some View {
        if issue.suggestions.isEmpty {
            Text("No suggestions.")
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(issue.suggestions.prefix(Self.shownSuggestions).enumerated()), id: \.offset) { _, suggestion in
                    Button { actions.apply(suggestion) } label: {
                        Text(suggestion)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }
}
