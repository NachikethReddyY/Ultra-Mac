import Foundation

/// Shared services a catalog factory may use. Each field is optional so
/// callers that need only one service can leave the rest out.
@MainActor
public struct ModuleEnvironment {
    /// For modules that hide the system cursor (Poke).
    public var cursorHider: CursorHiding?
    /// The one Hyper Key service, shared by the Hyper Key module.
    public var hyperKey: HyperKeyService?
    /// The clipboard history store. When nil, the clipboard module opens the
    /// default store in Application Support on start.
    public var clipboard: ClipboardStore?

    public init(
        cursorHider: CursorHiding? = nil,
        hyperKey: HyperKeyService? = nil,
        clipboard: ClipboardStore? = nil
    ) {
        self.cursorHider = cursorHider
        self.hyperKey = hyperKey
        self.clipboard = clipboard
    }
}

/// A feature available to install in the hub.
///
/// The catalog is compiled in; there are no downloads. `factory` builds a
/// fresh module instance from the shared services in `ModuleEnvironment`.
@MainActor
public struct ModuleCatalogEntry {
    public let id: String
    public let name: String
    public let symbol: String
    public let summary: String
    public let category: ModuleCategory
    /// Whether a freshly installed feature starts enabled. Mirrors the
    /// `FunModule.enabledByDefault` of the module the factory produces.
    public let enabledByDefault: Bool
    /// Builds a fresh `FunModule`.
    public let factory: (ModuleEnvironment) -> any FunModule

    public init(
        id: String,
        name: String,
        symbol: String,
        summary: String,
        category: ModuleCategory = .fun,
        enabledByDefault: Bool = false,
        factory: @escaping (ModuleEnvironment) -> any FunModule
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.summary = summary
        self.category = category
        self.enabledByDefault = enabledByDefault
        self.factory = factory
    }

    /// Builds a fresh module instance. Pass only the services the module uses.
    public func makeModule(
        cursorHider: CursorHiding? = nil,
        hyperKey: HyperKeyService? = nil,
        clipboard: ClipboardStore? = nil
    ) -> any FunModule {
        factory(ModuleEnvironment(cursorHider: cursorHider, hyperKey: hyperKey, clipboard: clipboard))
    }
}

/// The compiled-in list of every feature the hub can install.
@MainActor
public enum ModuleCatalog {
    public static let pokeID = "poke"
    public static let hyperID = "hyper"
    public static let clipboardID = "clipboard"
    public static let emojiID = "emoji"
    public static let writingID = "writing"

    public static let poke = ModuleCatalogEntry(
        id: pokeID,
        name: "Poke",
        symbol: "hand.point.up.left.fill",
        summary: "Poke the screen with a gloved hand. Needs Accessibility for Presentation Mode.",
        category: .pointer,
        enabledByDefault: true,
        factory: { environment in
            if let cursorHider = environment.cursorHider {
                PokeModule(cursorHider: cursorHider)
            } else {
                PokeModule()
            }
        }
    )

    public static let hyper = ModuleCatalogEntry(
        id: hyperID,
        name: "Hyper Key",
        symbol: "keyboard",
        summary: "Turn one key into ⌃⌥⇧⌘ for shortcuts",
        category: .keyboard,
        enabledByDefault: false,
        factory: { environment in
            // Without a shared service (tests, previews) the module gets a
            // detached one that is never allowed to apply anything.
            let service = environment.hyperKey ?? HyperKeyService(
                claim: { combo, _ in HotkeyToken(combo: combo) },
                release: { _ in },
                isAllowed: false
            )
            return HyperKeyModule(service: service)
        }
    )

    public static let clipboard = ModuleCatalogEntry(
        id: clipboardID,
        name: "Clipboard History",
        symbol: "doc.on.clipboard",
        summary: "Remembers copied text, rich text, images and files. Preview, search and paste them back, or as plain text.",
        category: .fun,
        enabledByDefault: true,
        factory: { environment in
            ClipboardModule(store: environment.clipboard)
        }
    )

