# Cleaner UI polish: build plan

Date: 2026-12-10. Status: ready to build. Presentation only. Every scanner,
`CleanerService` call, binding, keyboard shortcut, accessibility label,
confirmation and the review/DeletionEngine flow stays exactly as it is.

Read first: `Sources/UltraMacCore/UI/Look.swift`,
`Sources/UltraMacCore/Cleaner/UI/Design/*.swift`,
`docs/superpowers/plans/2026-12-10-cleaner-redesign.md` §0 (worker rules 2, 3,
4, 5, 7, 8, 10 still apply).

---

## 0. Rules for every worker

1. Touch **only** the files your package lists. If something else needs a
   change, stop and say so in your report.
2. **Presentation only.** Do not change: any `service.*` call, any `Binding`
   get/set body, `.task`, `.sheet`, `.onChange`, `.searchable`, toolbar items,
   `.keyboardShortcut(...)`, `.accessibilityLabel/Hint/Value`, `.help(...)`,
   context menu contents, `Confirm.destructive(...)` calls, button titles,
   or user-facing copy unless this plan gives the new string. Private
   computed properties and helpers (filtering, sorting, `subtitle`, `bytes`,
   `recentReport`, `perform`, `quit`, ...) are kept verbatim; you only rewrite
   the view-building parts.
3. Build blocks come from `Design/PageLayout.swift` (WP-A). Do not invent new
   paddings or fonts: use `PageMetrics`, `Look.Space`, `Look.Radius` and the
   fonts this plan names. Never use `.caption` for a row's second line; use
   `.subheadline`. `.caption` is allowed only inside `StatusChip` and the
   Disk map labels.
4. No `List` on area pages except the Disk Analyzer folder list. No
   `GroupBox`. No `Section(...)` outside `Form`. No `.buttonStyle(.link)`.
5. Every animation checks `accessibilityReduceMotion`; anything translucent
   checks `accessibilityReduceTransparency`; outlines get stronger under
   `colorSchemeContrast == .increased`. The PageLayout components already do
   this, so use them rather than re-implementing.
6. When done: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build`
   must succeed, then the full `swift test` (same env var). Report the result
   lines. No test should need changing; if one fails, stop and report.

---

## 1. Diagnosis (from the screenshots, 1336 × 884 pt window)

Checkup works because it is a **centered composition**: 24 pt margins, a bold
`.title` heading, rounded tinted cards with a big numeral each, generous gaps,
and exactly one prominent action in a `.bar` footer. Every other page is the
opposite:

| Problem | Where | Why it hurts |
| --- | --- | --- |
| Full-bleed tinted hero band with a hard `Divider` under it, orb left, 70 % of the band empty on the right | Cleanup, Protection, Performance, Applications, Clutter | Reads as a web banner, not a Mac view; the empty right side makes the page feel unbalanced; Clutter's band was 300 pt tall. |
| Flat `List(.inset)` running edge to edge (≈1150 pt wide) with 1 px full-width separators | Cleanup, Protection, Applications, Clutter | Name at x=0 and size at x=1100: the eye cannot connect them. No containers, so nothing groups. |
| Section headers are the List's tiny 11 pt gray semibold text | Protection "Login Programs", Applications "Updates Available"/"All Applications", Clutter "Large and Old Files" | No hierarchy: headers are weaker than row text. |
| Rows of 2–3 lines of 11–12 pt `.caption` gray text | every list row (paths, notes, reasons, "Last opened") | Dense, low contrast, hard to scan. |
| Gray boxes inside gray boxes | Performance: `GroupBox` → `lookTile` "Pressure"/"Swap" tiles; table inside `GroupBox` | Muddy, no figure/ground. |
| `Table` with an empty fourth column and a hidden "Quit…" text link | Performance | Wasted width; the only action is invisible. |
| Actions as text links / borderless words floating mid-row | Protection "Reveal", "More ⌄"; Cleanup "Allow…"; Applications disabled "Review Leftovers…" floating under a disclosure | Unclear what is clickable; noisy. |
| Footnotes as a wall of `.footnote` tertiary text | Cleanup "Also checked: Xcode Build Data, …" | Looks like debug output. |
| Disclosure rows that look identical to leaf rows | Cleanup groups/categories, Applications leftovers | No affordance, no nesting. |
| Same app shown twice with the update layout | Applications (Rex in "All Applications" renders as the update row) | `List` row identity collision between the two sections (`offer.id == app.id`). Moving to separate stacks fixes it. |
| Empty/idle states with a gray small title | Disk Analyzer intro (`ContentUnavailableView` restyles the title) | Weak first impression; Checkup's idle uses a bold primary title. |
| Settings: two-row "Status / Open System Settings…", value-less steppers far from their numbers, lone "Add…" rows | Settings | Each control is its own row, so the form is twice as tall as needed. |

---

## 2. Design system (all area pages)

### 2.1 Page anatomy

```
┌ detail column ─────────────────────────────────────────────────────────┐
│ soft area-tint wash (top → center, 9 % → 0 %)                          │
│      ┌ content column: max 920 pt, centered, ≥24 pt side margins ┐     │
│ 20pt │ ╭ Hero card (radius 20, AreaBackdrop, 0.5pt tint stroke) ╮ │     │
│      │ │ (orb 72)  6.9 GB              .largeTitle bold rounded  │ │     │
│      │ │           of junk found       .title3 secondary         │ │     │
│      │ │           note                .callout secondary ≤620pt │ │     │
│      │ ╰─────────────────────────────────────────────────────────╯ │     │
│ 28pt │ [callouts: report / Full Disk Access / notice]              │     │
│ 28pt │ ◉ Section Title            .title3 semibold   [accessory]   │     │
│  8pt │ ╭ section card (radius 12, .quinary fill, 0.5pt separator) ╮│     │
│      │ │ [icon28] Title .body              chip   12.3 MB   (…)  ││ ≥44 │
│      │ │──────── divider inset to text ──────────────────────────  ││     │
│      │ │ [icon28] Title .body                                     ││ ≥52 │
│      │ │          subtitle .subheadline secondary                 ││     │
│      │ ╰──────────────────────────────────────────────────────────╯│     │
│  8pt │   footer text .callout secondary, inset 16                  │     │
│ 32pt └─────────────────────────────────────────────────────────────┘     │
├ SelectionBar (.bar material, 24 pt side padding, .controlSize(.large)) ─┤
│ 3 items selected, 1.2 GB                                  [Review…]     │
└─────────────────────────────────────────────────────────────────────────┘
```

State rules, same on every page (mirrors Checkup):

- **Scanning with nothing to show yet** → full-page `ScanningState` (no hero).
- **Never scanned / nothing found** → hero + `EmptyState` (or full-page
  `EmptyState` where the page has no hero, e.g. Disk Analyzer intro).
- **Has results** → hero + sections. A rescan keeps the results visible and
  shows the `ScanRing` in the hero's trailing slot.

### 2.2 Tokens (`PageMetrics`, new)

| Token | Value | Use |
| --- | --- | --- |
| `readableWidth` | 920 | max width of the content column |
| `margin` | 24 | side margin of the column; SelectionBar side padding |
| `topMargin` / `bottomMargin` | 20 / 32 | column top / bottom |
| `sectionSpacing` | 28 | between hero, callouts and sections |
| `headerGap` | 8 | section header → card, card → footer |
| `cardRadius` | 12 | section cards and callouts (hero keeps `Look.Radius.panel` = 20) |
| `rowInset` | 16 | row horizontal padding |
| `rowVertical` | 10 | row vertical padding |
| `rowHeight` / `richRowHeight` | 44 / 52 | min row height, single line / with subtitle |
| `icon` | 28 | row icon |
| `indent` | 24 | nesting step inside a disclosure |
| `dividerInset` | 56 (= 16 + 28 + 12) | row divider starts under the text |

### 2.3 Type ramp

| Role | Font |
| --- | --- |
| Hero numeral | `.largeTitle.weight(.bold)`, `.fontDesign(.rounded)`, `.monospacedDigit()` (unchanged) |
| Hero caption | `.title3`, secondary |
| Section title | `.title3.weight(.semibold)`, primary, `.isHeader` trait |
| Section subtitle (count · size) | `.subheadline`, secondary, monospaced digits |
| Row title | `.body` (`.body.weight(.medium)` for task/finding/update rows; `.headline` for disclosure group rows) |
| Row subtitle (path, version, "Last opened") | `.subheadline`, secondary, 1 line, middle truncation for paths |
| Row third line / note | `.subheadline`, tertiary, ≤ 2 lines |
| Row size / numbers | `.body`, secondary, `.monospacedDigit()`, `minWidth: 72`, trailing |
| Footers, callout bodies | `.callout`, secondary |
| Chips | `.caption.weight(.semibold)` |

### 2.4 Color and materials

- Area tint = `CleanerHeroKind.tint` (system colors). Used for: page wash,
  hero, section header symbols, `RowIcon(.symbol)` tiles, never for body text.
- Cards: `.quinary` fill + `Color(nsColor: .separatorColor)` stroke (0.6 α,
  0.5 pt; 1.0 α, 1 pt with Increase Contrast). Opaque enough for Reduce
  Transparency, adapts to Dark Mode.
- Selection: `Color.accentColor.opacity(0.16)`; hover: `Color.primary.opacity(0.04)`.
- SelectionBar keeps `.bar` with the Reduce Transparency fallback it has.

### 2.5 Motion

- Hero and the first sections fade/rise in once (`.pageEntrance(i)`):
  spring 0.4 s, bounce 0.15, offset 10 pt → 0, stagger 0.05 s, index capped
  at 5. Reduce Motion: opacity only, 0.2 s ease-out.
- Disclosure chevron rotates 90° with `.smooth(duration: 0.25)`; content
  fades in. Reduce Motion: no animation.
- Row hover highlight fades 0.12 s. Reduce Motion: instant.

### 2.6 Controls

- Primary action of the page: the SelectionBar's `.borderedProminent`
  button (unchanged). Nothing else on the page is prominent.
- Row actions: one `.bordered` `.controlSize(.small)` button at most, plus an
  icon-only `Menu` (`ellipsis.circle`, `.menuStyle(.borderlessButton)`,
  `.menuIndicator(.hidden)`).
- Section-level actions live in the section header's trailing slot as
  `.bordered` `.controlSize(.small)` buttons.
- Toolbar: unchanged (already minimal: sort menu, refresh, search).

---

## 3. Work packages

```
WP-A (first, alone)
   └─► WP-B Cleanup   WP-C Clutter   WP-D Protection   WP-E Performance
       WP-F Applications   WP-G Disk Analyzer   WP-H Settings   WP-I Review sheet
       (all eight are file-disjoint and run in parallel after WP-A is merged)
   └─► WP-Z verification (after all of B–I)
