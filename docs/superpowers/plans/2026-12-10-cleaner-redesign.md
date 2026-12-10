# Cleaner redesign: build plan

Date: 2026-12-10. Status: ready to build. Replaces the Cleaner's UI layer and
adds three new areas (Protection, Performance, Applications updates) plus a
Disk Analyzer. The scanners, `DeletionEngine`, `CleanerPathPolicy` and the
tested `CleanerService` API stay; the service is only extended.

Read first: `docs/INTERFACE.md`, `Sources/UltraMacCore/UI/Look.swift`,
`docs/superpowers/plans/2026-12-10-optimiser-and-cleaner.md` §0 (worker
rules) and §4 (deletion invariants). Every rule there still applies, with the
changes in §0 below.

---

## 0. Rules for every worker (read first)

1. Touch **only** the files your package lists. A file listed as "edit" is
   changed in place; "new" files are created; nothing else is touched. If
   another file needs a change, stop and say so in your final report.
2. Swift 6 language mode, macOS 15 deployment target (SDK is 27.2, so
   macOS 26 APIs may be used behind `if #available(macOS 26, *)`). Every new
   public type is `Sendable` (value types, or `@MainActor` classes). No
   `try!`, no force unwraps of file system or network results, no `print`
   (use `NSLog` only for real failures).
3. No new package dependencies. `Package.swift` is not edited. Allowed
   frameworks (auto-linked by `import`): Foundation, Darwin, AppKit, SwiftUI,
   Charts, Security, SystemConfiguration, CoreGraphics, QuickLookUI,
   UniformTypeIdentifiers. **No `Process()`, no shell, no AppleScript, no
   `launchctl`, no `sudo`, no `kill()` / signals, no
   `forceTerminate()`.** The only way an app is ever quit is
   `NSRunningApplication.terminate()` (a polite Quit, the same as Quit in the
   Dock) for apps with `.regular` activation policy, after a confirm.