    public static let emoji = ModuleCatalogEntry(
        id: emojiID,
        name: "Emoji & Symbols",
        symbol: "face.smiling",
        summary: "Search emoji and symbols by name and paste them into any app. Apple Intelligence suggests one when nothing matches. GIFs come from KLIPY with your own free key.",
        category: .keyboard,
        enabledByDefault: false,
        factory: { _ in EmojiModule() }
    )

    public static let writing = ModuleCatalogEntry(
        id: writingID,
        name: "Spelling & Grammar",
        symbol: "textformat.abc.dottedunderline",
        summary: WritingModule.summaryText,
        category: .keyboard,
        enabledByDefault: false,
        factory: { _ in WritingModule() }
    )

    public static let screenshotID = "screenshot"

    public static let screenshot = ModuleCatalogEntry(
        id: screenshotID,
        name: "Screenshots",
        symbol: "camera.viewfinder",
        summary: "Capture regions, windows, full screens or scrolling areas. Annotate, style with backgrounds and frames, and copy text or QR codes.",
        category: .fun,
        enabledByDefault: true,
        factory: { environment in
            ScreenshotModule(history: environment.clipboard)
        }
    )

    public static let optimiserID = "optimiser"

    public static let optimiser = ModuleCatalogEntry(
        id: optimiserID,
        name: "Optimiser",
        symbol: "arrow.down.right.and.arrow.up.left.circle",
        summary: "Shrinks, converts and cleans images that land in folders you choose, optimises whole folders of images, PDFs, videos and documents on demand, and shows what it saved.",
        category: .files,
        enabledByDefault: true,
        factory: { _ in OptimiserModule() }
    )

    public static let cleanerID = CleanerModule.moduleID

    public static let cleaner = ModuleCatalogEntry(
        id: cleanerID,
        name: "Cleaner",
        symbol: "bubbles.and.sparkles",
        summary: CleanerModule.summaryText,
        category: .files,
        enabledByDefault: false,
        factory: { _ in CleanerModule() }
    )

    public static let wallpaperID = "wallpaper"

    public static let wallpaper = ModuleCatalogEntry(
        id: wallpaperID,
        name: "Wallpaper",
        symbol: "photo.on.rectangle.angled",
        summary: "Browse and rotate wallpapers, import images, and span displays.",
        factory: { _ in WallpaperModule() }
    )

    public static let lidFoldID = "lid-fold"

    public static let lidFold = ModuleCatalogEntry(
        id: lidFoldID,
        name: "Lid Fold",
        symbol: "laptopcomputer",
        summary: "Fold the built-in screen as you close or open your MacBook.",
        factory: { _ in LidFoldModule() }
    )

    public static let dictationID = "dictation"

    public static let dictation = ModuleCatalogEntry(
        id: dictationID,
        name: "Dictation",
        symbol: "mic.fill",
        summary: "Hold a key and talk. Local speech recognition and on-device cleanup type polished text into any app.",
        category: .voice,
        factory: { _ in DictationModule() }
    )

    public static let islandID = "island"

    public static let island = ModuleCatalogEntry(
        id: islandID,
        name: "Dynamic Island",
        symbol: "capsule.tophalf.filled",
        summary: "Turns the notch into a live island: music, volume and brightness, a file shelf, calendar and timers.",
        category: .fun,
        factory: { _ in IslandModule() }
    )

    /// Every available feature. IDs are unique.
    public static var all: [ModuleCatalogEntry] { [dictation, poke, hyper, clipboard, emoji, writing, screenshot, optimiser, cleaner, wallpaper, lidFold, island] }

    /// The catalog entry with `id`, if any.
    public static func entry(id: String) -> ModuleCatalogEntry? {
        all.first { $0.id == id }
    }

    /// Catalog entries whose name or summary contains `query`, grouped by
    /// category in `ModuleCategory` order. Matching ignores case and
    /// surrounding whitespace; an empty query matches everything. Empty
    /// groups are left out.
    public static func grouped(matching query: String) -> [(ModuleCategory, [ModuleCatalogEntry])] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matches = all.filter { entry in
            needle.isEmpty
                || entry.name.lowercased().contains(needle)
                || entry.summary.lowercased().contains(needle)
        }
        return ModuleCategory.allCases.compactMap { category in
            let entries = matches.filter { $0.category == category }
            return entries.isEmpty ? nil : (category, entries)
        }
    }
}