```

| WP | Files (only these) | Budget (changed lines) |
| --- | --- | --- |
| A | new `Cleaner/UI/Design/PageLayout.swift`; edit `Cleaner/UI/Design/AreaComponents.swift`, `Cleaner/UI/CleanerComponents.swift` | 480 |
| B | `Cleaner/UI/Pages/CleanupView.swift` | 300 |
| C | `Cleaner/UI/Pages/ClutterView.swift` | 280 |
| D | `Cleaner/UI/Pages/ProtectionView.swift` | 240 |
| E | `Cleaner/UI/Pages/PerformanceView.swift` | 320 |
| F | `Cleaner/UI/Pages/ApplicationsView.swift`, `Cleaner/UI/Pages/UninstallSheet.swift` | 420 |
| G | `Cleaner/UI/Pages/DiskAnalyzerView.swift`, `Cleaner/UI/Pages/DiskCapacityBar.swift` | 260 |
| H | `Cleaner/UI/CleanerSettingsSections.swift` | 140 |
| I | `Cleaner/UI/CleanerReviewSheet.swift` | 200 |

All paths are under `Sources/UltraMacCore/`. `CheckupView.swift`,
`CleanerFeatureView.swift`, `HeroOrb.swift`, `ScanRing.swift`,
`CleanerStyle.swift`, `TriStateCheckbox.swift`, `DiskMapCanvas.swift` and
everything outside `Cleaner/UI/` are not touched by anyone.

Screenshot conventions for acceptance: screenshots are 2× (2672 px wide for a
1336 pt window). "pt" below = px / 2. The sidebar divider is at x ≈ 372 px
(186 pt).

---

### WP-A: PageLayout components (+ restyle shared pieces)

#### A1. New file `Sources/UltraMacCore/Cleaner/UI/Design/PageLayout.swift`

Write this file. The code below is the spec; keep names and signatures exactly
(other WPs call them). Doc comments: one line each, house style.

```swift
import AppKit
import SwiftUI

/// Layout numbers for the Cleaner's area pages. Only these, never ad hoc values.
enum PageMetrics {
    static let readableWidth: CGFloat = 920
    static let margin: CGFloat = 24
    static let topMargin: CGFloat = 20
    static let bottomMargin: CGFloat = 32
    static let sectionSpacing: CGFloat = 28
    static let headerGap: CGFloat = 8
    static let cardRadius: CGFloat = 12
    static let rowInset: CGFloat = 16
    static let rowVertical: CGFloat = 10
    static let rowHeight: CGFloat = 44
    static let richRowHeight: CGFloat = 52
    static let icon: CGFloat = 28
    static let indent: CGFloat = 24
    /// A row divider starts under the row's text: inset + icon + gap.
    static let dividerInset: CGFloat = rowInset + icon + Look.Space.medium
}

/// A scrolling area page: a centered column of at most `maxWidth` on a soft tint wash.
struct AreaPage<Content: View>: View {
    let kind: CleanerHeroKind
    var maxWidth: CGFloat = PageMetrics.readableWidth
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: PageMetrics.sectionSpacing) {
                content()
            }
            .frame(maxWidth: maxWidth, alignment: .leading)
            .padding(.horizontal, PageMetrics.margin)
            .padding(.top, PageMetrics.topMargin)
            .padding(.bottom, PageMetrics.bottomMargin)
            .frame(maxWidth: .infinity)
        }
        .background { AreaPageBackground(tint: kind.tint) }
    }
}

/// The page's tint wash: strongest at the top, gone by the middle.
struct AreaPageBackground: View {
    let tint: Color

    var body: some View {
        LinearGradient(colors: [tint.opacity(0.09), tint.opacity(0)], startPoint: .top, endPoint: .center)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// A rounded container for rows. `lazy` builds rows as they scroll in, for long lists.
struct SectionCard<Content: View>: View {
    var lazy = false
    @ViewBuilder let content: () -> Content

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PageMetrics.cardRadius, style: .continuous)
        Group {
            if lazy {
                LazyVStack(alignment: .leading, spacing: 0, content: content)
            } else {
                VStack(alignment: .leading, spacing: 0, content: content)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quinary, in: shape)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color(nsColor: .separatorColor).opacity(contrast == .increased ? 1 : 0.6),
                               lineWidth: contrast == .increased ? 1 : 0.5)
        }
    }
}

/// A section title with an optional symbol, subtitle, collapse chevron and trailing accessory.
struct SectionHeader<Accessory: View>: View {
    let title: String
    var subtitle: String?
    var systemImage: String?
    var tint: Color = .secondary
    var isExpanded: Binding<Bool>?
    @ViewBuilder let accessory: () -> Accessory

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: Look.Space.small) {
            if let isExpanded {
                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { isExpanded.wrappedValue.toggle() }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded.wrappedValue ? "Hide \(title)" : "Show \(title)")
            }
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Spacer(minLength: Look.Space.medium)
            accessory()
        }
        .padding(.horizontal, Look.Space.tight)
    }
}

extension SectionHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, systemImage: String? = nil, tint: Color = .secondary,
         isExpanded: Binding<Bool>? = nil) {
        self.init(title: title, subtitle: subtitle, systemImage: systemImage, tint: tint,
                  isExpanded: isExpanded, accessory: { EmptyView() })
    }
}

/// Explanatory text under a section card.
struct SectionFooter<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, PageMetrics.rowInset)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension SectionFooter where Content == Text {
    init(_ text: String) {
        self.init { Text(text) }
    }
}

/// Header, card and optional footer: the standard section of an area page.
struct CleanerSection<Accessory: View, Content: View>: View {
    let title: String
    var subtitle: String?
    var systemImage: String?
    var tint: Color = .secondary
    var footer: String?
    var lazy = false
    @ViewBuilder let accessory: () -> Accessory
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: PageMetrics.headerGap) {
            SectionHeader(title: title, subtitle: subtitle, systemImage: systemImage, tint: tint,
                          accessory: accessory)
            SectionCard(lazy: lazy, content: content)
            if let footer {
                SectionFooter(footer)
            }
        }
    }
}

extension CleanerSection where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, systemImage: String? = nil, tint: Color = .secondary,
         footer: String? = nil, lazy: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, subtitle: subtitle, systemImage: systemImage, tint: tint, footer: footer,
                  lazy: lazy, accessory: { EmptyView() }, content: content)
    }
}