4. **Deletion invariants (old plan §4) are untouched.** `DeletionEngine.swift`,
   `CleanerPathPolicy.swift`, `Trashers.swift`, `OperationLog.swift` are not
   edited by any package. Every removal goes through
   `CleanerService.remove(_:mode:dryRun:)` after `CleanerReviewSheet` (or the
   uninstall sheet's confirm). Nothing is preselected unless it is a
   `CleanerRisk.safe` junk category.
5. Honest copy. Never write "virus", "malware removed", "infected",
   "threat", "speed up", "boost", "free RAM", "optimize memory". Protection
   results are "worth a look" or "likely adware". Unknown update status says
   "Unknown". Purgeable and hidden space are labelled as such.
6. Tests: swift-testing (`import Testing`, `@Test`, `#expect`, `#require`),
   `@testable import UltraMacCore`, `TempTree` for folders (`defer` cleanup),
   suite `UserDefaults(suiteName: "ultramac.test.\(UUID().uuidString)")`, fake
   transports for network, `FolderTrasher` for trashing. No test reads the
   real home, Trash, `/Applications`, `UserDefaults.standard` or the network.
7. UI rules: system `List`, `Form`, `Table`, `Toggle`, `Button`, `Menu`,
   `.searchable`, `ContentUnavailableView`; semantic colors (`.primary`,
   `.secondary`, `.tertiary`, `.quaternary`, `.quinary`, `Color.accentColor`,
   system colors such as `Color.green`); materials (`.bar`,
   `.regularMaterial`, `.thinMaterial`); text styles only (`.largeTitle`,
   `.title`, `.title2`, `.title3`, `.headline`, `.body`, `.callout`,
   `.subheadline`, `.footnote`, `.caption`), optionally with `.weight(...)`,
   `.fontDesign(.rounded)` and `.monospacedDigit()`. **The only fixed font
   size allowed is the symbol inside `HeroOrb`** (scaled from the orb size).
   Spacing from `Look.Space`, radii from `Look.Radius`. Title-style capitals
   for buttons and headings, sentence-style for setting names, an ellipsis on
   buttons that ask before acting.
8. Motion follows §1.6 exactly. Every animation checks
   `@Environment(\.accessibilityReduceMotion)`; every material or blur checks
   `@Environment(\.accessibilityReduceTransparency)`.
9. Line budget per package is a hard cap on new/changed Swift lines
   (tests excluded). Prefer small private helpers over generic code.
10. When done: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build`
    must succeed, then `swift test --filter <YourSuites>` (same env var), then
    the full `swift test` once. Report the result lines.

---

## 1. Design spec

### 1.1 Why the current UI fails (from the user's screenshot)

- Navigation is a segmented control in the toolbar (Overview / Files / Apps /
  Space / System / Settings). On macOS, top-level navigation belongs in the
  sidebar; a segmented control is for a view mode or a scope.
- Seventeen junk categories are shown as equal-weight tinted tiles, most of
  them "Nothing found", all with heavy accent fills and 2-pt outlines. Empty
  results should disappear; related categories should be one row.
- There is no overview of the whole Mac, no sense of progress, and no visual
  identity.

### 1.2 Information architecture

The main window keeps its `NavigationSplitView`. When Cleaner is installed,
its pages become rows of their own sidebar section (like Mail's mailboxes),
and the old "Cleaner" row in the Features section is not shown.

Sidebar (main window):

```
All Features
Features
  Dictation
  Optimiser
  …                        (every installed feature except Cleaner)
Cleaner                    (collapsible section, expanded by default)
  Checkup          ⌘1   stethoscope
  Cleanup          ⌘2   bubbles.and.sparkles            badge: "6.9 GB"
  Protection       ⌘3   checkmark.shield                badge: count
  Performance      ⌘4   gauge.with.dots.needle.67percent badge: count
  Applications     ⌘5   app.badge                       badge: count
  Clutter          ⌘6   doc.on.doc                      badge: none
  Disk Analyzer    ⌘7   chart.pie                       badge: none
  Settings         ⌘8   gearshape
```

Names are our own: "Checkup" (not "Smart Care"), "Clutter" (not "My
Clutter"), "Disk Analyzer" (not "Space Lens"). Badges appear only after a
scan found something (`.badge(Text(...))` on the `Label`).

`SidebarItem` gains `case cleaner(CleanerPage)`. Selecting
`.module("cleaner")` (All Features → Open, the menu bar, `showWindow`)
resolves to `.cleaner(.checkup)`.

Areas and their colors (system colors; they adapt to Dark Mode and Increase
Contrast automatically):

| Area / page | Tint | Hero symbol | Finds |
| --- | --- | --- | --- |
| Checkup | `Color.accentColor` | `stethoscope` | runs all five areas |
| Cleanup | `Color.green` | `bubbles.and.sparkles` | junk (existing `JunkScanner`) |
| Protection | `Color.blue` | `checkmark.shield` | login programs, browser extensions, app signatures, proxy |
| Performance | `Color.orange` | `gauge.with.dots.needle.67percent` | maintenance tasks, heavy processes, memory, startup items |
| Applications | `Color.indigo` | `app.badge` | updates, uninstaller, leftovers |
| Clutter | `Color.teal` | `doc.on.doc` | duplicates, similar images, large and old files |
| Disk Analyzer | `Color.purple` | `chart.pie` | whole-disk map |

### 1.3 Screens

All pages: `navigationTitle(page.title)`; `navigationSubtitle` shows the
scan state ("Updated 2 minutes ago", "Scanning…"). Toolbar items use
`ToolbarItem(placement: .primaryAction)`; buttons are SF Symbol + title
(`Label`) so they read in "Icon and Text" toolbar mode. The window toolbar no
longer has a principal segmented picker.

Shared building blocks (WP5): `AreaHeader`, `AreaCard`, `HeroOrb`,
`ScanRing`, `AreaBackdrop`, `SelectionBar`, `ScanningState`,
`TriStateCheckbox`, `CleanerLinks`.

**AreaHeader** (top of every area page, height ~120 pt, not scrolling):
`AreaBackdrop(tint)` behind; leading `HeroOrb(kind, size: 72)`; then a
`VStack(alignment: .leading, spacing: Look.Space.tight)`: the headline value
in `.largeTitle.weight(.bold)` + `.fontDesign(.rounded)` +
`.monospacedDigit()` + `.contentTransition(.numericText())` (e.g. "6.9 GB"),
the unit/caption in `.title3` `.secondary` ("of junk found · 6.1 GB safe to
remove"), and an optional `.callout` `.secondary` note. Trailing: the page's
`ScanRing` while scanning. Horizontal padding `Look.Space.large * 1.5`
(24 pt), vertical `Look.Space.large`. Bottom edge: `Divider()`.

**SelectionBar** (bottom of pages that remove things, via
`.safeAreaInset(edge: .bottom)`): `.background(.bar)`, a `Divider()` on top,
`HStack` padding `Look.Space.medium`/`Look.Space.large`: leading text
"45 items selected, 6.96 GB" (`.callout`, `.secondary`, monospaced digits);
trailing secondary buttons (`.bordered`) and one primary button
(`.borderedProminent`, `.keyboardShortcut(.defaultAction)`), e.g.
"Review…". Primary disabled when nothing is selected.

#### Checkup (`CheckupView`)

Three states, switched with `service.checkupPhase` and
`service.checkupSummary`.

1. **Never run** (`checkupPhase == .idle`): centered column, max width 560:
   `HeroOrb(.checkup, size: 168, isActive: false)` with `AreaBackdrop` full
   page behind (very low tint); title "Check Your Mac" `.largeTitle.bold`;
   body `.title3 .secondary` "One scan looks for junk, things worth a look,
   slowdowns, app updates and clutter. Nothing is removed until you review
   it."; button "Run Checkup" `.borderedProminent` `.controlSize(.extraLarge)`
   `.keyboardShortcut("r")`; below, an `HStack` of the five areas as small
   `Label`s (`.labelStyle(.titleAndIcon)`, `.callout`, `.secondary`, each
   symbol tinted with the area tint).
2. **Running** (`.working`): the same centered column; the orb is
   `isActive: true` inside a `ScanRing(progress: service.checkupProgress)`
   (ring diameter = orb + 28 pt); title "Checking Your Mac…"; the current
   message in `.callout .secondary`; a vertical list of the five areas, each
   row: area symbol tinted, area title, trailing status image that switches
   `ProgressView().controlSize(.small)` → `checkmark.circle.fill` (green)
   with `.contentTransition(.symbolEffect(.replace))`. Button "Stop"
   (`.keyboardShortcut(".", modifiers: .command)`).
3. **Finished**: `ScrollView` with padding 24:
   - Optional banners (existing views): `FullDiskAccessBanner` when
     `!service.hasFullDiskAccess`; `CleanerReportBanner` for
     `service.reports.first` when it is under 10 minutes old.
   - Header row: "Here’s What the Checkup Found" `.title.bold`; subtitle
     "Updated \(relative date)" `.secondary`; trailing "Run Again" `.bordered`
     (⌘R).
   - `LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 16)],
     spacing: 16)` of `AreaCard` for `summary.withFindings` only, in fixed
     area order. Card height 180.
   - When `summary.withFindings` is empty: `HeroOrb(.checkup, 120)` + "Your
     Mac Looks Tidy" `.title2.bold` + "Nothing needs your attention right
     now." instead of the grid.
   - One quiet line for the clean areas (only if any): `Label("Nothing to do
     in Protection and Performance.", systemImage: "checkmark.circle")`,
     `.callout`, `.secondary`. Names joined with ", " and " and ".
   - `SelectionBar` only when `service.junkReviewItems` is non-empty: text
     "\(CleanerFormat.bytes(safe)) of safe junk ready to review", primary
     "Review Safe Junk…" opens `CleanerReviewSheet(service:title: "Review
     Junk", items: service.junkReviewItems)`.
   - When the phase changes to finished, post
     `AccessibilityNotification.Announcement("Checkup finished. …")` listing
     each area headline.

**AreaCard**: a `Button` (whole card clickable) with a custom
`ButtonStyle`. Shape `RoundedRectangle(cornerRadius: Look.Radius.panel,
style: .continuous)`. Background: `AreaBackdrop(tint)`; on macOS 26
`.glassEffect(.regular.tint(tint.opacity(0.12)), in: shape)` over it, else
`.regularMaterial`; Reduce Transparency: solid
`Color(nsColor: .controlBackgroundColor)` plus a 1-pt `tint.opacity(0.5)`
border. Content (padding 16): top row `Label(area.title, systemImage:
area.symbol)` `.headline`, symbol tinted; `HeroOrb(area, size: 64)` in the
top-trailing corner, offset so it slightly overlaps the edge (x: +8, y: -8),
clipped by nothing. Bottom-leading: headline value `.title.weight(.bold)`
rounded + monospaced digits, then unit `.title3`, then detail `.callout
.secondary` (one line, truncating tail). Bottom-trailing: a capsule "Review"
label (`.bordered`-looking: `.callout.weight(.medium)`, padding 6/12,
`.background(.quaternary, in: Capsule())`). Hover: shadow from radius 4 /
opacity 0.08 to radius 12 / opacity 0.16 and orb tilts toward the pointer.
Pressed: scale 0.98. Focus ring: system (`.focusable()` default on Button).
Accessibility: `.accessibilityLabel("\(area.title), \(headline) \(unit),
\(detail)")`, `.accessibilityHint("Opens \(area.title)")`. Action:
`model.sidebarSelection = .cleaner(area.page)`.

#### Cleanup (`CleanupView`)

- `AreaHeader`: value = total junk bytes (all categories except Trash),
  caption "of junk found · \(safe) safe to remove". While scanning, value
  "Scanning…" and the `ScanRing` (indeterminate).
- Toolbar: "Scan Again" (`arrow.clockwise`, ⌘R); `.searchable(text:,
  placement: .toolbar, prompt: "Search Junk")` filters item rows by name or
  path.
- Body: one `List` (`.listStyle(.inset(alternatesRowBackgrounds: false))`):
  one row per **non-empty** `JunkGroup` as a `DisclosureGroup`:
  - group row: `TriStateCheckbox` (state from `service.groupSelection`,
    sets `service.setGroup`), group symbol tinted green, group title
    `.body.weight(.semibold)`, item count `.secondary`, trailing size
    monospaced. Risk tag ("Check First" / "Keep Unless Sure") when the
    group's highest risk is not safe.
  - expanded: one `DisclosureGroup` per **non-empty** category: checkbox
    (`service.isCategorySelected` / `setCategory`), category title, its
    `detail` sentence as `.caption .secondary` under the title, trailing size.
  - category expanded: `CleanerItemRow` for each item with a per-item
    checkbox bound to `!service.excludedItemIDs.contains(id)`.
  - Trash is its own group; its checkbox is hidden; its row has a trailing
    "Empty Trash Items…" button (existing permanent-delete confirm flow from
    `CleanerOverviewView`, moved here).
- Below the list, one caption line (only if any category was empty):
  "Also checked: npm, Yarn, CocoaPods, Gradle." (`.footnote`, `.tertiary`).
  Unreadable categories (`service.unreadableCategories`) get a line
  "Needs Full Disk Access: Mail Downloads." with a "Allow…" link button.
- `SelectionBar`: "\(count) items selected, \(bytes)"; primary "Review…"
  opens `CleanerReviewSheet(title: "Review Junk", items:
  service.junkReviewItems)`.
- Empty (scanned, nothing found): `ContentUnavailableView { HeroOrb(.cleanup,
  96) + "No Junk Found" } description: "Caches, logs and downloads are
  already tidy."`.

#### Protection (`ProtectionView`)

- `AreaHeader`: value "\(n)" + caption "items worth a look" (or value
  "All Clear" + caption "Nothing worth a look was found"). Note line (always):
  "Ultra Mac looks for signs of adware in login programs, browser extensions
  and apps. It is not an antivirus. Apple’s XProtect is \(status)." where
  status is "active, version 5310, updated 3 days ago" or "not found".
- Toolbar: "Scan Again" (⌘R).
- Body: `List` with one `Section` per `FindingKind` that has findings, in
  order Login Programs, Browser Extensions, Apps, Browser Policies, Network.
  Row: kind symbol (see §2.3) in a 28-pt rounded square tinted by level
  (`Color.orange` worth a look, `Color.red` likely adware); title
  `.body.weight(.medium)`; subtitle `.caption .secondary` (path or browser and
  profile, middle-truncated); each reason as a `Text("• " + reason)`
  `.caption`; trailing level tag capsule with text ("Worth a Look" / "Likely
  Adware") — color is never the only signal. Trailing buttons: "Reveal"
  (`.borderless`, `magnifyingglass`), and a `Menu` "More" with: "Move to
  Trash…" (only `removableURL != nil`; opens `CleanerReviewSheet` with one
  `.orphan` item, see §2.6), "Uninstall…" (only `appBundleID != nil`; opens
  `UninstallSheet`), "Open Login Items Settings", "Ignore" (adds to
  `ignoredFindingIDs`). Same commands in `.contextMenu`.
- Section footers explain the remedy: Login Programs "Removing a login
  program takes effect after you log out."; Browser Extensions "Remove
  extensions from the browser’s Extensions page."; Apps "Apps from the App
  Store and Apple are not checked."; Network "Change this in Network
  settings." with a link button.
- Empty: `ContentUnavailableView` with `HeroOrb(.protection, 96)`, "Nothing
  Worth a Look", the same not-an-antivirus note.

#### Performance (`PerformanceView`)

- `AreaHeader`: value "\(n) Tasks" or "Running Well"; caption "Memory
  pressure is normal · up 3 days".
- `ScrollView` → `VStack(spacing: 20)` of grouped sections drawn as
  `GroupBox`es (native):
  1. **Tasks** (only if any): one row per `MaintenanceTask`: symbol (orange),
     title, detail `.callout .secondary`, trailing action button
     ("Open Settings", "Review…", "Show Processes", or nothing for info).
  2. **Memory**: `HStack`: a donut drawn with Swift Charts `SectorMark`
     (`innerRadius: .ratio(0.62)`, `angularInset: 1`) of App Memory
     (`.blue`), Wired (`.orange`), Compressed (`.purple`), Cached Files
     (`.gray`), Free (`.quaternary`); center text total used / total
     (`.title2.bold` rounded). Beside it a `Grid` with legend rows (color dot,
     name, value). Below, two small tiles (`.lookTile(selected: false)`):
     "Pressure: Normal" (green/orange/red dot + text) and "Swap Used: 512
     MB". Caption: "macOS manages memory itself. Quitting apps you are not
     using is the only reliable way to give memory back."
  3. **Heavy Processes**: native `Table` (height 260) columns: Name (app icon
     16 pt when it is an app, else `gearshape` symbol), CPU (`"%.0f %%"`),
     Memory (bytes), and an actions column with "Quit…" only for regular
     apps. Sorted by CPU, then memory. Refreshes every 3 s while visible
     (`.task` loop with `Task.sleep(for: .seconds(3))`; stops on disappear).
     Quit asks `Confirm.destructive("Quit \(name)?", "The app can ask to
     save changes first.", action: "Quit")` then
     `service.performance.quit(pid:)`.
  4. **Startup Items**: `List`-like `VStack` of `StartupItem` rows grouped by
     scope (existing data), with tags "Opens at Login", "Keeps Running",
     "Disabled"; footer button "Open Login Items Settings".

#### Applications (`ApplicationsView`)

- `AreaHeader`: value "\(n) Updates" or "Up to Date"; caption "\(apps.count)
  apps · \(bytes) in total". Note when online checks are off: "Online update
  checks are off in Settings."
- Toolbar: "Check Again" (⌘R); `.searchable` "Search Apps"; `Menu` "Sort
  By" (Name, Size, Last Opened) with checkmarks.
- Body: one `List(selection: $selectedAppID)`:
  - `Section("Updates Available")` (only if any): row = app icon 32, name,
    "1.2 → 1.4" (`.callout .secondary`), source tag ("From the Developer" or
    "App Store"); trailing button "Update" — App Store: opens
    `macappstore://apps.apple.com/app/id\(trackID)`; developer feed: "Open
    App" launches the app (`NSWorkspace.shared.openApplication`), because
    the app updates itself. Copy under the section: "Apps update themselves;
    Ultra Mac only tells you which have a newer version."
  - `Section("Leftovers of Removed Apps")` (only if any; collapsible,
    collapsed by default): `CleanerItemRow`s with checkboxes; section footer
    button "Review Leftovers…".
  - `Section("All Applications")`: rows = icon 28, name, version and "Last
    opened …", trailing update state text ("Update 1.4" in accent, "Up to
    Date", "Unknown" in `.tertiary` with `.help(reason)`), size. Apple apps
    dimmed with "Part of macOS". Context menu: "Uninstall…", "Reveal in
    Finder", "Open".
- `SelectionBar` when an app is selected: "\(name), \(size)"; primary
  "Uninstall…" (disabled for Apple apps / not removable) opens
  `UninstallSheet(service:, app:)` (the existing plan + confirm flow from
  `CleanerAppsView`, moved into a sheet, 640×520).

#### Clutter (`ClutterView`)

- `AreaHeader`: value bytes (duplicate reclaimable + large/old), caption
  "\(d) sets of duplicates · \(l) large or old files".
- Toolbar: "Scan Again" (⌘R), `.searchable`, `Menu` "Sort By" (Size, Name,
  Date) for the large/old section.
- Body `List` with three collapsible `Section(isExpanded:)`s, each shown only
  when non-empty: "Duplicates" (`DisclosureGroup` per group: icon, first
  name, "3 copies · 1.2 GB can be freed", clone note when cloned; trailing
  "Select All but Newest"; children = `CleanerItemRow` with checkbox),
  "Similar Images" (same), "Large and Old Files" (`CleanerItemRow` with
  checkbox, detail "Last opened …").
- `SelectionBar`: count/bytes, primary "Review…" (⌘⌫ also triggers it)
  opens `CleanerReviewSheet(title: "Review Files", items:
  service.selectedFileItems)`.
- Space bar on a focused row: Quick Look (`CleanerQuickLook.shared.show`).

#### Disk Analyzer (`DiskAnalyzerView`)

- Toolbar: `Menu` target picker ("Home Folder", "\(volume name)" e.g.
  "Macintosh HD", "Choose Folder…") with the current target as its label;
  `Picker` view mode with `.pickerStyle(.segmented)`: "Sunburst"
  (`circle.circle`) / "Treemap" (`square.grid.2x2`) — a view-mode switch,
  which is what segmented controls are for; "Scan" / "Scan Again" (⌘R);
  back (`chevron.left`, ⌘[) and enclosing folder (`arrow.up`, ⌘↑).
- Before the first scan: `ContentUnavailableView` with `HeroOrb(.disk, 120)`,
  "See What Fills Your Disk", "Scan your home folder or the whole disk. Large
  folders appear as bigger slices.", "Scan Home Folder" primary and "Scan
  Macintosh HD" secondary buttons.
- While scanning: `ScanningState(kind: .disk, message: "Counted 48.2 GB…")`
  with a Stop button.
- After the scan: `HStack(spacing: 0)`:
  - **Left list** (width 300, `List(selection:)`): the current folder's
    children, largest first: checkbox (adds to the removal basket; hidden
    and replaced by `lock.fill` when protected or not removable), icon, name,
    size, and a thin size bar (`Capsule` filled with the item's map color,
    width proportional to the largest sibling). Aggregate rows ("40 smaller
    items") dimmed, no checkbox. Restricted folders show `lock.fill` +
    "Needs Full Disk Access".
  - `Divider()`.
  - **Map** (fills): a breadcrumb `HStack` of `Button`s with chevrons above
    the map; then `DiskMapCanvas` in Sunburst or Treemap mode. Sunburst: hole
    radius 22% of the smaller side, three rings, each ring 26% of the
    remaining radius; center shows current folder name (`.headline`) and size
    (`.title2.bold` rounded) as SwiftUI `Text` over the canvas. Hover a
    segment: segment brightens (+0.15 white mix), `.help` tooltip-like
    floating label with name and size near the pointer. Click a folder
    segment: drill in. Click a file: toggles selection (outlined with a 2-pt
    `Color.primary` stroke). Selected items in the basket are marked in both
    list and map.
  - Bottom: `DiskCapacityBar` (full width, height 14, `Capsule` clipped)
    segmented as Scanned (accent), Hidden (striped `.secondary`), Purgeable
    (`.tertiary`), Free (`.quinary`), with a legend row below: "Scanned 182
    GB · Hidden 41 GB · Purgeable 12 GB · Free 260 GB of 494 GB". Hidden is
    explained by `.help`: "Used space the scan could not see: macOS itself,
    local snapshots, other users and folders that need Full Disk Access."
  - `SelectionBar`: "\(n) items selected, \(bytes)"; secondary "Clear";
    primary "Review and Remove…" (⌘⌫).
- Colors: each top-level child of the current folder takes the next color of
  `DiskPalette` = [.blue, .purple, .pink, .orange, .yellow, .green, .teal,
  .indigo, .cyan, .mint, .red, .brown] (cycling); deeper rings use the same
  hue mixed toward `.white` (light) / `.black` (dark) by 0.18 per depth;
  files get the hue at 0.6 opacity; aggregates `.gray.opacity(0.35)`;
  protected items get a diagonal stripe overlay.
- Keyboard: arrows move the selection in the left list (native List), Return
  or → opens a folder, ⌘[ / ⌫ go up, Space Quick Look, ⇧⌘R Reveal in Finder,
  ⌘⌫ Review and Remove.

#### Settings (`.cleaner(.settings)`)

`ModuleDetailView(model:moduleID: "cleaner")` as today (feature switch,
`CleanerSettingsSections`, shortcuts, remove), plus new rows in
`CleanerSettingsSections`: section "Applications" with toggle "Check for app
updates online" and footer "Asks each app’s own update feed or the App Store,
the same places the apps ask."; section "Protection" with "Ignored findings"
list (each with "Restore") when non-empty.

### 1.4 Typography and layout tokens

- Existing tokens only: `Look.Space.tight/small/medium/large` (4/8/12/16),
  24 = `Look.Space.large * 1.5`, 32 = `Look.Space.large * 2`.
  `Look.Radius.row` (6) for chips and tags, `Look.Radius.tile` (10) for
  tiles and icon squares, `Look.Radius.panel` (20) for `AreaCard`s, `Capsule`
  for tags and buttons-as-labels. Look.swift is **not** edited.
- New Cleaner-only tokens live in `CleanerStyle` (WP5), all derived from
  system colors: `CleanerHeroKind.tint`, `CleanerStyle.cardHeight = 180`,
  `CleanerStyle.headerOrb = 72`, `CleanerStyle.cardOrb = 64`,
  `CleanerStyle.heroOrb = 168`, `DiskPalette.colors`.
- Text hierarchy: page hero values `.largeTitle.bold` rounded; card values
  `.title.bold` rounded; section titles `.headline`; rows `.body`; secondary
  lines `.callout`/`.caption` with `.secondary`; footnotes `.footnote
  .tertiary`. Numbers always `.monospacedDigit()`.

### 1.5 Hero artwork: decision — Option A (procedural SwiftUI), no Blender

Checked on this Mac: `which blender` → not found, nothing in
`/Applications`, no ffmpeg; Homebrew 7.0.20 is present.

Decision: **Option A**. The hero art is drawn procedurally in SwiftUI
(`MeshGradient` — macOS 15, `Canvas`, `TimelineView`, `rotation3DEffect`,
SF Symbol effects). Blender is **not** used. Reasons:

1. Quality where it matters: vector art stays sharp at every size and
   backing scale, follows the area tint, Light/Dark Mode, accent color and
   Increase Contrast at runtime; baked renders cannot.
2. Accessibility for free: Reduce Motion pauses the `TimelineView`; Reduce
   Transparency drops the glow blur. Baked sequences need separate still
   frames per state.
3. Zero asset bytes (size budget: **0 KB** of new resources; code ≤ 400
   lines). A Blender PNG sequence (5 areas × 60 frames × ~80 KB) would add
   ~25 MB and require adding `resources:` to `Package.swift`, `Bundle.module`
   loading and changes to `scripts/build.sh`.
4. Risk: Blender is a ~1 GB cask, its headless output varies across
   versions, and Haiku workers cannot look at renders to judge them. The
   procedural orb can be tuned by number in one file.
5. CPU: the orb animates only while a scan runs or on hover; idle it is a
   static drawing (anti-goal: no idle CPU).

No fallback path is needed because nothing is loaded from disk. If 3D
renders are wanted later, they can be added behind the same `HeroOrb` API.

**HeroOrb spec** (`HeroOrb(kind: CleanerHeroKind, size: CGFloat, isActive:
Bool = false)`): a glossy sphere-like badge, drawn as a `ZStack`, all sizes
relative to `size`:

1. Glow: `Circle().fill(tint.opacity(0.45))`, frame `size * 1.1`,
   `.blur(radius: size * 0.14)`, offset y `size * 0.06`. Omitted when Reduce
   Transparency.
2. Body: `MeshGradient(width: 3, height: 3, points:, colors:)` clipped to a
   `Circle`. Colors row-major: top row `tint.mix(with: .white, by: 0.55)`,
   `tint.mix(with: .white, by: 0.35)`, `tint`; middle `tint.mix(with:
   .white, by: 0.25)`, `tint`, `tint.mix(with: .black, by: 0.2)`; bottom
   `tint`, `tint.mix(with: .black, by: 0.25)`, `tint.mix(with: .black, by:
   0.45)`. Corner and edge points fixed at 0/0.5/1; the center point is
   `(0.5 + 0.08 * sin(t * 2π / 8), 0.5 + 0.08 * cos(t * 2π / 11))` where `t`
   is `timeline.date.timeIntervalSinceReferenceDate`. `Color.mix(with:by:)`
   is macOS 15.
3. Inner shade: `Circle().fill(RadialGradient(colors: [.clear,
   .black.opacity(0.25)], center: .center, startRadius: size * 0.3,
   endRadius: size * 0.52))`.
4. Rim: `Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.8),
   .white.opacity(0.05), .white.opacity(0.3)], startPoint: .topLeading,
   endPoint: .bottomTrailing), lineWidth: max(1, size * 0.02))`; with
   Increase Contrast (`@Environment(\.colorSchemeContrast) == .increased`)
   use `Color.primary.opacity(0.6)`.
5. Specular: `Ellipse().fill(LinearGradient(colors: [.white.opacity(0.7),
   .white.opacity(0)], startPoint: .top, endPoint: .bottom))`, frame
   `size * 0.56 × size * 0.3`, offset `(-size * 0.1, -size * 0.25)`,
   `.blur(radius: size * 0.02)`.
6. Symbol: `Image(systemName: kind.symbol).font(.system(size: size * 0.4,
   weight: .semibold)).symbolRenderingMode(.hierarchical)
   .foregroundStyle(.white).shadow(color: .black.opacity(0.25), radius: size
   * 0.03, y: size * 0.02)`, `.symbolEffect(.breathe, isActive: isActive &&
   !reduceMotion)`.
7. Tilt: whole stack `.rotation3DEffect(.degrees(tiltX), axis: (1, 0, 0),
   perspective: 0.5)` and `.rotation3DEffect(.degrees(tiltY), axis: (0, 1,
   0), perspective: 0.5)`; while `isActive`: `tiltY = 8 * sin(t * 2π / 6)`,
   `tiltX = 4 * cos(t * 2π / 9)`; on hover (`.onContinuousHover`): tilt
   toward the pointer, max 10°, animated `.smooth(duration: 0.25)`; both
   zero with Reduce Motion.
8. The `TimelineView(.animation(minimumInterval: 1 / 30, paused: !isActive
   || reduceMotion))` wraps only layers 2, 6 and 7.
9. `.accessibilityHidden(true)`; `.drawingGroup()` is **not** used
   (it breaks the glass/material layers on macOS 26).

**ScanRing** (`ScanRing(progress: Double?, tint: Color, lineWidth: CGFloat =
6)`): a background `Circle().stroke(tint.opacity(0.15), lineWidth:)`;
determinate: `Circle().trim(from: 0, to: progress).stroke(AngularGradient(colors:
[tint.opacity(0.4), tint], center: .center), style: StrokeStyle(lineWidth:,
lineCap: .round)).rotationEffect(.degrees(-90))` with
`.animation(.smooth(duration: 0.4), value: progress)`; indeterminate
(`nil`): a 0.28-long trim rotating once per 1.2 s via `TimelineView`. Reduce
Motion: indeterminate shows the static background ring plus a
`ProgressView().controlSize(.small)` in the middle; determinate jumps
without animation. Accessibility: one element, label "Scanning", value
"\(Int(progress * 100)) percent" or "In progress".

**AreaBackdrop** (`AreaBackdrop(tint: Color, isAnimated: Bool = false)`): a
3×3 `MeshGradient` of `tint` at opacities [0.28, 0.16, 0.06 / 0.18, 0.10,
0.04 / 0.08, 0.04, 0.0] (row-major) over `Color(nsColor:
.windowBackgroundColor)`. Animated (Checkup hero only, while running): the
center point drifts like the orb with periods 20 s/27 s. Reduce Motion: not
animated. Reduce Transparency: same (it is opaque already). Dark Mode works
because the base is the window color and the tint is a system color.

### 1.6 Motion spec

| What | Animation | Reduce Motion |
| --- | --- | --- |
| Page switch | none (native split view) | none |
| Area cards appearing after a checkup | each card `.opacity` 0→1 and offset y 12→0, `.spring(duration: 0.45, bounce: 0.2)`, delay `0.06 * index` | opacity only, `.easeOut(duration: 0.2)`, no delay |
| Headline numbers | `.contentTransition(.numericText())` + `.animation(.smooth(duration: 0.3), value:)` | no animation |
| Checkup area status | `.contentTransition(.symbolEffect(.replace))` | plain swap |
| Orb drift / tilt | §1.5, only while `isActive` or hovered | static |
| Card hover / press | shadow and scale `.smooth(duration: 0.2)` | no scale; shadow only, no animation |
| Disclosure, selection | `.smooth(duration: 0.2)` | none |
| Disk map drill-in/up | map `.id(currentNodeID)` with `.transition(.scale(0.92).combined(with: .opacity))`, `.smooth(duration: 0.35)` | `.opacity`, 0.15 s |
| Scan ring | §1.5 | §1.5 |

No confetti, no celebratory bursts, no sound. Nothing loops while idle.

### 1.7 Accessibility

- Every page is usable by keyboard only: sidebar (⌘1–⌘8 via hidden buttons
  in `CleanerFeatureView`), lists, primary buttons (`.defaultAction`), ⌘R,
  ⌘., ⌘⌫, Space, ⇧⌘R, ⌘[, ⌘↑.
- VoiceOver: orbs, backdrops and rings-as-decoration are hidden; cards are
  buttons with full labels; rows use `.accessibilityElement(children:
  .combine)`; tags are text; the sunburst canvas exposes
  `.accessibilityChildren` with one element per visible top-ring arc (label
  "name, size", trait button, action opens/selects); the capacity bar is
  one element with a value string of all four segments.
- `TriStateCheckbox` wraps `NSButton` with `allowsMixedState = true`, so
  VoiceOver reads "mixed" natively.
- Announcements: checkup finished; removal finished ("Moved 45 items, 6.9 GB,
  to the Trash").
- Color is never the only signal (tags have text, severity has a symbol and
  text, the map has the list).
- Increase Contrast: orb rim and card border switch to `Color.primary`
  opacity 0.6. Reduce Transparency: no blur, no glass, solid backgrounds.
- Hit targets ≥ 20 pt for small buttons in rows; cards are large.

### 1.8 Honesty rules per area

- **Protection** never claims to detect or remove malware. "Likely adware"
  only when a name matches `ProtectionRules.adwareNames`; everything else is
  "worth a look". The header always states it is not an antivirus.
- **Performance** shows real numbers; tasks are suggestions with real
  actions (open the right System Settings pane, open a Cleaner page, quit an
  app politely). No "free memory" action exists.
- **Applications** shows "Update available" only when a feed or the App
  Store reports a higher version; everything else is "Up to Date" (checked)
  or "Unknown" with the reason.
- **Disk Analyzer** shows purgeable and hidden space as their own segments;
  only items the policy allows can be selected.

---

## 2. Contracts (exact public API; workers code against these)

### 2.1 `Cleaner/Model/CleanerPage.swift` (WP0, new)

```swift
import Foundation

/// The Cleaner's pages, in sidebar order. ⌘1 to ⌘8 follow this order.
public enum CleanerPage: String, CaseIterable, Hashable, Sendable, Identifiable {
    case checkup, cleanup, protection, performance, applications, clutter, diskAnalyzer, settings
    public var id: String { rawValue }
    public var title: String      // "Checkup", "Cleanup", "Protection", "Performance", "Applications", "Clutter", "Disk Analyzer", "Settings"
    public var symbol: String     // stethoscope, bubbles.and.sparkles, checkmark.shield, gauge.with.dots.needle.67percent, app.badge, doc.on.doc, chart.pie, gearshape
    public var area: CleanerArea? // the matching area; nil for checkup, diskAnalyzer, settings
}

/// The five areas a checkup covers, in card order.
public enum CleanerArea: String, CaseIterable, Hashable, Sendable, Identifiable {
    case cleanup, protection, performance, applications, clutter
    public var id: String { rawValue }
    public var title: String      // same as the page title
    public var symbol: String     // same as the page symbol
    public var page: CleanerPage  // .cleanup -> .cleanup, etc.
}

/// Artwork kinds for HeroOrb: the five areas plus the checkup and the disk analyzer.
public enum CleanerHeroKind: String, CaseIterable, Hashable, Sendable {
    case checkup, cleanup, protection, performance, applications, clutter, disk
    public var symbol: String     // the page symbol of the same name ("chart.pie" for disk)
    public init(_ area: CleanerArea)
}

public extension CleanerService.Phase {
    /// Named to avoid clashing with private helpers in older view files.
    var isRunning: Bool { get }          // .working
    var isDone: Bool { get }             // .finished
    var runningMessage: String? { get }  // the .working text
    var finishedDate: Date? { get }
}
```

### 2.2 `Cleaner/Checkup/JunkGroup.swift` and `CheckupSummary.swift` (WP0, new)

```swift
public enum JunkGroup: String, CaseIterable, Hashable, Sendable, Identifiable {
    case appJunk, developer, packageManagers, downloads, backups, trash
    public var id: String { rawValue }
    public var title: String   // "App Caches and Logs", "Developer Tools", "Package Manager Caches", "Old Downloads", "Device Backups", "Trash"
    public var symbol: String  // "shippingbox", "hammer", "terminal", "arrow.down.circle", "iphone", "trash"
    public var categories: [JunkCategory]
    // appJunk: userCaches, userLogs
    // developer: xcodeDerivedData, xcodeDeviceSupport, xcodeArchives, simulatorCaches
    // packageManagers: homebrewCache, npmCache, pipCache, yarnCache, cocoaPodsCache, gradleCache
    // downloads: oldInstallers, partialDownloads, mailDownloads
    // backups: iosBackups
    // trash: trash
    public static func group(of category: JunkCategory) -> JunkGroup
    /// Highest risk among the group's categories.
    public var risk: CleanerRisk
}

public enum GroupSelection: Sendable, Hashable { case none, some, all }

public extension JunkGroup {
    /// Selection over the group's categories that are in `nonEmpty`. `.none` when none of them is non-empty.
    func selection(selected: Set<JunkCategory>, nonEmpty: Set<JunkCategory>) -> GroupSelection
}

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
    public var withFindings: [AreaResult] { get }
    public var cleanAreas: [CleanerArea] { get }
    public static func make(_ input: CheckupInput) -> CheckupSummary
}
```

Summary rules (exact):

| Area | hasFindings | headline | unit | detail |
| --- | --- | --- | --- | --- |
| cleanup | `junkBytes >= 1_048_576` | bytes (`ByteCountFormatter`, `.file`) | "of junk" | "\(bytes(junkSafeBytes)) safe to remove" |
| protection | `findings > 0` | "\(findings)" | "item worth a look" / "items worth a look" | `likelyAdware > 0` ? "\(n) likely adware" : "In login programs, extensions and apps" |
| performance | `tasks > 0` | "\(tasks)" | "task" / "tasks" | "Suggestions to keep your Mac running well" |
| applications | `updates > 0` | "\(updates)" | "update" / "updates" | first two names joined ", "; if more: " and \(n) more" |
| clutter | `duplicateGroups + similarGroups + largeOldCount > 0` | bytes(duplicateBytes + largeOldBytes) | "of clutter" | "\(duplicateGroups) duplicate sets, \(largeOldCount) large or old files" |

When `hasFindings` is false: headline "", unit "", detail "Nothing to do".

### 2.3 Protection (WP1, new folder `Cleaner/Protection/`)

```swift
public enum FindingKind: String, Codable, CaseIterable, Sendable, Hashable {
    case loginProgram, browserExtension, app, browserPolicy, networkProxy
    public var title: String   // "Login Programs", "Browser Extensions", "Apps", "Browser Policies", "Network"
    public var symbol: String  // "person.badge.clock", "puzzlepiece.extension", "app.dashed", "building.columns", "network"
}

public enum FindingLevel: Int, Codable, Comparable, Sendable, Hashable {
    case worthALook = 0, likelyAdware = 1
    public var title: String   // "Worth a Look", "Likely Adware"
}

public struct ProtectionFinding: Identifiable, Hashable, Sendable {
    public let id: String            // "\(kind.rawValue):\(stable path or key)"
    public let kind: FindingKind
    public let level: FindingLevel
    public let title: String
    public let subtitle: String
    public let reasons: [String]     // at least one, full sentences
    public let revealURL: URL?
    public let removableURL: URL?    // only for plists directly in ~/Library/LaunchAgents
    public let appBundleID: String?  // only for kind == .app
    public init(...)                 // memberwise, all parameters
}

public enum SignatureStatus: Hashable, Sendable {
    case apple, appStore, developerID(team: String), adHoc, unsigned, invalid, unreadable
}

public struct SignatureInfo: Hashable, Sendable {
    public let status: SignatureStatus
    public let isNotarized: Bool?    // nil when unknown
    public let isQuarantined: Bool
    public init(status: SignatureStatus, isNotarized: Bool?, isQuarantined: Bool)
}

public protocol SignatureReading: Sendable {
    func read(_ url: URL) -> SignatureInfo
}

/// Security.framework, in process. No codesign/spctl processes.
public struct CodeSignatureReader: SignatureReading { public init() }

public enum ProtectionRules {
    /// Lower-case adware family names from public security research.
    public static let adwareNames: [String] = [
        "genieo", "vsearch", "pirrit", "bundlore", "shlayer", "adload",
        "searchmine", "maxofferdeal", "mughthesec", "crossrider", "installcore",
    ]
    public static func adwareMatch(_ text: String) -> String?   // first name contained, case-insensitive
    public static let scriptRunners: Set<String> = ["sh", "bash", "zsh", "python", "python3", "perl", "ruby", "osascript", "curl", "node"]
    public static let unusualPrefixes: [String] = ["/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/", "/Users/Shared/"]
    public static let storeUpdateHosts: Set<String> = ["clients2.google.com", "edge.microsoft.com", "update.googleapis.com"]
    public static let riskyExtensionPermissions: Set<String> = ["proxy", "management", "debugger"]
}

public enum PersistenceInspector {
    /// Pure rules over launchd items. `arguments` returns ProgramArguments of a plist.
    public static func findings(
        items: [StartupItem], home: URL,
        exists: (String) -> Bool,
        arguments: (URL) -> [String],
        signature: (URL) -> SignatureInfo
    ) -> [ProtectionFinding]
    public static func arguments(ofPlistAt url: URL) -> [String]   // ProgramArguments or []
}

public struct BrowserProfile: Hashable, Sendable { public let browser: String; public let profile: String; public let extensionsURL: URL }

public enum BrowserExtensionInspector {
    /// Chromium browsers under home: Chrome, Brave, Edge, Vivaldi, Arc.
    public static func profiles(home: URL) -> [BrowserProfile]
    public static func findings(in profiles: [BrowserProfile]) -> [ProtectionFinding]
    /// ExtensionInstallForcelist in the given managed/user preference plists.
    public static func policyFindings(plists: [URL]) -> [ProtectionFinding]
    public static func standardPolicyPlists(home: URL) -> [URL]
}

public enum AppSignatureInspector {
    public static func findings(apps: [InstalledApp], signature: (URL) -> SignatureInfo) -> [ProtectionFinding]
}

public struct ProxySettings: Hashable, Sendable {
    public var httpProxy: String?    // "host:port"
    public var httpsProxy: String?
    public var socksProxy: String?
    public var autoConfigURL: String?
    public init(...)                 // memberwise, all default nil
    public static func current() -> ProxySettings   // SCDynamicStoreCopyProxies
    public var finding: ProtectionFinding?          // nil when nothing is set
}

public struct XProtectStatus: Hashable, Sendable {
    public let version: String
    public let updated: Date?
    public static func read(bundle: URL = URL(fileURLWithPath:
        "/Library/Apple/System/Library/CoreServices/XProtect.bundle")) -> XProtectStatus?
}

@MainActor @Observable
public final class ProtectionStore {
    public private(set) var phase: CleanerService.Phase = .idle
    public private(set) var findings: [ProtectionFinding] = []   // sorted: level desc, kind order, title
    public private(set) var xprotect: XProtectStatus?
    public init(home: URL,
                signatures: any SignatureReading = CodeSignatureReader(),
                startupRoots: [(URL, StartupScope)]? = nil,      // nil = StartupItems.standardRoots(home:)
                policyPlists: [URL]? = nil,                       // nil = standardPolicyPlists(home:)
                proxies: @escaping @Sendable () -> ProxySettings = { ProxySettings.current() },
                xprotectBundle: URL? = nil)                       // nil = default XProtect path
    /// Runs every check off the main actor; replaces `findings` when done. A newer call cancels an older one.
    public func scan(apps: [InstalledApp])
    public func cancel()
}
```

Rules, exact:

- **Login programs** (`PersistenceInspector.findings`): skip items whose
  `label` starts with `com.apple.` **and** whose program starts with
  `/System/` or `/usr/`. For each other item with a non-nil absolute
  `program`, collect reasons:
  1. `!exists(program)` → "Its program is missing, so it is probably left
     over from a removed app."
  2. program has a path component starting with "." or starts with any
     `unusualPrefixes` → "It runs a program from a hidden or temporary
     folder."
  3. program exists, is not a script runner, and `signature(program).status`
     is `.unsigned`, `.adHoc` or `.invalid` → "Its program is not signed by
     an identified developer."
  4. last path component of program is in `scriptRunners` and any argument
     contains "http://", "https://", "/." or one of `unusualPrefixes` → "It
     runs a script or downloads something each time you log in."
  5. `adwareMatch(label + " " + program)` → level `.likelyAdware`, reason
     "Its name matches adware reported by security researchers
     (\(Name))." (`Name` = capitalized match).
  Level `.likelyAdware` if rule 5 fired, else `.worthALook`. Title =
  `label`; subtitle = `CleanerPath.display(item.url)`; `revealURL` =
  `item.url`; `removableURL` = `item.url` only when `scope == .userAgent`.
  Id `"loginProgram:\(item.url.path)"`.
- **Browser extensions**: profiles are directories named `Default` or
  starting with `Profile ` under each browser root: Chrome `Library/Application
  Support/Google/Chrome`, Brave `Library/Application
  Support/BraveSoftware/Brave-Browser`, Edge `Library/Application
  Support/Microsoft Edge`, Vivaldi `Library/Application Support/Vivaldi`, Arc
  `Library/Application Support/Arc/User Data`. For each
  `Extensions/<id>/<version>/manifest.json` (highest version folder by
  `localizedStandardCompare`), parse JSON. Name: `name`; if it is
  `__MSG_key__`, read `_locales/<default_locale or "en">/messages.json`
  and use `[key].message` (key match case-insensitive), else the id.
  Reasons: (a) `update_url` missing or its host not in `storeUpdateHosts` →
  "It was not installed from the browser’s store."; (b) `permissions` ∪
  `host_permissions` contains `<all_urls>`, `*://*/*`, `http://*/*` or
  `https://*/*` **and** contains any `riskyExtensionPermissions` → "It can
  read every website and change \(perm) settings." (perm: "proxy",
  "extension", "debugger"); (c) `adwareMatch(name + " " + id)` → likely
  adware reason as above. A finding only when at least one reason fired.
  Title = name; subtitle = "\(browser) · \(profile)"; `revealURL` = the
  extension's `<id>` folder; `removableURL` nil. Id
  `"browserExtension:\(browser):\(profile):\(id)"`.
- **Browser policies**: for each plist in `policyPlists` that exists and has
  a non-empty array `ExtensionInstallForcelist` → one finding: title "An
  extension is forced on by a policy", subtitle the plist path, reason "If
  your Mac isn’t managed by work or school, this is worth a look." Standard
  plists: `/Library/Managed Preferences/com.google.Chrome.plist`,
  `/Library/Managed Preferences/com.brave.Browser.plist`,
  `/Library/Managed Preferences/com.microsoft.Edge.plist`, and the same three
  names under `home/Library/Preferences/`.
- **Apps** (`AppSignatureInspector`): skip `isAppleApp` and
  `isAppStoreApp`. Reasons from `signature(app.url)`: `.unsigned`/`.adHoc` →
  "It is not signed by an identified developer."; `.invalid` → "Its
  signature is broken, so it may have been changed after it was signed.";
  `.developerID` with `isNotarized == false` and `isQuarantined` → "Apple has
  not checked it for malicious software (not notarized)."; adware name match
  on `name + " " + bundleID` → likely adware. Title app name, subtitle
  `CleanerPath.display(app.url)`, `appBundleID` = bundle id, `revealURL`
  app url. Id `"app:\(app.url.path)"`.
- **Network**: `ProxySettings.finding` when any field is set: title "Web
  traffic goes through a proxy", subtitle the first set value, reason "If
  you or your work didn’t set this up, it’s worth a look." Id
  `"networkProxy:\(subtitle)"`.
- `CodeSignatureReader.read`: `SecStaticCodeCreateWithPath(url as CFURL, [],
  &code)`; failure → `.unreadable`. Validity with
  `SecStaticCodeCheckValidity(code, flags, nil)` where `flags` skips
  resource validation for speed: write `SecCSFlags.doNotValidateResources`;
  if that member does not exist in the SDK, write
  `SecCSFlags(rawValue: kSecCSDoNotValidateResources)`.
  `errSecCSUnsigned` → `.unsigned`; any other error → `.invalid`. Then requirements via
  `SecRequirementCreateWithString`: `"anchor apple"` → `.apple`; `"anchor
  apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9]
  exists"` → `.appStore`. Else read `SecCodeCopySigningInformation(code,
  SecCSFlags(rawValue: kSecCSSigningInformation), &info)`; `kSecCodeInfoFlags`
  & `SecCodeSignatureFlags.adhoc.rawValue` → `.adHoc`; `kSecCodeInfoTeamIdentifier`
  → `.developerID(team:)`, missing → `.adHoc`. Notarized: requirement
  `"notarized"` passes → true, fails → false, cannot create → nil.
  Quarantine: `getxattr(path, "com.apple.quarantine", nil, 0, 0,
  XATTR_NOFOLLOW) >= 0`.

### 2.4 Performance (WP2, new folder `Cleaner/Performance/`)

```swift
public struct ProcessTimes: Hashable, Sendable {
    public let pid: Int32
    public let name: String
    public let cpuTicks: UInt64       // ri_user_time + ri_system_time (mach ticks)
    public let footprint: UInt64
}

public struct ProcessActivity: Identifiable, Hashable, Sendable {
    public let id: Int32              // pid
    public let name: String
    public let cpuPercent: Double     // per core, like Activity Monitor (can exceed 100)
    public let memory: UInt64
    public let bundleID: String?
    public let isRegularApp: Bool     // NSRunningApplication activationPolicy == .regular
}

public enum ProcessSampler {
    public static func sample() -> [ProcessTimes]           // proc_listallpids + proc_pid_rusage(RUSAGE_INFO_V4) + proc_name
    public static func timebase() -> (numer: UInt32, denom: UInt32)  // mach_timebase_info
    /// Pure. CPU % = Δticks * numer / denom / elapsedNanos * 100. Processes missing from `before` get 0 %.
    public static func activity(before: [ProcessTimes], after: [ProcessTimes], elapsedNanos: UInt64,
                                timebase: (numer: UInt32, denom: UInt32),
                                apps: [Int32: (bundleID: String?, isRegular: Bool)]) -> [ProcessActivity]
    /// Pure. Highest CPU first, then memory, then pid; at most `limit`.
    public static func top(_ list: [ProcessActivity], limit: Int) -> [ProcessActivity]
}

public enum MaintenanceAction: Hashable, Sendable {
    case openURL(URL)                 // System Settings panes
    case openPage(CleanerPage)
    case showProcesses
    case info
}

public struct MaintenanceTask: Identifiable, Hashable, Sendable {
    public let id: String
    public let symbol: String
    public let title: String
    public let detail: String
    public let actionTitle: String?   // nil for .info
    public let action: MaintenanceAction
}

public struct MaintenanceFacts: Hashable, Sendable {
    public var uptimeDays: Double = 0
    public var freeBytes: Int64 = 0
    public var totalBytes: Int64 = 0
    public var trashBytes: Int64 = 0
    public var pressure: MemoryPressure = .normal
    public var swapUsed: UInt64 = 0
    public var enabledStartupItems: Int = 0
    public var hasFullDiskAccess: Bool = true
    public var macOSUpdatesAvailable: Int? = nil
    public var busyApps: [String] = []    // regular apps at >= 80 % CPU
    public init() {}
    public static func uptimeDays(now: Date = Date()) -> Double     // sysctl kern.boottime
    public static func macOSUpdatesAvailable(plist: URL = URL(fileURLWithPath:
        "/Library/Preferences/com.apple.SoftwareUpdate.plist")) -> Int?   // LastRecommendedUpdatesAvailable
}

public enum MaintenanceAdvisor {
    public static func tasks(_ facts: MaintenanceFacts) -> [MaintenanceTask]   // pure, fixed order below
}

public enum SettingsLinks {
    public static let loginItems = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
    public static let fullDiskAccess = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    public static let softwareUpdate = URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!
    public static let network = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")!
}
// (Static string literals: the force unwrap is on a constant, which rule 2 allows.)

@MainActor @Observable
public final class PerformanceStore {
    public private(set) var phase: CleanerService.Phase = .idle
    public private(set) var memory: MemorySnapshot?
    public private(set) var processes: [ProcessActivity] = []   // top 12
    public private(set) var startupItems: [StartupItem] = []
    public private(set) var tasks: [MaintenanceTask] = []
    public private(set) var uptimeDays: Double = 0
    public init(home: URL, startupRoots: [(URL, StartupScope)]? = nil)
    /// One full refresh: two CPU samples 1 s apart, memory, startup items, facts, tasks.
    public func refresh(trashBytes: Int64, hasFullDiskAccess: Bool)
    /// Lighter refresh for the live table (CPU over 1 s + memory). Does not change `phase`.
    public func refreshProcesses() async
    /// Polite quit of a regular app. False when the pid is not a regular app.
    @discardableResult public func quit(pid: Int32) -> Bool
}
```

`MaintenanceAdvisor.tasks` order and rules:

1. `macOSUpdatesAvailable ?? 0 > 0` → id "macosUpdates", symbol
   "arrow.down.circle", "Install macOS Updates", "\(n) update(s) waiting in
   Software Update.", "Open Settings", `.openURL(softwareUpdate)`.
2. `!hasFullDiskAccess` → "fullDiskAccess", "lock.open", "Allow Full Disk
   Access", "Some caches and mail downloads can’t be checked without it.",
   "Open Settings", `.openURL(fullDiskAccess)`.
3. `totalBytes > 0 && (freeBytes < totalBytes / 10 || freeBytes <
   20_000_000_000)` → "lowDisk", "internaldrive", "Your Disk Is Almost Full",
   "\(bytes(free)) free. macOS needs room for updates and swap.", "Open Disk
   Analyzer", `.openPage(.diskAnalyzer)`.
4. `pressure == .warning || .critical || swapUsed > 2_147_483_648` →
   "memory", "memorychip", "Memory Is Under Pressure", "Quitting apps you are
   not using gives memory back.", "Show Processes", `.showProcesses`.
5. `!busyApps.isEmpty` → "busyApps", "flame", "\(first) Is Very Busy" (or
   "\(n) Apps Are Very Busy"), "It has used most of a processor core for a
   while.", "Show Processes", `.showProcesses`.
6. `trashBytes >= 1_073_741_824` → "trash", "trash", "Empty the Trash",
   "\(bytes) is still in the Trash.", "Review…", `.openPage(.cleanup)`.
7. `enabledStartupItems >= 10` → "startup", "person.badge.clock", "Review
   Login Items", "\(n) programs start when you log in.", "Open Settings",
   `.openURL(loginItems)`.
8. `uptimeDays >= 7` → "restart", "restart", "Restart Your Mac", "It has been
   running for \(Int(uptimeDays)) days. A restart finishes updates and clears
   temporary files.", nil, `.info`.

CPU sampling: `ri_user_time` / `ri_system_time` are mach ticks on Apple
silicon; always convert with the timebase. `busyApps` = regular apps with
`cpuPercent >= 80` in the full refresh.

### 2.5 Updates (WP3, new folder `Cleaner/Updates/`)

```swift
public enum VersionCompare {
    /// Splits on any non-alphanumeric; numeric parts compare as numbers, text parts
    /// case-insensitively; missing parts count as 0. "1.10" > "1.9", "2.0" == "2", "1.0b2" < "1.0".
    public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult
}

public struct AppcastItem: Hashable, Sendable {
    public var title: String?
    public var version: String?             // sparkle:version (element or enclosure attribute)
    public var shortVersion: String?        // sparkle:shortVersionString
    public var minimumSystemVersion: String?
    public var channel: String?
}

public enum AppcastParser {
    public static func items(from data: Data) -> [AppcastItem]      // XMLParser, namespaces off
    /// Highest `version ?? shortVersion` among items with no channel whose minimum system is <= `os`.
    public static func latest(_ items: [AppcastItem], os: OperatingSystemVersion) -> AppcastItem?
}

public enum UpdateSource: Hashable, Sendable {
    case developerFeed(URL)
    case appStore(trackID: Int)
}

public enum UpdateStatus: Hashable, Sendable {
    case upToDate(UpdateSource)
    case available(version: String, source: UpdateSource)
    case unknown(reason: String)
}

public struct AppUpdate: Identifiable, Hashable, Sendable {
    public var id: String { app.id }
    public let app: InstalledApp
    public let currentVersion: String
    public let status: UpdateStatus
}

public typealias UpdateTransport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

public enum UpdateNetwork {
    /// Ephemeral session: no cache, no cookies, 15 s timeouts, redirects only to https,
    /// header "User-Agent: UltraMac". Throws when the body exceeds 2 MB or the status is not 2xx.
    public static let transport: UpdateTransport
}

public struct AppBundleInfo: Hashable, Sendable {
    public let shortVersion: String?
    public let buildVersion: String?
    public let feedURL: URL?                // SUFeedURL, https only (http → nil, reported as insecure)
    public let hasInsecureFeed: Bool
    public static func read(app: URL) -> AppBundleInfo
}

public struct UpdateChecker: Sendable {
    public init(transport: @escaping UpdateTransport = UpdateNetwork.transport,
                os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
                region: String = Locale.current.region?.identifier.lowercased() ?? "us")
    public func status(for app: InstalledApp, info: AppBundleInfo) async -> UpdateStatus
    /// At most 4 requests at once. Results keyed by app id.
    public func check(_ apps: [InstalledApp]) async -> [String: AppUpdate]
}

@MainActor @Observable
public final class UpdatesStore {
    public private(set) var phase: CleanerService.Phase = .idle
    public private(set) var results: [String: AppUpdate] = [:]
    public var available: [AppUpdate] { get }   // .available only, sorted by app name
    public init(checker: UpdateChecker = UpdateChecker())
    /// `online == false` marks every app unknown("Online update checks are off.") without any request.
    public func check(apps: [InstalledApp], online: Bool)
    public func cancel()
}
```

`status(for:info:)` order: Apple app → `.unknown("Updated with macOS.")`;
App Store app → GET
`https://itunes.apple.com/lookup?bundleId=<id>&country=<region>&entity=macSoftware`,
take `results[0].version` and `trackId`; compare with `info.shortVersion`;
no result → `.unknown("Not found in the App Store.")`. Else `feedURL` →
fetch, `AppcastParser.latest`; when both `item.version` and
`info.buildVersion` exist compare those, else compare `item.shortVersion ??
item.version` with `info.shortVersion`; newer → `.available(version:
item.shortVersion ?? item.version, source:)`, else `.upToDate`.
`hasInsecureFeed` → `.unknown("Its update feed is not secure, so it was not
checked.")`. No feed → `.unknown("This app updates itself or through
another tool.")`. Any thrown error → `.unknown("Could not check right
now.")`. Results cached in the store for 6 hours (no disk cache).

### 2.6 Disk Analyzer model (WP4, new files in `Cleaner/Space/`)

```swift
public enum DiskTarget: Hashable, Sendable {
    case home, startupDisk, folder(URL)
    /// .home → home; .startupDisk → "/System/Volumes/Data" when it exists, else "/"; .folder → the url.
    public func scanRoot(home: URL, fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL
    public func title(home: URL) -> String   // "Home Folder", volume localized name or "Macintosh HD", folder name
}

public enum DiskPath {
    /// "/System/Volumes/Data/Users/x" → "/Users/x"; "/System/Volumes/Data" → "/"; anything else unchanged.
    public static func userFacing(_ url: URL) -> URL
}

public struct DiskBreakdown: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case scanned, hidden, purgeable, free }
    public struct Segment: Hashable, Sendable { public let kind: Kind; public let bytes: Int64 }
    public let total: Int64
    public let segments: [Segment]   // in Kind order, zero-byte segments kept; bytes sum == total (clamped)
    /// scanned = min(scanned, used); hidden = used - scanned; purgeable = volume.purgeable;
    /// free = volume.available. If the sum exceeds total, free is reduced to fit.
    public static func make(volume: VolumeSpace, scannedBytes: Int64) -> DiskBreakdown
}

public enum SunburstLayout {
    public struct Arc: Hashable, Sendable, Identifiable {
        public let id: String          // node id
        public let depth: Int          // 1 = children of the center
        public let start: Double       // radians, 0 at 12 o'clock, clockwise
        public let end: Double
        public let colorIndex: Int     // index of the depth-1 ancestor among the center's children
        public let isDirectory: Bool
        public let isAggregate: Bool
    }
    /// Arcs for `root`'s descendants down to `maxDepth`; each child's span is proportional to its
    /// allocated bytes within the parent's span; arcs narrower than `minAngle` are dropped (with their subtree).
    public static func arcs(for root: SpaceNode, maxDepth: Int = 3, minAngle: Double = 0.006) -> [Arc]
    /// The arc under `point`, given the map center, hole radius and ring width. nil in the hole or outside.
    public static func hit(_ point: CGPoint, center: CGPoint, holeRadius: Double, ringWidth: Double, arcs: [Arc]) -> Arc?
    public static func isInHole(_ point: CGPoint, center: CGPoint, holeRadius: Double) -> Bool
}
```

Removal from the Disk Analyzer: the view builds items with
`CleanableItem.make(url: DiskPath.userFacing(node.url), source: .largeFile,
risk: .caution, sizer: DirectorySizer())` only for nodes where
`service.policy.check(DiskPath.userFacing(node.url), source: .largeFile) ==
nil`; everything else is shown locked. (Policy keeps `scanRoots = [home]`,
so only home items can be removed even in a whole-disk scan.)

Removal of a login program (Protection): `CleanableItem.make(url:
finding.removableURL, source: .orphan, risk: .caution, sizer:
DirectorySizer(), note: "Takes effect after you log out.")` → existing
`CleanerReviewSheet`. The policy already allows `.orphan` items that are
direct children of `~/Library/LaunchAgents`.

### 2.7 CleanerService additions (WP6, edit)

Additive only; every existing member keeps its signature and behavior.

```swift
// Stored
public let protection: ProtectionStore
public let performance: PerformanceStore
public let updates: UpdatesStore
public private(set) var checkupStarted: Date?
public private(set) var diskTarget: DiskTarget = .home

// init gains three trailing parameters with defaults (existing call sites compile unchanged):
//   protection: ProtectionStore? = nil, performance: PerformanceStore? = nil, updates: UpdatesStore? = nil
// nil builds ProtectionStore(home: home), PerformanceStore(home: home, startupRoots: nil), UpdatesStore().

// Checkup
public func runCheckup()                       // forces junk, files, apps (then protection + updates), performance
public func cancelCheckup()                    // cancel() + protection.cancel() + updates.cancel()
public var checkupPhase: Phase { get }         // .idle if checkupStarted == nil; .working(first running message
                                               //  in area order) if any area phase isRunning or apps are loading
                                               //  for a pending check; else .finished(latest finished date)
public var checkupProgress: Double { get }     // finished areas / 5
public func areaPhase(_ area: CleanerArea) -> Phase   // cleanup=junkPhase, clutter=filesPhase,
                                               //  applications=updates.phase (working while appsPhase working),
                                               //  protection=protection.phase (working while apps load for it),
                                               //  performance=performance.phase
public var checkupInput: CheckupInput { get }
public var checkupSummary: CheckupSummary { get }      // CheckupSummary.make(checkupInput)

// Areas
public func scanProtection(force: Bool = false)  // apps fresh → protection.scan(apps); else mark pending + loadApps(force:)
public func checkUpdates(force: Bool = false)    // same pattern; updates.check(apps:online: settings.checkUpdatesOnline)
public func refreshPerformance()                 // performance.refresh(trashBytes: bytes(in: .trash), hasFullDiskAccess:)
public var protectionFindings: [ProtectionFinding] { get }   // minus settings.ignoredFindingIDs
public func ignoreFinding(_ id: String)
public func unignoreFinding(_ id: String)

// Junk groups
public func groupSelection(_ group: JunkGroup) -> GroupSelection
public func setGroup(_ group: JunkGroup, selected: Bool)     // every category of the group
public var nonEmptyCategories: Set<JunkCategory> { get }
public var junkTotalBytes: Int64 { get }                     // all except .trash
public var junkSafeBytes: Int64 { get }                      // junkReviewItems total

// Disk
public func scanDisk(_ target: DiskTarget)                   // sets diskTarget, scanSpace(root: target.scanRoot(home:))
```

Pending-check plumbing inside `CleanerService.swift`: two private flags
`pendingProtection`, `pendingUpdates`. `applyApps` (existing) gains, after
assigning results: `if pendingProtection { pendingProtection = false;
protection.scan(apps: apps) }` and the same for updates. `cancel()` clears
both flags. `isFresh(.apps)` decides whether apps must be reloaded.

`CleanerSettings` (in `CleanerModel.swift`) gains, with defaults:
`checkUpdatesOnline: Bool = true`, `ignoredFindingIDs: [String] = []`, and an
explicit `init(from decoder:)` that uses `decodeIfPresent` for **every**
field (falling back to the init defaults), so settings saved before the
redesign keep their values. The memberwise `init` gains the two parameters
at the end with defaults.

`CleanerModule.actions`: same id `cleaner.scan`, title "Run Checkup", symbol
`stethoscope`, runs `CleanerService.shared.runCheckup()`; the `section`
assignment is removed. `CleanerSection` and `service.section` stay
(unused, documented "Kept for API stability; pages are `CleanerPage`").

### 2.8 Navigation (WP0, edit `UI/LauncherModel.swift`, `UI/MainView.swift`)

```swift
public enum SidebarItem: Hashable {
    case features
    case module(String)
    case cleaner(CleanerPage)
    // resolved(_:installedIDs:):
    //   nil → .features
    //   .module(id) where id not installed → .features
    //   .module("cleaner") installed → .cleaner(.checkup)
    //   .cleaner(_) when "cleaner" not installed → .features
    //   otherwise unchanged
}
```

`LauncherModel.pageTitle`: `.cleaner(let page)` → `page.title`.

### 2.9 Shared UI components (WP5, new folder `Cleaner/UI/Design/`)

```swift
extension CleanerHeroKind { var tint: Color }        // §1.2 table
extension CleanerArea { var tint: Color }            // CleanerHeroKind(self).tint
enum CleanerStyle { static let cardHeight: CGFloat = 180; static let headerOrb: CGFloat = 72;
                    static let cardOrb: CGFloat = 64; static let heroOrb: CGFloat = 168 }
enum DiskPalette { static let colors: [Color]; static func color(_ index: Int, depth: Int, scheme: ColorScheme) -> Color }

struct HeroOrb: View { init(kind: CleanerHeroKind, size: CGFloat, isActive: Bool = false) }
struct ScanRing: View { init(progress: Double?, tint: Color, lineWidth: CGFloat = 6) }
struct AreaBackdrop: View { init(tint: Color, isAnimated: Bool = false) }
struct AreaHeader<Trailing: View>: View {
    init(kind: CleanerHeroKind, value: String, caption: String, note: String? = nil,
         isScanning: Bool, @ViewBuilder trailing: () -> Trailing)
}
extension AreaHeader where Trailing == EmptyView {
    init(kind: CleanerHeroKind, value: String, caption: String, note: String? = nil, isScanning: Bool)
}
struct AreaCard: View {
    init(result: AreaResult, isScanning: Bool, index: Int, action: @escaping () -> Void)
}
struct SelectionBar<Actions: View>: View {
    init(summary: String, @ViewBuilder actions: () -> Actions)
}
struct ScanningState: View {               // centered orb + ring + message + Stop
    init(kind: CleanerHeroKind, message: String, progress: Double?, onStop: @escaping () -> Void)
}
struct TriStateCheckbox: NSViewRepresentable {   // NSButton(checkboxWithTitle: "", ...), allowsMixedState = true
    init(state: GroupSelection, label: String, onChange: @escaping (Bool) -> Void)   // mixed/off click → true; on → false
}
enum CleanerLinks {
    @MainActor static func open(_ url: URL)      // NSWorkspace.shared.open
    @MainActor static func reveal(_ url: URL)    // activateFileViewerSelecting
}
```

---

## 3. Work packages

Waves run in order; packages inside a wave run in parallel and touch
disjoint files.

| Wave | Packages |
| --- | --- |
| 0 | WP0 |
| 1 | WP1, WP2, WP3, WP4, WP5 |
| 2 | WP6 |
| 3 | WP7, WP8, WP9, WP10, WP11 |
| 4 | WP12 (integration) |

### WP0 Contracts and sidebar navigation — budget 330 — needs nothing

Files:
- new `Sources/UltraMacCore/Cleaner/Model/CleanerPage.swift` (§2.1)
- new `Sources/UltraMacCore/Cleaner/Checkup/JunkGroup.swift` (§2.2)
- new `Sources/UltraMacCore/Cleaner/Checkup/CheckupSummary.swift` (§2.2)
- edit `Sources/UltraMacCore/UI/LauncherModel.swift` (§2.8: enum case,
  `resolved`, `pageTitle`)
- edit `Sources/UltraMacCore/UI/MainView.swift`: Features section filters
  out `CleanerModule.moduleID`; when Cleaner is installed add
  `Section("Cleaner", isExpanded: $cleanerExpanded)` (`@AppStorage(
  "funmac.cleaner.sidebarExpanded") var cleanerExpanded = true`) with one
  `Label(page.title, systemImage: page.symbol).tag(SidebarItem.cleaner(page))`
  per `CleanerPage.allCases`; detail switch gains `.cleaner(let page)` →
  `CleanerFeatureView(model: model, service: .shared, page: page)`.
- edit `Sources/UltraMacCore/Cleaner/UI/CleanerFeatureView.swift`: new
  `init(model:service:page:)`; remove the toolbar `Picker`; route pages to
  the **existing** views for now: checkup and cleanup →
  `CleanerOverviewView`, clutter → `CleanerFilesView`, applications →
  `CleanerAppsView`, performance → `CleanerSystemView`, protection →
  `ContentUnavailableView("Protection", systemImage: "checkmark.shield",
  description: Text("Coming in this update."))`, diskAnalyzer →
  `SpaceMapView`, settings → `ModuleDetailView(model:moduleID:)`. Hidden
  shortcut buttons ⌘1–⌘8 set `model.sidebarSelection = .cleaner(page)`.
  `.navigationTitle(page.title)`.
- edit `Tests/UltraMacCoreTests/SidebarSelectionTests.swift`: add tests for
  the four new `resolved` rules.
- new `Tests/UltraMacCoreTests/CheckupSummaryTests.swift`: every
  `JunkCategory` is in exactly one group and `group(of:)` agrees; group
  selection none/some/all and the "no non-empty categories → none" case;
  `CheckupSummary.make` for an empty input (five results, none with
  findings, detail "Nothing to do"), each area's threshold and exact strings
  from the §2.2 table (singular and plural), the update names "A, B and 1
  more" rule; `CleanerPage.allCases.count == 8` and every `area?.page ==
  page`.

Acceptance: build passes; the app shows the Cleaner section in the sidebar
with eight rows, each opening a page; no segmented picker in the toolbar;
`SidebarSelectionTests` and `CheckupSummaryTests` pass.

### WP1 Protection engine — budget 600 — needs WP0

Files (all new, `Sources/UltraMacCore/Cleaner/Protection/`):
`ProtectionModel.swift` (FindingKind, FindingLevel, ProtectionFinding,
SignatureStatus, SignatureInfo, SignatureReading, ProtectionRules),
`CodeSignatureReader.swift`, `PersistenceInspector.swift`,
`BrowserExtensionInspector.swift` (+ `AppSignatureInspector` in the same
file), `SystemProtectionStatus.swift` (ProxySettings, XProtectStatus),
`ProtectionStore.swift`. Test: new
`Tests/UltraMacCoreTests/ProtectionTests.swift`.

Implement §2.3 exactly. `ProtectionStore.scan` runs on
`Task.detached(priority: .utility)`, uses a token like `CleanerService` so a
newer scan wins, posts `.working("Checking login programs…")`, "Checking
browser extensions…", "Checking app signatures…", then `.finished(Date())`.
Sorting: level descending, then `FindingKind.allCases` order, then title
(localized standard compare).

Tests (all in `TempTree`, fake `SignatureReading` returning a dictionary
lookup, no real home): each login-program rule fires alone and not on a
clean Developer ID item; Apple items under /System are skipped; adware name
gives `.likelyAdware`; `removableURL` only for `.userAgent`; extension
manifest parsing with `__MSG_` name resolution; outside-store rule; broad +
proxy rule; adblock-like manifest (all_urls + declarativeNetRequest, store
update_url) gives no finding; policy plist with forcelist gives one finding;
app rules (unsigned, invalid, not notarized only when quarantined, App Store
and Apple apps skipped); `ProxySettings.finding` nil when empty; store
`scan` with injected roots finishes and sorts; `CodeSignatureReader().read`
on `/bin/ls` gives `.apple` (reads only a system binary; allowed).

Acceptance: build; `swift test --filter ProtectionTests` passes; `grep -rn
"Process()" Sources/UltraMacCore/Cleaner` empty.

### WP2 Performance engine — budget 420 — needs WP0

Files (new, `Sources/UltraMacCore/Cleaner/Performance/`):
`ProcessActivity.swift` (ProcessTimes, ProcessActivity, ProcessSampler),
`MaintenanceAdvisor.swift` (MaintenanceAction, MaintenanceTask,
MaintenanceFacts, MaintenanceAdvisor, SettingsLinks),
`PerformanceStore.swift`. Test: new
`Tests/UltraMacCoreTests/PerformanceTests.swift`.

Implement §2.4. `refresh` runs detached: sample, sleep 1 s
(`Task.sleep(for: .seconds(1))`), sample, compute; app info from
`NSWorkspace.shared.runningApplications` read on the main actor before the
detached work. Startup items via `StartupItems.list`. Facts: free/total from
`VolumeSpace.read(for: home)`; `enabledStartupItems` = items not disabled in
`.userAgent` and `.allUsersAgent`. `quit(pid:)`:
`NSRunningApplication(processIdentifier:)`, require `.regular`, call
`terminate()`, never `forceTerminate()`.

Tests: `activity` math with a fake timebase (numer 125, denom 3) and known
ticks gives the expected percent; a pid absent before gets 0 %; `top`
ordering and limit; every advisor rule at its threshold and just below; task
order when all fire; `uptimeDays` > 0; `macOSUpdatesAvailable` reads a temp
plist with the key (2) and without it (nil); `ProcessSampler.sample()`
contains this process's pid.

Acceptance: build; `swift test --filter PerformanceTests` passes; no
`forceTerminate`, `kill(` or `Process()` in the folder.

### WP3 App updates engine — budget 450 — needs WP0

Files (new, `Sources/UltraMacCore/Cleaner/Updates/`): `VersionCompare.swift`,
`AppcastParser.swift`, `UpdateChecker.swift` (UpdateSource, UpdateStatus,
AppUpdate, UpdateTransport, UpdateNetwork, AppBundleInfo, UpdateChecker),
`UpdatesStore.swift`. Test: new `Tests/UltraMacCoreTests/AppUpdateTests.swift`.

Implement §2.5. `UpdateNetwork` mirrors `GIFNetwork` (ephemeral config,
`urlCache = nil`, `httpCookieStorage = nil`) with a delegate that allows a
redirect only when the new URL's scheme is `https`. `check` uses a
`withTaskGroup` that keeps at most 4 child tasks in flight.

Tests: `VersionCompare` table (1.10 vs 1.9, 2 vs 2.0, 1.0b2 vs 1.0, "123" vs
"1000", "" vs "1"); appcast with element form, attribute form, a beta
channel item that is ignored, an item needing a newer macOS that is skipped;
`AppBundleInfo.read` on a temp `.app` folder with Info.plist (https feed,
http feed → insecure, none); checker with a fake transport: Sparkle newer
build → available with short version text, same → upToDate, transport throws
→ unknown "Could not check right now."; App Store lookup JSON newer →
`.available(source: .appStore(trackID:))`, empty results → unknown; Apple
app → unknown without any request (fake transport records zero calls);
`UpdatesStore.check(online: false)` makes zero calls.

Acceptance: build; `swift test --filter AppUpdateTests` passes; no test
touches the network.

### WP4 Disk Analyzer model — budget 260 — needs WP0

Files (new): `Sources/UltraMacCore/Cleaner/Space/SunburstLayout.swift`,
`Sources/UltraMacCore/Cleaner/Space/DiskTarget.swift` (DiskTarget, DiskPath),
`Sources/UltraMacCore/Cleaner/Space/DiskBreakdown.swift`. Test: new
`Tests/UltraMacCoreTests/DiskAnalyzerTests.swift`.

Implement §2.6. Sunburst: root span `0..<2π`; children in the node's order
(already largest first); a child's span = parent span × child.allocated /
parent.allocated (skip when parent.allocated == 0); directories recurse while
`depth < maxDepth` and they are not packages; `colorIndex` = index of the
depth-1 ancestor. `hit`: distance `d` from center; ring = `Int((d -
holeRadius) / ringWidth) + 1`; angle = `atan2(dx, -dy)` normalised to
`0..<2π` (12 o'clock = 0, clockwise, with y growing downward); return the arc
with that depth whose span contains the angle.

Tests: arcs of a hand-built `SpaceNode` tree: depth-1 spans sum to 2π and
are proportional; children lie inside the parent span; tiny children are
dropped; maxDepth respected; packages have no children arcs; colorIndex
inherited; `hit` at 12, 3 and 9 o'clock points and in the hole; `userFacing`
cases (Data prefix, Data root, other paths, a path that only starts with
"/System/Volumes/DataX"); `DiskBreakdown.make` sums to total, clamps
scanned > used, and with purgeable 0; `DiskTarget.scanRoot` with an injected
`fileExists`.

Acceptance: build; `swift test --filter DiskAnalyzerTests` passes.

### WP5 Hero visuals and shared components — budget 520 — needs WP0

Files (new, `Sources/UltraMacCore/Cleaner/UI/Design/`): `CleanerStyle.swift`
(tints, CleanerStyle, DiskPalette, CleanerLinks), `HeroOrb.swift`,
`ScanRing.swift` (+ `AreaBackdrop`), `AreaComponents.swift` (AreaHeader,
AreaCard + its ButtonStyle, SelectionBar, ScanningState),
`TriStateCheckbox.swift`.

Implement §1.5, §1.6, §1.7 and §2.9 exactly. `AreaCard` appearance
animation uses `@State private var shown = false` set in `.onAppear`, with
the delay `0.06 * Double(index)`. `DiskPalette.color(_:depth:scheme:)` mixes
toward white (light) or black (dark) by `0.18 * Double(depth - 1)`.
Add a `#Preview` for `HeroOrb` (all kinds in a row at 64 and 168),
`AreaCard`, and `AreaHeader`, so a human can check them in Xcode.

Acceptance: build; the only `.font(.system(size:` in the Cleaner is in
`HeroOrb.swift`; every `TimelineView` has `paused:` tied to Reduce Motion;
every `.blur`/material checks Reduce Transparency; no `.drawingGroup()`.

### WP6 Service wiring and uninstall sheet — budget 540 — needs WP1, WP2, WP3, WP4

Files: new `Sources/UltraMacCore/Cleaner/UI/Pages/UninstallSheet.swift`,
edit `Sources/UltraMacCore/Cleaner/Service/CleanerService.swift`,
edit `Sources/UltraMacCore/Cleaner/Model/CleanerModel.swift` (settings
fields + decoder + `CleanerSection` doc comment only), edit
`Sources/UltraMacCore/Cleaner/CleanerModule.swift`, new
`Tests/UltraMacCoreTests/CleanerCheckupTests.swift`.

`UninstallSheet(service:app:)` (internal `struct UninstallSheet: View`):
move the plan / tick / confirm / remove / undo logic from
`CleanerAppsView.appDetail` and its helpers into a sheet (640×520): header
with app icon 48, name, bundle id; list of plan items with `CleanerItemRow`
checkboxes (preselected = `plan.preselected`); footer selection text +
"Cancel" (`.cancelAction`) + "Uninstall…" (`.defaultAction`, same
`Confirm.destructive` text as today); after removal a `CleanerReportBanner`
with Undo, and "Done". Do not delete `CleanerAppsView.swift` (WP12 does).

Implement §2.7. `runCheckup()`: `checkupStarted = Date()`;
`scanJunk(force: true)`; `scanFiles(force: true)`; set both pending flags and
`loadApps(force: true)`; `refreshPerformance()`. `checkupInput` fills from
current state (`findings` and `likelyAdware` from `protectionFindings`;
`tasks` = `performance.tasks.count`; `updates` from `updates.available`).
Do not change any existing method body except adding the pending-flag lines
to `applyApps` and `cancel()`.

Tests (fake home in `TempTree`, `FolderTrasher`, suite defaults, explicit
`appRoots` pointing at a temp folder with one fake `.app`, `ProtectionStore`
built with temp `startupRoots`/`policyPlists`, a fixed
`proxies: { ProxySettings() }`, a fake `SignatureReading`; `UpdatesStore`
with a fake transport; `PerformanceStore` with temp startup roots): old
settings JSON without the new keys decodes with `ignoredPaths` kept and
`checkUpdatesOnline == true`; `runCheckup` reaches `.finished` (poll with
a 20 s timeout) and `checkupProgress == 1`; a junk file in the fake caches
shows in `checkupSummary` cleanup; `ignoreFinding` hides a finding from
`protectionFindings` and the summary; `scanProtection` with stale apps loads
apps first then scans; `setGroup` sets every category of a group and
`groupSelection` reports `.some` after unticking one; existing
`CleanerServiceTests` still pass unchanged.

Acceptance: build; `swift test --filter "CleanerCheckupTests|CleanerServiceTests|CleanerIntegrationTests"` passes.

### WP7 Checkup page — budget 380 — needs WP5, WP6

File: new `Sources/UltraMacCore/Cleaner/UI/Pages/CheckupView.swift`
(`struct CheckupView: View { let model: LauncherModel; let service:
CleanerService }`).

Implement the Checkup screen of §1.3 with the three states, the card grid,
the clean-areas line, the safe-junk `SelectionBar` with
`CleanerReviewSheet`, the banners, toolbar "Run Checkup"/"Run Again" (⌘R)
and "Stop" (⌘.), and the finish announcement (`onChange(of:
service.checkupPhase.isDone)`). Card action sets
`model.sidebarSelection = .cleaner(result.area.page)`. The FDA banner's
button opens `SettingsLinks.fullDiskAccess`.

Acceptance: build; uses only WP5 components for art; no hard-coded colors
other than via tints; `#Preview` not required.

### WP8 Cleanup and Clutter pages — budget 560 — needs WP5, WP6

Files: new `Sources/UltraMacCore/Cleaner/UI/Pages/CleanupView.swift`, new
`Sources/UltraMacCore/Cleaner/UI/Pages/ClutterView.swift`.

Implement both screens of §1.3. Cleanup: groups via `JunkGroup.allCases`
filtered to those with a non-empty category; tri-state via
`TriStateCheckbox(state: service.groupSelection(group), …)`; the "Also
checked" line lists empty categories' titles; "Empty Trash Items…" uses
`Confirm.destructive("Remove \(n) items from the Trash permanently?", "You
can’t undo this.", action: "Remove")` then `service.remove(trashItems,
mode: .permanent, dryRun: false)` (same as the current Overview).
`.task { if service.junkPhase == .idle { service.scanJunk() } }`; Clutter
likewise with `scanFiles()`. Search filters item rows only (groups with no
matching items hide while searching). Sort menu for large/old: Size
(default), Name, Last Opened.

Acceptance: build; no "Nothing found" rows; empty categories never render a
row; all removal goes through `CleanerReviewSheet` or the permanent Trash
confirm.

### WP9 Protection and Performance pages — budget 560 — needs WP5, WP6

Files: new `Sources/UltraMacCore/Cleaner/UI/Pages/ProtectionView.swift`,
new `Sources/UltraMacCore/Cleaner/UI/Pages/PerformanceView.swift`.

Implement both screens of §1.3. Protection: `.task { if
service.protection.phase == .idle { service.scanProtection() } }`; "Move to
Trash…" builds the `.orphan` item of §2.6 then shows `CleanerReviewSheet`
(title "Review Login Program"); "Uninstall…" finds the `InstalledApp` by
`appBundleID` in `service.apps` and shows `UninstallSheet(service: service,
app: app)` (from WP6). Performance: `.task` runs
`service.refreshPerformance()` once if idle, then loops
`await service.performance.refreshProcesses()` every 3 s until cancelled;
Swift Charts donut; `Table` of processes; actions per `MaintenanceAction`
(`.openPage(p)` sets `model.sidebarSelection = .cleaner(p)`;
`.showProcesses` scrolls to the processes box with `ScrollViewReader`).
Both views take `let model: LauncherModel; let service: CleanerService`.

Acceptance: build; header note text present verbatim; no copy from the
forbidden list (§0 rule 5) — run `grep -rniE "virus|infected|free ram|speed
up|boost|threat" Sources/UltraMacCore/Cleaner` → no hits.

### WP10 Applications page and settings rows — budget 450 — needs WP5, WP6

Files: new `Sources/UltraMacCore/Cleaner/UI/Pages/ApplicationsView.swift`,
edit `Sources/UltraMacCore/Cleaner/UI/CleanerSettingsSections.swift`.

ApplicationsView implements §1.3 and opens `UninstallSheet` (WP6):
`.task { if service.appsPhase == .idle { service.loadApps() };
if service.updates.phase == .idle { service.checkUpdates() } }`.
Settings rows per §1.3 Settings.

Acceptance: build; uninstalling still asks `Confirm.destructive` first;
update buttons only open the App Store or launch the app; no download or
install code exists.

### WP11 Disk Analyzer page — budget 600 — needs WP4, WP5, WP6

Files: new `Sources/UltraMacCore/Cleaner/UI/Pages/DiskAnalyzerView.swift`
(page, list, toolbar, basket, review), new
`Sources/UltraMacCore/Cleaner/UI/Pages/DiskMapCanvas.swift` (sunburst and
treemap drawing in a `Canvas`, hover, click, accessibility children; treemap
reuses `TreemapLayout.squarify`), new
`Sources/UltraMacCore/Cleaner/UI/Pages/DiskCapacityBar.swift`.

Implement §1.3 Disk Analyzer. Port the keyboard handling, breadcrumb trail,
`canOpen`, Quick Look and reveal helpers from `SpaceMapView.swift` (copy and
adapt; do not edit or delete that file). Sunburst drawing: for each arc a
`Path` with `addArc` for outer and inner radius (`holeRadius + (depth - 1) *
ringWidth` to `+ ringWidth`), 1-pt `Color(nsColor: .windowBackgroundColor)`
separator stroke; angles converted from the §2.6 convention (subtract π/2).
Basket: `@State var basket: Set<String>` of node ids;
`Review and Remove…` builds items as in §2.6 then shows
`CleanerReviewSheet(title: "Review Files", items:)`; after the sheet closes
with removals, rescan the current target.

Acceptance: build; protected / non-home items cannot enter the basket;
Reduce Motion gives opacity-only transitions; VoiceOver children exist for
the map.

### WP12 Integration and verification — budget 250 — needs all

Files: edit `Sources/UltraMacCore/Cleaner/UI/CleanerFeatureView.swift`
(route: checkup → `CheckupView`, cleanup → `CleanupView`, protection →
`ProtectionView`, performance → `PerformanceView`, applications →
`ApplicationsView`, clutter → `ClutterView`, diskAnalyzer →
`DiskAnalyzerView`, settings unchanged); edit `Sources/UltraMacCore/UI/MainView.swift`
(sidebar badges: Cleanup `CleanerFormat.bytes(service.junkTotalBytes)` when
`junkPhase.isDone` and > 0; Protection `protectionFindings.count` when > 0;
Performance `performance.tasks.count` when > 0; Applications
`updates.available.count` when > 0; badges read `CleanerService.shared` only
when the Cleaner section is visible); delete
`Sources/UltraMacCore/Cleaner/UI/CleanerOverviewView.swift`,
`CleanerFilesView.swift`, `CleanerSystemView.swift`, `CleanerAppsView.swift`,
`SpaceMapView.swift` (move any still-used private helper into the new file
that needs it); edit `docs/INTERFACE.md` (replace the Cleaner row with:
sidebar section with eight pages ⌘1–⌘8; Checkup runs one scan across five
areas and shows a card per area with findings; area pages: hero header,
grouped native lists, selection bar with Review; Protection is labelled not
an antivirus; Disk Analyzer sunburst/treemap with hidden and purgeable
space; motion and accessibility rules of §1.6–1.7); edit `TODO.md` (add the
§4 human checks as unchecked items under a "Cleaner redesign" heading).

Verification (all must pass, paste the output summary in the report):

1. `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build` —
   no errors, no new warnings in Cleaner files.
2. `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` —
   every suite passes, including the old Cleaner suites and the new
   `CheckupSummaryTests`, `ProtectionTests`, `PerformanceTests`,
   `AppUpdateTests`, `DiskAnalyzerTests`, `CleanerCheckupTests`,
   `SidebarSelectionTests`.
3. `grep -rn "removeItem\|trashItem\|moveItem" Sources/UltraMacCore/Cleaner` →
   only `Safety/DeletionEngine.swift` and `Safety/Trashers.swift`.
4. `grep -rn "Process()\|forceTerminate\|kill(\|launchctl\|NSAppleScript" Sources/UltraMacCore/Cleaner` → no hits.
5. `git diff --stat -- Sources/UltraMacCore/Cleaner/Safety` → empty.
6. `grep -rniE "virus|infected|free ram|speed up|boost" Sources/UltraMacCore/Cleaner` → no hits.
7. `grep -rn "font(.system(size" Sources/UltraMacCore/Cleaner` → only `HeroOrb.swift`.
8. `grep -rn "homeDirectoryForCurrentUser\|UserDefaults.standard\|SystemTrasher()\|URLSession.shared" Tests/UltraMacCoreTests/{CheckupSummary,Protection,Performance,AppUpdate,DiskAnalyzer,CleanerCheckup}Tests.swift` → no hits.
9. `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer scripts/build.sh dev`
   → `build/UltraMac-Dev.app` is produced; then `open build/UltraMac-Dev.app`
   to hand over for the human checks.

Acceptance: all nine pass; the report lists any deviation.

---

## 4. Human checks on screen (not automatable; added to TODO.md)

1. Sidebar: Cleaner section with eight rows; ⌘1–⌘8 switch; section
   collapses and remembers; badges appear only after a scan; All Features →
   Open on Cleaner lands on Checkup with the row highlighted.
2. Checkup: idle hero looks polished in Light and Dark Mode and with a
   different accent color; Run Checkup animates the ring and orb; areas tick
   off; cards appear staggered; only areas with findings get a card; the
   clean-areas line reads naturally; clicking a card opens its page; VoiceOver
   hears the finish announcement.
3. Cleanup: grouped rows, no "Nothing found" tiles; the group checkbox shows a
   dash when partly selected and VoiceOver says "mixed"; Review → Dry Run →
   Move to Trash → Undo works; Empty Trash Items asks first.
4. Protection: on a clean Mac shows "All Clear" with the not-an-antivirus
   note and the XProtect version; with a test plist placed in
   `~/Library/LaunchAgents` that points to `/tmp/x` it shows "Worth a Look",
   Move to Trash… works and Undo puts it back.
5. Performance: numbers match Activity Monitor roughly (CPU, memory); Quit…
   asks first and the app quits politely; links open the right System
   Settings panes; nothing claims to free memory.
6. Applications: at least one Sparkle app shows a correct status; an App
   Store app's "Update" opens its App Store page; turning off "Check for app
   updates online" makes everything "Unknown" with the reason; Uninstall…
   sheet works end to end on a throwaway app.
7. Clutter: duplicates, similar images and large files are collapsible;
   "Select All but Newest" works; the last copy is never removable.
8. Disk Analyzer: Home and Macintosh HD scans; sunburst and treemap both
   draw; hover, drill in/out, breadcrumb, ⌘[; protected items are locked;
   capacity bar shows Scanned / Hidden / Purgeable / Free and totals match
   Finder's Get Info within a few GB; Review and Remove… removes and the map
   rescans.
9. Accessibility pass: Reduce Motion (no tilt, no drift, opacity-only
   transitions), Reduce Transparency (no blur/glass, solid cards), Increase
   Contrast (orb rims and card borders visible), VoiceOver through every
   page, Full Keyboard Access reaches every button.
10. Performance of the UI itself: with the Cleaner idle, Ultra Mac uses ~0 %
    CPU in Activity Monitor (no idle animation).

---

## 5. Out of scope (decided)

- Real-time protection, signature databases, quarantine/removal of system
  files, anything needing admin rights or a helper.
- Disabling launch agents in place (no `launchctl`); only user agents can be
  moved to the Trash, effective after logout.
- Downloading or installing app updates; Homebrew `brew outdated` (needs a
  shell) — such apps show "Unknown".
- Safari and Firefox extension checks (Safari extensions live in app
  bundles and are managed in Safari Settings; noted in the Browser
  Extensions section footer: "Safari and Firefox extensions are not
  checked.").
- Blender or any baked artwork (§1.5).