/// Rows of a card with a divider above every row but the first.
struct CardRows<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let data: Data
    let dividerInset: CGFloat
    let row: (Data.Element) -> Row

    init(_ data: Data, dividerInset: CGFloat = PageMetrics.dividerInset,
         @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.data = data
        self.dividerInset = dividerInset
        self.row = row
    }

    var body: some View {
        ForEach(Array(data.enumerated()), id: \.element.id) { index, element in
            row(element)
                .overlay(alignment: .top) {
                    if index > 0 {
                        Divider().padding(.leading, dividerInset)
                    }
                }
        }
    }
}

/// The hover and selection fill behind a row.
struct RowHighlight: View {
    var isSelected = false
    var isHovered = false

    var body: some View {
        if isSelected {
            Color.accentColor.opacity(0.16)
        } else if isHovered {
            Color.primary.opacity(0.04)
        } else {
            Color.clear
        }
    }
}

/// A standard row: leading accessories, title, up to two secondary lines, trailing content.
struct CleanerRow<Leading: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    var detail: String?
    var titleFont: Font = .body
    var subtitleLines = 1
    var isSelected = false
    var isDimmed = false
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        HStack(alignment: .center, spacing: Look.Space.medium) {
            leading()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(titleFont)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(subtitleLines)
                        .truncationMode(.middle)
                }
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }
            .accessibilityElement(children: .combine)
            .layoutPriority(1)
            Spacer(minLength: Look.Space.medium)
            trailing()
        }
        .padding(.horizontal, PageMetrics.rowInset)
        .padding(.vertical, PageMetrics.rowVertical)
        .frame(maxWidth: .infinity,
               minHeight: subtitle == nil ? PageMetrics.rowHeight : PageMetrics.richRowHeight,
               alignment: .leading)
        .opacity(isDimmed ? 0.65 : 1)
        .background { RowHighlight(isSelected: isSelected, isHovered: hovered) }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
    }
}

extension CleanerRow where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, detail: String? = nil, titleFont: Font = .body,
         subtitleLines: Int = 1, isSelected: Bool = false, isDimmed: Bool = false,
         @ViewBuilder leading: @escaping () -> Leading) {
        self.init(title: title, subtitle: subtitle, detail: detail, titleFont: titleFont,
                  subtitleLines: subtitleLines, isSelected: isSelected, isDimmed: isDimmed,
                  leading: leading, trailing: { EmptyView() })
    }
}

/// A row's icon: a file's Finder icon, or an SF Symbol on a tinted rounded tile.
struct RowIcon: View {
    enum Source {
        case file(URL)
        case symbol(String, Color)
    }

    let source: Source
    let size: CGFloat

    init(_ source: Source, size: CGFloat = PageMetrics.icon) {
        self.source = source
        self.size = size
    }

    var body: some View {
        Group {
            switch source {
            case .file(let url):
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .interpolation(.high)
            case .symbol(let name, let tint):
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .fill(tint.opacity(0.15))
                    Image(systemName: name)
                        .font(size >= 36 ? .title3 : .body)
                        .fontWeight(.medium)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(tint)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A small capsule label: neutral, or tinted for status. Outlined under Increase Contrast.
struct StatusChip: View {
    let title: String
    let systemImage: String?
    let tint: Color?

    @Environment(\.colorSchemeContrast) private var contrast

    init(_ title: String, systemImage: String? = nil, tint: Color? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: Look.Space.tight) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(tint ?? Color.secondary)
            }
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint == nil ? Color.secondary : Color.primary)
        .padding(.horizontal, Look.Space.small)
        .padding(.vertical, 3)
        .background(tint.map { AnyShapeStyle($0.opacity(0.15)) } ?? AnyShapeStyle(.quaternary), in: Capsule())
        .overlay {
            if contrast == .increased || tint != nil {
                Capsule().strokeBorder((tint ?? Color.primary).opacity(contrast == .increased ? 0.8 : 0.4),
                                       lineWidth: contrast == .increased ? 1 : 0.5)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// A one-card message with an icon, a title, optional text and trailing actions.
struct InfoCallout<Actions: View>: View {
    let title: String
    var message: String?
    let systemImage: String
    var tint: Color = .secondary
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        SectionCard {
            HStack(alignment: .center, spacing: Look.Space.medium) {
                RowIcon(.symbol(systemImage, tint), size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if let message {
                        Text(message)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: Look.Space.medium)
                actions()
            }
            .padding(PageMetrics.rowInset)
        }
    }
}

extension InfoCallout where Actions == EmptyView {
    init(title: String, message: String? = nil, systemImage: String, tint: Color = .secondary) {
        self.init(title: title, message: message, systemImage: systemImage, tint: tint, actions: { EmptyView() })
    }
}

/// A centered empty or intro state: an orb or symbol, a bold title, a message and actions.
struct EmptyState<Actions: View>: View {
    let title: String
    let message: String
    var kind: CleanerHeroKind?
    var systemImage: String?
    var tint: Color = .secondary
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: Look.Space.large) {
            if let kind {
                HeroOrb(kind: kind, size: 120)
            } else if let systemImage {
                Image(systemName: systemImage)
                    .font(.largeTitle)
                    .imageScale(.large)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            VStack(spacing: Look.Space.small) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 480)
            HStack(spacing: Look.Space.medium) {
                actions()
            }
            .controlSize(.large)
        }
        .padding(.vertical, 48)
        .padding(.horizontal, PageMetrics.margin)
        .frame(maxWidth: .infinity)
    }
}

extension EmptyState where Actions == EmptyView {
    init(title: String, message: String, kind: CleanerHeroKind? = nil, systemImage: String? = nil,
         tint: Color = .secondary) {
        self.init(title: title, message: message, kind: kind, systemImage: systemImage, tint: tint,
                  actions: { EmptyView() })
    }
}

/// Disclosure rows inside a card: a leading chevron, the whole row toggles, content indented.
struct CardDisclosureStyle: DisclosureGroupStyle {
    var indent: CGFloat = PageMetrics.indent

    func makeBody(configuration: Configuration) -> some View {
        CardDisclosure(configuration: configuration, indent: indent)
    }
}

private struct CardDisclosure: View {
    let configuration: DisclosureGroupStyleConfiguration
    let indent: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Look.Space.small) {
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                configuration.label
            }
            .padding(.horizontal, PageMetrics.rowInset)
            .padding(.vertical, PageMetrics.rowVertical)
            .frame(maxWidth: .infinity, minHeight: PageMetrics.richRowHeight, alignment: .leading)
            .background { RowHighlight(isHovered: hovered) }
            .contentShape(Rectangle())
            .onTapGesture(perform: toggle)
            .onHover { hovered = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: configuration.isExpanded ? "Collapse" : "Expand", toggle)
            if configuration.isExpanded {
                Divider().padding(.leading, PageMetrics.rowInset + indent)
                VStack(alignment: .leading, spacing: 0) {
                    configuration.content
                }
                .padding(.leading, indent)
                .transition(.opacity)
            }
        }
    }

    private func toggle() {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
            configuration.$isExpanded.wrappedValue.toggle()
        }
    }
}

extension DisclosureGroupStyle where Self == CardDisclosureStyle {
    static var card: CardDisclosureStyle { CardDisclosureStyle() }
    static func card(indent: CGFloat) -> CardDisclosureStyle { CardDisclosureStyle(indent: indent) }
}

/// Fades and lifts a page block in once. Reduce Motion: a short fade only.
private struct PageEntrance: ViewModifier {
    let index: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            .onAppear {
                guard !shown else { return }
                let animation: Animation = reduceMotion
                    ? .easeOut(duration: 0.2)
                    : .spring(duration: 0.4, bounce: 0.15).delay(0.05 * Double(min(index, 5)))
                withAnimation(animation) { shown = true }
            }
    }
}

extension View {
    /// Entrance for the hero (0) and the page's first sections (1, 2, …).
    func pageEntrance(_ index: Int) -> some View {
        modifier(PageEntrance(index: index))
    }
}
```

Add `#Preview("Page layout")` at the end showing an `AreaPage(kind: .cleanup)`
with an `AreaHeader`, an `InfoCallout`, and a `CleanerSection` holding three
`CleanerRow`s via `CardRows` (use a local `struct Demo: Identifiable`), framed
900 × 700.

If a line does not compile as written (for example
`configuration.$isExpanded`), fix it with the smallest equivalent change and
say so in the report. Do not change any public name or parameter label.

#### A2. Edit `Design/AreaComponents.swift`

1. **`AreaHeader`**: same stored properties and both inits (signature
   unchanged). Add `@Environment(\.colorSchemeContrast) private var contrast`.
   Replace `body` with a rounded card (it now lives inside the content
   column, no `Divider`, no outer `VStack`):

   ```swift
   var body: some View {
       let shape = RoundedRectangle(cornerRadius: Look.Radius.panel, style: .continuous)
       HStack(alignment: .center, spacing: Look.Space.large + Look.Space.tight) {
           HeroOrb(kind: kind, size: CleanerStyle.headerOrb, isActive: isScanning)
           VStack(alignment: .leading, spacing: Look.Space.tight) {
               // value Text: unchanged (font, design, digits, contentTransition, animation)
               Text(caption).font(.title3).foregroundStyle(.secondary)
               if let note {
                   Text(note)
                       .font(.callout)
                       .foregroundStyle(.secondary)
                       .frame(maxWidth: 620, alignment: .leading)
                       .fixedSize(horizontal: false, vertical: true)
               }
           }
           Spacer(minLength: Look.Space.large)
           trailing()
       }
       .padding(.horizontal, PageMetrics.margin)
       .padding(.vertical, 20)
       .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
       .background { AreaBackdrop(tint: kind.tint).clipShape(shape) }
       .overlay {
           shape.strokeBorder(kind.tint.opacity(contrast == .increased ? 0.7 : 0.2),
                              lineWidth: contrast == .increased ? 1 : 0.5)
       }
       .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
   }
   ```
2. **`SelectionBar`**: summary font `.callout` → `.body`; HStack padding
   `.horizontal, Look.Space.large` → `PageMetrics.margin`; add
   `.controlSize(.large)` to the HStack; add `.frame(minHeight: 52)` on the
   HStack after the padding. Nothing else.
3. `AreaCard`, `AreaCardSurface`, `AreaCardFace`, `ScanningState`: unchanged.
   Update the `#Preview("Area header")` to `.padding(24).frame(width: 880)`.

#### A3. Edit `CleanerComponents.swift`

1. **`CleanerItemRow`** (init and stored properties unchanged). Add
   `@State private var hovered = false` and
   `@Environment(\.accessibilityReduceMotion) private var reduceMotion`. New body:
   - `HStack(spacing: Look.Space.medium)`: checkbox (unchanged) →
     `RowIcon(.file(item.url))` (28 pt, replaces the 20 pt image) → `info` →
     `Spacer(minLength: Look.Space.medium)` → if `item.risk != .safe`
     `StatusChip(item.risk.title)` → size `Text(size).font(.body).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 72, alignment: .trailing)`
     → `moreMenu`.
   - Then `.padding(.horizontal, PageMetrics.rowInset)`,
     `.padding(.vertical, PageMetrics.rowVertical)`,
     `.frame(maxWidth: .infinity, minHeight: PageMetrics.richRowHeight, alignment: .leading)`,
     `.background { RowHighlight(isHovered: hovered) }`,
     `.contentShape(Rectangle())`, `.onHover { hovered = $0 }`,
     `.animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)`,
     then the existing `.help` and `.contextMenu`.
   - `info`: name `.body` 1 line; path `.subheadline` secondary 1 line
     middle truncation; note `.subheadline` `.tertiary` `.lineLimit(2)`.
     Keep its accessibility modifiers.
   - `moreMenu`: label `Image(systemName: "ellipsis.circle").symbolRenderingMode(.hierarchical).foregroundStyle(.secondary)`;
     add `.menuIndicator(.hidden)`; keep style, `.fixedSize()`, a11y label.
   - Divider inset for rows with a checkbox: callers pass
     `dividerInset: PageMetrics.dividerInset + 28` to `CardRows`.
2. **`CleanerPhaseView`**: `.finished` text `.caption` → `.subheadline`;
   `.working` row unchanged.
3. **`CleanerReportBanner`**: wrap the content in `SectionCard { … }` with
   `.padding(PageMetrics.rowInset)` inside (remove the `.quinary` background
   and the old padding). Headline `Label` gets `.font(.headline)`. The
   skipped list: `.caption` → `.subheadline` (path primary, reason
   secondary), `spacing: Look.Space.small`. Undo button gets
   `.buttonStyle(.bordered)`.
4. **`FullDiskAccessBanner`**: body becomes
   `InfoCallout(title: "Allow Full Disk Access to see more", message: "Adds the Trash, Mail downloads and app containers. Turn on Ultra Mac in Privacy & Security.", systemImage: "lock.open.display", tint: .orange) { Button("Open Settings…", action: onOpen).buttonStyle(.bordered) }`.

**Acceptance (WP-A):** build passes; the preview renders; Checkup still looks
as in `checkup_done.png` except the two banners are now 12 pt-radius cards
with an icon tile (allowed).

---

### WP-B: Cleanup (`Pages/CleanupView.swift`)

Target tree (keep `body`'s modifiers `.searchable`, `.toolbar`,
`.navigationTitle`, `.navigationSubtitle`, `.task`, `.sheet` exactly):

```
body:
  page                                  // see below
    .safeAreaInset(edge: .bottom, spacing: 0) { selectionBar }
    …existing modifiers…

page (@ViewBuilder):
  if phase.isRunning && visibleGroups.isEmpty && trashItems.isEmpty:
      ScanningState(kind: .cleanup, …same args…)           // full page
  else:
      AreaPage(kind: .cleanup) {
          AreaHeader(…unchanged args and trailing ScanRing…).pageEntrance(0)
          if let report = recentReport { CleanerReportBanner(…) }   // no extra padding
          if !unreadable.isEmpty { accessCallout }
          content                                                    // below
          if let error = service.lastError { Text(error).font(.callout).foregroundStyle(Look.Status.error) }
      }
```

`content`:

- Empty cases (inside the AreaPage, under the hero):
  - `phase == .idle` → `EmptyState(title: "Not Scanned Yet", message: "Scan to see caches, logs and downloads that can go.", systemImage: "magnifyingglass")`.
  - `!needle.isEmpty` → `ContentUnavailableView.search(text: needle).frame(minHeight: 240)`.
  - else → `EmptyState(title: "No Junk Found", message: "Caches, logs and downloads are already tidy.", systemImage: "checkmark.circle", tint: .green)`.
- Otherwise:
  1. If `!visibleGroups.isEmpty`: a `VStack(alignment: .leading, spacing: PageMetrics.headerGap)` containing
     - `SectionHeader(title: "Junk", subtitle: "\(CleanerFormat.bytes(<sum of visible groups>)) in \(CleanerFormat.count(visibleGroups.count, "group"))", systemImage: CleanerPage.cleanup.symbol, tint: tint)`
     - `SectionCard { CardRows(visibleGroups.map(GroupRow.init)) … }` — simpler:
       `SectionCard { ForEach(Array(visibleGroups.enumerated()), id: \.element) { index, group in groupDisclosure(group).overlay(alignment: .top) { if index > 0 { Divider() } } } }`
     - if `phase.isDone && !empty.isEmpty`: `SectionFooter("Also checked and nothing found: \(empty.map(\.title).joined(separator: ", ")).")`
     - `.pageEntrance(1)` on the VStack.
  2. If `!trashItems.isEmpty`: `CleanerSection(title: JunkGroup.trash.title, subtitle: CleanerFormat.bytes(bytes(service.trashItems)), systemImage: JunkGroup.trash.symbol, tint: .secondary) { Button("Empty Trash Items…", action: confirmEmptyTrash).buttonStyle(.bordered).controlSize(.small) } content: { DisclosureGroup { CardRows(trashItems) { CleanerItemRow(item: $0, isOn: nil, onQuickLook: …) } } label: { Text(CleanerFormat.count(trashItems.count, "item") + " in the Trash").font(.body) } .disclosureGroupStyle(.card) }` then `.pageEntrance(2)`.

`groupDisclosure(group)`:
```
DisclosureGroup {
    CardRows(visibleCategories(in: group), dividerInset: PageMetrics.rowInset) { category in
        DisclosureGroup {
            CardRows(items(in: category), dividerInset: PageMetrics.dividerInset + 28) { item in
                CleanerItemRow(…unchanged args…)
            }
        } label: { categoryLabel(category) }
    }
} label: { groupLabel(group) }
.disclosureGroupStyle(.card)
```
(`JunkCategory` must be `Identifiable` for `CardRows`; it is already used in
`ForEach(visibleCategories(in:))`, so it is. `JunkGroup` is used with
`ForEach(visibleGroups)` too, so `id: \.self` / `\.element` works.)

`groupLabel(group)`: `HStack(spacing: Look.Space.medium)` →
`TriStateCheckbox(…unchanged…).fixedSize()` →
`RowIcon(.symbol(group.symbol, tint))` →
`VStack(alignment: .leading, spacing: 2) { Text(group.title).font(.headline); Text(visibleCategories(in: group).map(\.title).joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }` →
`Spacer(minLength: Look.Space.medium)` → risk `StatusChip(group.risk.title)` if
not safe → size `Text(…).font(.body.weight(.semibold)).monospacedDigit().frame(minWidth: 72, alignment: .trailing)`.

`categoryLabel(category)`: `HStack(alignment: .center, spacing: Look.Space.medium)`
→ checkbox unchanged → `VStack(alignment: .leading, spacing: 2) { Text(category.title).font(.body); Text(category.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }`
→ Spacer → `StatusChip(category.risk.title)` if not safe → size `.body`
secondary monospaced `minWidth: 72` trailing.

`accessCallout`: `InfoCallout(title: "Some places need Full Disk Access", message: unreadable.map(\.title).joined(separator: ", "), systemImage: "lock", tint: .orange) { Button("Allow…", action: openFullDiskAccess).buttonStyle(.bordered) }`.
Move the `unreadable` / `empty` computations from `footnotes` into two
private computed properties; delete `footnotes` and `riskTag`.

Delete: the `List`, `.listStyle`, `footnotes`, `riskTag`, outer `VStack(spacing: 0)`,
the `.padding(Look.Space.large)` on the report banner, the `HeroOrb` inside
`ContentUnavailableView`.

**Acceptance (screenshot of Cleanup with results):**
- Hero is a rounded card; its left edge is ≥ 24 pt right of the sidebar
  divider and the column is ≤ 920 pt wide, centered (equal side gaps ± 2 pt).
- "Junk" header in ≥ 15 pt semibold primary text above a rounded card.
- Group row ≥ 52 pt tall with chevron, checkbox, green icon tile, two lines,
  size; expanding it shows indented category rows; expanding a category
  shows item rows with 28 pt icons, each ≥ 52 pt.
- No 11–12 pt gray footnote wall; "Also checked…" is a `.callout` footer under
  the card; Full Disk Access is a card with a bordered "Allow…" button.
- SelectionBar unchanged in behavior; Review… still prominent.

---

### WP-C: Clutter (`Pages/ClutterView.swift`)

```
body:
  page.safeAreaInset(edge: .bottom, spacing: 0) { selectionBar }
      …existing modifiers unchanged…

page:
  if phase.isRunning && !hasFiles: ScanningState(kind: .clutter, …same…)
  else AreaPage(kind: .clutter) {
      AreaHeader(…unchanged…).pageEntrance(0)
      if let report = recentReport { CleanerReportBanner(…) }
      content
      if let error = service.lastError { Text(error).font(.callout).foregroundStyle(Look.Status.error) }
  }
```

`content`:
- `!hasFiles`: idle → `EmptyState(title: "Not Scanned Yet", message: "Scan to find duplicates, similar images, and large or old files.", systemImage: "magnifyingglass")`;
  done → `EmptyState(title: "No Clutter Found", message: "Duplicates, similar images, and large or old files are not piling up.", systemImage: "checkmark.circle", tint: .teal)`.
- search with no match → `ContentUnavailableView.search(text: needle).frame(minHeight: 240)`.
- Otherwise up to three sections, each a
  `VStack(alignment: .leading, spacing: PageMetrics.headerGap)`:
  1. **Duplicates** (if `!duplicateGroups.isEmpty`):
     `SectionHeader(title: "Duplicates", subtitle: "\(CleanerFormat.count(duplicateGroups.count, "set")) · \(CleanerFormat.bytes(duplicateGroups.reduce(0) { $0 + $1.reclaimableBytes })) can be freed", systemImage: "doc.on.doc", tint: CleanerHeroKind.clutter.tint, isExpanded: $showDuplicates)`;
     `if showDuplicates { SectionCard(lazy: true) { CardRows(duplicateGroups, dividerInset: PageMetrics.rowInset) { group in DisclosureGroup { CardRows(group.items.filter(matches), dividerInset: PageMetrics.dividerInset + 28) { row($0, detail: nil) } } label: { setLabel(…same args…) }.disclosureGroupStyle(.card) } } }`
     `.pageEntrance(1)`.
  2. **Similar Images**: same pattern, `systemImage: "photo.on.rectangle"`,
     subtitle `CleanerFormat.count(similarGroups.count, "set")`,
     `isExpanded: $showSimilar`, `.pageEntrance(2)`.
  3. **Large and Old Files**: header `systemImage: "externaldrive"`,
     subtitle `"\(CleanerFormat.count(largeOld.count, "file")) · \(CleanerFormat.bytes(bytes(largeOld)))"`,
     `isExpanded: $showLarge`; card `SectionCard(lazy: true) { CardRows(largeOld, dividerInset: PageMetrics.dividerInset + 28) { row($0, detail: lastOpened($0)) } }`;
     footer `SectionFooter("Nothing is selected for you. Tick files, then review them.")`;
     `.pageEntrance(3)`.

`setLabel(...)` (signature unchanged): `HStack(spacing: Look.Space.medium)` →
`if let first { RowIcon(.file(first), size: 32) }` →
`VStack(alignment: .leading, spacing: 2) { Text(title).font(.body.weight(.medium)).lineLimit(1); Text(detail).font(.subheadline).foregroundStyle(.secondary); if let note { Text(note).font(.subheadline).foregroundStyle(.tertiary) } }`
→ Spacer → `Button("Select All but Newest", action: selectAll).buttonStyle(.bordered).controlSize(.small)`.

Delete: `List`, `Section(isExpanded:)`, `.listStyle`, outer `VStack(spacing: 0)`,
the report banner's `.padding`, the `HeroOrb` inside `ContentUnavailableView`.

**Acceptance (Clutter screenshot):** hero card ≤ 140 pt tall (the old one was
~300 pt); "Large and Old Files" header ≥ 15 pt semibold with a chevron that
collapses the card; the D3EfT.mp4 row is ≥ 52 pt with a 28 pt icon, "Check
First" chip, size and an ellipsis menu inside a rounded card; column
centered ≤ 920 pt.

---

### WP-D: Protection (`Pages/ProtectionView.swift`)

```
body:
  page …existing modifiers unchanged…

page:
  if scanning && service.protection.findings.isEmpty: ScanningState(kind: .protection, …same…)
  else AreaPage(kind: .protection) {
      AreaHeader(…unchanged…).pageEntrance(0)
      if let notice { InfoCallout(title: notice, systemImage: "exclamationmark.circle", tint: .orange) }
      if findings.isEmpty {
          EmptyState(title: "Nothing Worth a Look", message: "Login programs, browser extensions and apps look as expected.",
                     systemImage: "checkmark.shield", tint: CleanerHeroKind.protection.tint)
      } else {
          ForEach(Array(kindsWithFindings.enumerated()), id: \.element) { index, kind in
              section(kind).pageEntrance(index + 1)
          }
      }
  }
```

Add `private var kindsWithFindings: [FindingKind] { FindingKind.allCases.filter { kind in findings.contains { $0.kind == kind } } }`.

`section(kind)`:
```
VStack(alignment: .leading, spacing: PageMetrics.headerGap) {
    SectionHeader(title: kind.title, subtitle: CleanerFormat.count(rows.count, "item"),
                  systemImage: kind.symbol, tint: CleanerHeroKind.protection.tint)
    SectionCard { CardRows(rows, dividerInset: PageMetrics.rowInset + 36 + Look.Space.medium) { row($0) } }
    footer(for: kind)            // now returns SectionFooter-wrapped content
}
```
`footer(for:)`: wrap each case in `SectionFooter { … }`; `.browserPolicy`
stays `EmptyView()`; `.networkProxy` HStack keeps its text and button but the
button becomes `.buttonStyle(.bordered).controlSize(.small)`.

`row(finding)` (tint logic unchanged):
```
HStack(alignment: .top, spacing: Look.Space.medium) {
    RowIcon(.symbol(finding.kind.symbol, tint), size: 36)
    VStack(alignment: .leading, spacing: Look.Space.tight) {
        HStack(spacing: Look.Space.small) {
            Text(finding.title).font(.body.weight(.semibold)).lineLimit(1)
            levelTag(finding.level, tint: tint)
        }
        Text(finding.subtitle).font(.subheadline).foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.middle)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(finding.reasons.enumerated()), id: \.offset) { _, reason in
                Text("• " + reason).font(.callout)
            }
        }
        .padding(.top, 2)
    }
    .accessibilityElement(children: .combine)
    Spacer(minLength: Look.Space.medium)
    HStack(spacing: Look.Space.small) {
        if finding.revealURL != nil {
            Button { reveal(finding) } label: { Label("Reveal", systemImage: "magnifyingglass") }
                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Reveal in Finder")
        }
        Menu { commands(for: finding) } label: { Label("More", systemImage: "ellipsis.circle") }
            .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More actions for \(finding.title)")
    }
    .font(.title3)
    .foregroundStyle(.secondary)
}
.padding(.horizontal, PageMetrics.rowInset)
.padding(.vertical, Look.Space.medium)
.frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
.contextMenu { commands(for: finding) }
```
`levelTag(level, tint:)` becomes `StatusChip(level.title, systemImage: level == .likelyAdware ? "exclamationmark.triangle.fill" : "eye", tint: tint)`.

Delete: `List`, `Section`, `.listStyle`, outer `VStack(spacing: 0)`, the
`HeroOrb` in `ContentUnavailableView`.

**Acceptance (Protection screenshot):** "Login Programs" header with a blue
shield-style symbol ≥ 15 pt semibold; the row sits in a rounded card, is
≥ 60 pt tall, shows a 36 pt orange tile, the title with an orange "Worth a
Look" chip beside it, the path in 13 pt secondary, the reason in 12 pt
primary; Reveal and More are icon-only at the right; the footer "Removing a
login program takes effect after you log out." is `.callout` gray under the
card (not bold). The hero note wraps at ≤ 620 pt.

---

### WP-E: Performance (`Pages/PerformanceView.swift`)

```
body:
  Group {
      if store.memory == nil {
          VStack(spacing: Look.Space.large) {
              HeroOrb(kind: .performance, size: CleanerStyle.heroOrb, isActive: true)
              Text(store.phase.runningMessage ?? "Checking processes…").font(.title3).foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
          ScrollViewReader { proxy in
              AreaPage(kind: .performance) {
                  AreaHeader(kind: .performance, value: headerValue, caption: headerCaption,
                             isScanning: store.phase.isRunning).pageEntrance(0)
                  if !store.tasks.isEmpty { tasksSection(proxy).pageEntrance(1) }
                  memorySection.pageEntrance(2)
                  processesSection.id("processes").pageEntrance(3)
                  startupSection
              }
          }
      }
  }
  …existing .navigationTitle/.navigationSubtitle/.toolbar/.task unchanged…
```
Remove the `.safeAreaInset(edge: .top)` header.

1. **Tasks** — `CleanerSection(title: "Tasks", systemImage: "checklist", tint: .orange) { CardRows(store.tasks, dividerInset: PageMetrics.rowInset + 32 + Look.Space.medium) { task in CleanerRow(title: task.title, subtitle: task.detail, titleFont: .body.weight(.medium), subtitleLines: 2) { RowIcon(.symbol(task.symbol, .orange), size: 32) } trailing: { if let actionTitle = task.actionTitle { Button(actionTitle) { perform(task.action, proxy: proxy) }.buttonStyle(.bordered) } } } }`.
2. **Memory** — `CleanerSection(title: "Memory", systemImage: "memorychip", tint: .orange, footer: "macOS manages memory itself. Quitting apps you are not using is the only reliable way to give memory back.") { … }` card content:
   ```
   HStack(alignment: .center, spacing: 32) {
       donut (same ZStack/Chart/center text/accessibility; .frame(width: 168, height: 168);
              center "of … used" text .caption → .subheadline)
       legend(parts)
       Spacer(minLength: 0)
   }
   .padding(20)
   Divider()
   HStack(spacing: 0) {
       metric(label: "Memory Pressure", value: Self.pressureWord(memory.pressure).capitalized,
              color: Self.pressureColor(memory.pressure))
       Divider().frame(height: 36)
       metric(label: "Swap Used", value: Self.bytes(memory.swapUsed), color: .secondary)
   }
   .padding(.vertical, Look.Space.medium)
   ```
   `legend`: font `.callout` → `.body`; `verticalSpacing: Look.Space.medium`;
   value column `.gridColumnAlignment(.trailing)`.
   Replace `tile(color:text:)` with
   `metric(label:value:color:)`: `VStack(alignment: .leading, spacing: 2) { Text(label).font(.subheadline).foregroundStyle(.secondary); HStack(spacing: Look.Space.small) { Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true); Text(value).font(.title3.weight(.semibold)).monospacedDigit() } }.padding(.horizontal, PageMetrics.rowInset).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)`.
3. **Heavy Processes** — replace `GroupBox` + `Table` with
   `CleanerSection(title: "Heavy Processes", subtitle: "Updated every 3 seconds", systemImage: "cpu", tint: .orange) { header row; CardRows(store.processes, dividerInset: PageMetrics.rowInset + 20 + Look.Space.medium) { processRow($0) } }`.
   - Column widths: CPU 64, Memory 96, action 72; all trailing-aligned.
   - Header row: `HStack(spacing: Look.Space.medium) { Text("Process").frame(maxWidth: .infinity, alignment: .leading); Text("CPU").frame(width: 64, alignment: .trailing); Text("Memory").frame(width: 96, alignment: .trailing); Color.clear.frame(width: 72, height: 1) }.font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, PageMetrics.rowInset).padding(.vertical, Look.Space.small)` then `Divider()`.
   - `processRow`: same HStack layout; name cell `HStack(spacing: Look.Space.medium) { processIcon(process) (size 16 → 20); Text(process.name).lineLimit(1) }`; CPU `Text(String(format: "%.0f %%", process.cpuPercent)).monospacedDigit()`; Memory `Text(Self.bytes(process.memory)).monospacedDigit().foregroundStyle(.secondary)`; action cell: the existing `if process.isRegularApp, …` condition → `Button("Quit…") { quit(process) }.buttonStyle(.bordered).controlSize(.small)`; padding h `rowInset`, v `Look.Space.small`; `.frame(minHeight: 40)`.
4. **Startup Items** — `CleanerSection(title: "Startup Items", systemImage: "power", tint: .orange) { Button("Open Login Items Settings") { CleanerLinks.open(SettingsLinks.loginItems) }.buttonStyle(.bordered).controlSize(.small) } content: { … }`:
   - Empty: `Text("No startup items found.").foregroundStyle(.secondary).padding(PageMetrics.rowInset)`.
   - Per scope with items: a group label `Text(scope.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, PageMetrics.rowInset).padding(.top, Look.Space.medium).padding(.bottom, Look.Space.tight)`, then `CardRows(items) { item in CleanerRow(title: item.label, subtitle: item.program ?? item.url.lastPathComponent) { RowIcon(.symbol("gearshape", .secondary)) } trailing: { HStack(spacing: Look.Space.tight) { if item.isDisabled { StatusChip("Disabled") }; if item.runsAtLoad { StatusChip("Opens at Login") }; if item.keepsAlive { StatusChip("Keeps Running") } } } }`. Put a `Divider()` between scope groups.
   - Delete `startupRow`, `tag`, `tile`.

**Acceptance (Performance screenshot):** no gray box inside a gray box; the
two memory metrics sit in one card below a divider, values ≥ 15 pt semibold;
section titles "Tasks", "Memory", "Heavy Processes", "Startup Items" are
≥ 15 pt semibold with orange symbols; the process list has no empty column,
CPU/Memory right-aligned under their headers, every process row ≥ 40 pt and
Quit… is a visible bordered button; task rows ≥ 52 pt with 32 pt orange tiles;
"Show Processes" still scrolls to the processes section.

---

### WP-F: Applications (`Pages/ApplicationsView.swift`, `Pages/UninstallSheet.swift`)

ApplicationsView. Add `@FocusState private var listFocused: Bool` and
`@Environment(\.accessibilityReduceMotion) private var reduceMotion`.

```
body:
  page.safeAreaInset(edge: .bottom, spacing: 0) { selectionBar }
      …existing modifiers unchanged…

page:
  if service.apps.isEmpty && isScanning: ScanningState(kind: .applications, …same…)
  else if service.apps.isEmpty:
      EmptyState(title: "No Apps Found", message: "Ultra Mac looks in /Applications and your Applications folder.",
                 kind: .applications).frame(maxWidth: .infinity, maxHeight: .infinity)
  else AreaPage(kind: .applications) {
      AreaHeader(…unchanged incl. trailing ScanRing…).pageEntrance(0)
      if !offers.isEmpty { updatesSection.pageEntrance(1) }
      if !service.orphans.isEmpty { leftoversSection.pageEntrance(2) }
      appsSection
  }
```

1. **updatesSection** → `CleanerSection(title: "Updates Available", subtitle: CleanerFormat.count(offers.count, "update"), systemImage: "arrow.down.circle", tint: CleanerHeroKind.applications.tint, footer: "Apps update themselves. Ultra Mac only tells you which have a newer version.") { CardRows(offers, dividerInset: PageMetrics.rowInset + 40 + Look.Space.medium) { updateRow($0) } }`.
   `updateRow`: `CleanerRow(title: app.name, subtitle: <same version string>, titleFont: .body.weight(.medium)) { RowIcon(.file(app.url), size: 40) } trailing: { HStack(spacing: Look.Space.medium) { StatusChip(offer.source.isAppStore ? "App Store" : "From the Developer"); Button(button) { open(offer) }.buttonStyle(.bordered).accessibilityLabel("\(button) \(app.name)") } }`.
   Delete the old `tag(_:)` helper and `contrast` env (StatusChip handles Increase Contrast).
2. **leftoversSection** → `VStack(alignment: .leading, spacing: PageMetrics.headerGap) { SectionHeader(title: "Leftovers of Removed Apps", subtitle: "\(CleanerFormat.count(service.orphans.count, "item")) · \(CleanerFormat.bytes(service.orphans.reduce(0) { $0 + $1.allocatedBytes }))", systemImage: "shippingbox", tint: CleanerHeroKind.applications.tint, isExpanded: $leftoversExpanded) { Button("Review Leftovers…", action: reviewLeftovers).buttonStyle(.bordered).controlSize(.small).disabled(pickedOrphans.isEmpty) }; if leftoversExpanded { SectionCard(lazy: true) { CardRows(service.orphans, dividerInset: PageMetrics.dividerInset + 28) { CleanerItemRow(…unchanged args…) } } } }`.
3. **appsSection** →
   ```
   VStack(alignment: .leading, spacing: PageMetrics.headerGap) {
       SectionHeader(title: "All Applications", subtitle: CleanerFormat.count(visibleApps.count, "app"),
                     systemImage: "square.grid.2x2", tint: CleanerHeroKind.applications.tint)
       SectionCard(lazy: true) {
           CardRows(visibleApps, dividerInset: PageMetrics.rowInset + 32 + Look.Space.medium) { app in
               appRow(app)
                   .onTapGesture { selectedAppID = app.id; listFocused = true }
                   .contextMenu { …unchanged three buttons… }
           }
       }
       .focusable()
       .focused($listFocused)
       .focusEffectDisabled()
       .onMoveCommand { direction in
           switch direction {
           case .up: moveSelection(-1)
           case .down: moveSelection(1)
           default: break
           }
       }
   }
   ```
   Add `private func moveSelection(_ step: Int)`: over `visibleApps`, select
   the first app when nothing is selected, else clamp `index + step`.
   `appRow(app)`: `CleanerRow(title: app.name, subtitle: subtitle(for: app), isSelected: selectedAppID == app.id, isDimmed: app.isAppleApp) { RowIcon(.file(app.url), size: 32) } trailing: { HStack(spacing: Look.Space.large) { updateState(for: app); Text(CleanerFormat.bytes(app.bytes)).font(.body).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 80, alignment: .trailing) } }` then `.accessibilityElement(children: .combine)` and `.accessibilityAddTraits(selectedAppID == app.id ? [.isButton, .isSelected] : .isButton)`.
   `updateState`: `.available` → `StatusChip("Update \(version)", tint: .accentColor)`; other cases keep text but `.callout` → `.subheadline` (keep `.help(reason)` on Unknown).
4. Delete: `List(selection:)`, `Section`s, `.listStyle`, outer `VStack(spacing: 0)`.

UninstallSheet (body only; logic untouched):
```
VStack(spacing: 0) {
    header                                   // padding: .horizontal 24, .top 24, .bottom 16
    if let report { CleanerReportBanner(…).padding(.horizontal, 24).padding(.bottom, 12) }
    content                                  // fills
    Divider()
    footer                                   // padding: .horizontal 24, .vertical 16
}
.frame(width: 680, height: 560)
.task(id: app.id) { await loadPlan() }     // unchanged
```
- header: app icon 48 → 56; name `.title2.weight(.bold)`; bundle id `.caption` → `.subheadline` secondary, keep `.textSelection(.enabled)`.
- content: `blockedReason` → `InfoCallout(title: blocked, systemImage: "lock", tint: .secondary).padding(.horizontal, 24).padding(.bottom, 12)`; list → `ScrollView { SectionCard(lazy: true) { CardRows(plan.items, dividerInset: PageMetrics.dividerInset + 28) { CleanerItemRow(…unchanged…) } }.padding(.horizontal, 24).padding(.bottom, 16) }`; loading `ProgressView` unchanged.
- footer: `HStack(alignment: .center) { VStack(alignment: .leading, spacing: 2) { <selected text> .font(.body).foregroundStyle(.secondary).monospacedDigit(); Text("Items of an app that is open are skipped until it quits.").font(.callout).foregroundStyle(.secondary) }; Spacer(); …same buttons, same shortcuts, same disabled logic… }.controlSize(.large)`.

**Acceptance (Applications screenshot):** "Updates Available" card shows Rex
once with a 40 pt icon, version line, chip and bordered "Open App"; Rex in
"All Applications" is a normal app row (no tag, no button); each app row
≥ 52 pt with 32 pt icon; size column right-aligned at the card's trailing
padding; clicking a row tints it accent and shows the SelectionBar;
↑/↓ move the selection after a click; "Leftovers of Removed Apps" header has
a chevron and its "Review Leftovers…" button sits at the header's trailing
edge. Uninstall sheet: 680 × 560, rows in a rounded card, buttons large.

---

### WP-G: Disk Analyzer (`Pages/DiskAnalyzerView.swift`, `Pages/DiskCapacityBar.swift`)

The map needs the full width, so this page does **not** use `AreaPage`, but
uses the same margins, cards and wash.

1. **`intro`** → `EmptyState(title: "See What Fills Your Disk", message: "Scan your home folder or the whole disk. Large folders appear as bigger slices.", kind: .disk) { Button("Scan Home Folder") {…}.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction); Button("Scan \(…)") {…}.buttonStyle(.bordered) }.frame(maxWidth: .infinity, maxHeight: .infinity).background { AreaPageBackground(tint: CleanerHeroKind.disk.tint) }`.
2. **`page(root)`** (keep every `.onKeyPress` exactly as is on the outer view):
   ```
   VStack(spacing: 0) {
       HStack(spacing: Look.Space.medium) {
           breadcrumb(crumbs)
           Spacer(minLength: Look.Space.medium)
           if service.spacePhase.isRunning {
               CleanerPhaseView(phase: service.spacePhase, onCancel: { service.cancel() }).frame(maxWidth: 360)
           }
       }
       .padding(.horizontal, PageMetrics.margin)
       .padding(.top, Look.Space.large)
       .padding(.bottom, Look.Space.medium)
       if let error = service.lastError {
           Text(error).font(.callout).foregroundStyle(Look.Status.error)
               .frame(maxWidth: .infinity, alignment: .leading)
               .padding(.horizontal, PageMetrics.margin).padding(.bottom, Look.Space.small)
       }
       HStack(alignment: .top, spacing: 20) {
           SectionCard { folderList(current) }.frame(width: 340)
           SectionCard { map(current).padding(Look.Space.large) }
       }
       .frame(maxHeight: .infinity)
       .padding(.horizontal, PageMetrics.margin)
       if let volume = service.volume, let scanned = service.space?.allocated {
           SectionCard {
               DiskCapacityBar(breakdown: DiskBreakdown.make(volume: volume, scannedBytes: scanned))
                   .padding(PageMetrics.rowInset)
           }
           .padding(.horizontal, PageMetrics.margin)
           .padding(.top, Look.Space.large)
       }
       Spacer().frame(height: Look.Space.large)
       selectionBar   // the SelectionBar part of the old `footer`, unchanged
   }
   .background { AreaPageBackground(tint: CleanerHeroKind.disk.tint) }
   ```
   Split the old `footer` into `selectionBar` (same summary, same buttons and
   shortcuts) and move the capacity bar as above.
   Both cards must fill the available height: give `SectionCard`s
   `.frame(maxHeight: .infinity)` (on the card, after its init).
3. **`breadcrumb`**: wrap the existing `ScrollView(.horizontal)` content in
   `.padding(.horizontal, Look.Space.medium).padding(.vertical, 6).background(.quinary, in: Capsule())`.
   Crumb buttons: ancestors `Label(name, systemImage: index == 0 ? "internaldrive" : "folder")`
   `.font(.callout).foregroundStyle(.secondary)`, `.buttonStyle(.plain)`; the
   last crumb is rendered as `Label(name, systemImage: "folder.fill").font(.callout.weight(.semibold)).foregroundStyle(.primary)`
   (it was a disabled button; same effect). Chevron `.caption2` → `.caption`.
4. **`folderList`**: keep `List(selection: $focusID)` and everything inside,
   but: add `.scrollContentBackground(.hidden)`; icon 16 → 20; name `.body`;
   size `.subheadline` monospaced secondary; size bar height 4 → 5;
   restricted label `.caption` → `.subheadline`; add `.padding(.vertical, 4)`
   to the row HStack. Add a header above the list inside the card:
   `HStack { Text(current.name).font(.headline).lineLimit(1).truncationMode(.middle); Spacer(); Text(CleanerFormat.bytes(current.allocated)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary) }.padding(.horizontal, PageMetrics.rowInset).padding(.vertical, Look.Space.medium)` then `Divider()`.
5. **`DiskCapacityBar`**: header row `HStack { Text("Disk Capacity").font(.headline); Spacer(); Text("\(CleanerFormat.bytes(breakdown.total)) total").font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }`; bar height 14 → 12; legend: for each segment `HStack(spacing: 6) { segmentView(kind).frame(width: 10, height: 10).clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous)); Text(title).foregroundStyle(.primary); Text(bytes).foregroundStyle(.secondary) }.help(…)` with `HStack(spacing: 20)`, font `.subheadline`, `.monospacedDigit()`; drop the trailing "of …" text (now in the header). VStack spacing `Look.Space.small`. Accessibility modifiers unchanged.

**Acceptance (Disk screenshots):** intro title is bold primary ≥ 20 pt with the
purple orb and two large buttons; after a scan the folder list and the map
are two rounded cards with a 20 pt gap and 24 pt side margins, the
breadcrumb is a capsule path, the capacity bar is a card with "Disk
Capacity" title and a dotted legend, and the SelectionBar is at the bottom.
⌘↑, ⌘[, ⇧⌘R, arrows, Return, Space and Delete still work on the map.

---

### WP-H: Settings (`CleanerSettingsSections.swift`)

Stays inside `ModuleDetailView`'s grouped `Form`, so only row composition
changes. Fewer, richer rows:

1. **Full Disk Access**: replace the two rows with one:
   `LabeledContent { HStack(spacing: Look.Space.medium) { Label(service.hasFullDiskAccess ? "Granted" : "Not Granted", systemImage: service.hasFullDiskAccess ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(service.hasFullDiskAccess ? Color.green : Color.orange); Button("Open System Settings…") { …same action… } } } label: { Text("Status") }`.
2. **Files**: steppers show their value beside the arrows:
   `LabeledContent("Large files from") { HStack(spacing: Look.Space.small) { Text("\(service.settings.largeFileMinMB) MB").monospacedDigit(); Stepper("Large files from", value: setting(\.largeFileMinMB), in: 50...5000, step: 50).labelsHidden() } }`;
   same for "Old after" / days. Picker gets `.pickerStyle(.menu)`.
3. **Duplicate folders**: when the list is empty, one row
   `LabeledContent("Duplicate folders") { HStack { Text("Downloads, Documents and Desktop").foregroundStyle(.secondary); Button("Add Folder…", action: addDuplicateFolder) } }`.
   When not empty: header row `LabeledContent("Duplicate folders") { Button("Add Folder…", action: addDuplicateFolder) }`,
   then each folder row `HStack { Label(displayPath(path), systemImage: "folder").lineLimit(1).truncationMode(.middle); Spacer(); Button("Remove") {…same…}.buttonStyle(.borderless) }`.
4. **Ignored**: empty → one row `LabeledContent { Button("Add…", action: addIgnoredPath) } label: { Text("Nothing is ignored.").foregroundStyle(.secondary) }`;
   non-empty → path rows with `Label(…, systemImage: "eye.slash")` and the
   "Add…" button as the last row (unchanged).
5. **History**: empty → `LabeledContent { Button("Show Log in Finder") {…} } label: { Text("No removals yet.").foregroundStyle(.secondary) }`;
   non-empty → each report row gets a leading
   `Image(systemName: report.mode == .trash ? "trash" : "xmark.bin").foregroundStyle(.secondary)`,
   date `.caption` → `.subheadline`, Undo `.buttonStyle(.bordered).controlSize(.small)`;
   "Show Log in Finder" stays the last row.
6. Protection ignored-findings rows: unchanged except the title gets
   `Label(…, systemImage: "eye.slash")`.

**Acceptance (Settings screenshot):** Full Disk Access is one row with a
colored status and the button on the same line; "Large files from" shows
"100 MB" right next to its stepper at the trailing edge; empty Ignored and
History are one row each; total form height shrinks by ≥ 3 rows.

---

### WP-I: Review sheet (`CleanerReviewSheet.swift`)

Body only; bindings, `groups`, `sectionTitle`, `isTicked`, `runDryRun`,
`moveToTrash` unchanged.

```
VStack(spacing: 0) {
    header
        .padding(.horizontal, PageMetrics.margin).padding(.top, PageMetrics.margin).padding(.bottom, Look.Space.large)
    ScrollView {
        LazyVStack(alignment: .leading, spacing: 20) {
            ForEach(groups) { group in
                CleanerSection(title: group.title,
                               subtitle: "\(CleanerFormat.count(group.items.count, "item")) · \(CleanerFormat.bytes(group.items.reduce(0) { $0 + $1.allocatedBytes }))",
                               lazy: true) {
                    CardRows(group.items, dividerInset: PageMetrics.dividerInset + 28) { item in
                        CleanerItemRow(…unchanged args…)
                    }
                }
            }
        }
        .padding(.horizontal, PageMetrics.margin)
        .padding(.bottom, Look.Space.large)
    }
    if let dryRunReport {
        CleanerReportBanner(report: dryRunReport, onUndo: nil)
            .padding(.horizontal, PageMetrics.margin).padding(.bottom, Look.Space.medium)
    }
    Divider()
    footer
        .padding(.horizontal, PageMetrics.margin).padding(.vertical, Look.Space.large)
}
.frame(minWidth: 620, idealWidth: 680, minHeight: 520, idealHeight: 620)
```
- header: `HStack(spacing: 14)` → `RowIcon(.symbol("trash", .accentColor), size: 44)` +
  `VStack(alignment: .leading, spacing: 2) { Text(title).font(.title2.weight(.bold)); Text(<same summary>).font(.body).foregroundStyle(.secondary).monospacedDigit() }` + `Spacer()`.
- footer: same three buttons, same shortcuts and disabled logic, plus
  `.controlSize(.large)` on the HStack; "Move to Trash" gets
  `.buttonStyle(.borderedProminent)` (it is already the default action).

**Acceptance:** sheet header has a 44 pt icon tile and a bold title; each
group is a titled rounded card; footer buttons are large with Move to Trash
prominent; Esc cancels, Return moves to Trash (unchanged).

---

### WP-Z: Verification (after B–I)

1. `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build` and
   full `swift test`.
2. Run the dev app (`scripts/run-dev.sh`), window 1336 × 884, and capture
   every Cleaner page in Light, Dark, Reduce Transparency, Increase Contrast
   and Reduce Motion. Check against each WP's acceptance list plus:
   - no row in any area page is shorter than 44 pt (88 px);
   - no text in a row's second line smaller than 13 pt (`.subheadline`);
   - content column ≤ 920 pt and centered on Cleanup, Clutter, Protection,
     Performance, Applications;
   - every section title is the same size and weight across pages;
   - in Dark Mode cards are visible against the background and chips are
     readable; under Reduce Motion nothing slides (only fades).
3. Grep guard (must return nothing in `Cleaner/UI/Pages/` except
   DiskAnalyzerView's folder list):
   `rg -n "GroupBox|\.listStyle|buttonStyle\(\.link\)|font\(\.caption\)" Sources/UltraMacCore/Cleaner/UI/Pages`.
4. Update `docs/INTERFACE.md`'s Cleaner section with one paragraph naming
   `AreaPage`, `CleanerSection`, `CleanerRow`, `CardDisclosureStyle`,
   `EmptyState` and `InfoCallout` as the building blocks for area pages.

---

## 4. Out of scope (noted while reviewing)

- `CleanerReportBanner` showed "Moved 0 items (0 bytes)" in older screenshots;
  the current `recentReport` filters `removed.isEmpty`, so re-check after the
  build rather than changing logic here.
- Checkup page: not touched (except the shared banners restyled in WP-A).
