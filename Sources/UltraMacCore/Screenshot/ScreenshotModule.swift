import AppKit
import Carbon
import CoreGraphics
import SwiftUI

/// Screenshots: region, window, full screen, scrolling capture and color
/// picking. Every capture is copied and kept in the searchable library with the
/// text read from it. Saving to the screenshot folder is a setting (off by default).
///
/// Shortcuts use Control+Option+Shift so they stay clear of the system's
/// Command+Shift shortcuts and of the Hyper Key combination.
@MainActor
public final class ScreenshotModule: FunModule {
    public static let moduleID = "screenshot"

    public let id = ScreenshotModule.moduleID
    public let name = "Screenshots"
    public let symbol = "camera.viewfinder"
    public let summary = "Capture regions, windows, full screens or scrolling areas, with annotation, text recognition and color picking."
    public let category: ModuleCategory = .fun
    public let enabledByDefault = true

    private static let modifiers = UInt32(controlKey | optionKey | shiftKey)

    public var actions: [FunAction] {
        [
            action("screenshot.region", "Capture Region", keyCode: 21) { [weak self] _ in
                self?.startOverlay(.region, purpose: .capture)
            },
            FunAction(
                id: "screenshot.text",
                title: "Capture Text",
                symbol: "text.viewfinder",
                defaultShortcut: KeyCombo(keyCode: 17, modifiers: Self.modifiers)
            ) { [weak self] _ in
                self?.startOverlay(.region, purpose: .text)
            },
            action("screenshot.fullscreen", "Capture Full Screen", keyCode: 20) { [weak self] _ in
                self?.captureFullScreen()
            },
            action("screenshot.window", "Capture Window", keyCode: 23) { [weak self] _ in
                self?.startWindowCapture()
            },
            action("screenshot.color", "Pick Color", keyCode: 22) { [weak self] _ in
                self?.startOverlay(.color, purpose: .color)
            },
            action("screenshot.scroll", "Capture Scrolling Area", keyCode: 26) { [weak self] _ in
                self?.startOverlay(.region, purpose: .scroll)
            },
            action("screenshot.cutout", "Capture Cut-Out", keyCode: 28) { [weak self] _ in
                self?.startOverlay(.region, purpose: .cutOut)
            },
            FunAction(
                id: "screenshot.search",
                title: "Search Screenshots",
                symbol: "text.magnifyingglass",
                defaultShortcut: KeyCombo(keyCode: 3, modifiers: Self.modifiers)
            ) { [weak self] _ in
                self?.showSearch()
            },
            FunAction(
                id: "screenshot.style",
                title: "Style Screenshots…",
                symbol: "paintpalette"
            ) { [weak self] _ in
                self?.styleChosenFiles()
            },
            FunAction(
                id: "screenshot.line",
                title: "Show or Hide Clothesline",
                symbol: "party.popper",
                defaultShortcut: KeyCombo(keyCode: 9, modifiers: UInt32(controlKey | optionKey))
            ) { [weak self] _ in
                self?.line.toggle()
            },
        ]
    }

    /// The clothesline: captures hang on it as they are taken.
    private let line = ClotheslineController()

    private let history: ClipboardStore?
    private let pins = PinnedShotController()
    private let editor = CaptureEditorController()
    /// Saved screenshot styles, shared by the settings, the style editor and new captures.
    private let styles = StyleStore()
    private let styleEditor = StyleEditorController()
    private var overlay: SelectionOverlay?
    private let toast = ShotToast()
    private let search = ScreenshotSearchController()
    /// Every capture with its text. Nil only when its database could not be opened.
    private lazy var library: ScreenshotLibrary? = {
        do {
            return try ScreenshotLibrary.openDefault()
        } catch {
            ScreenshotLog.log.error("library failed to open: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }()

    private enum Purpose {
        case capture
        case scroll
        case cutOut
        case color
        /// Reads the text and codes in the region and copies them. Nothing is saved.
        case text
    }

    private var purpose: Purpose = .capture
    /// The app the user was in when a capture started, used in the file name.
    private var sourceAppName: String?

    /// - Parameter history: when set, each capture also goes into clipboard history.
    public init(history: ClipboardStore? = nil) {
        self.history = history
        line.onOpenInEditor = { [weak self] url in self?.openInEditor(url) }
        line.onCopyText = { [weak self] url in self?.copyTextFromLine(url) }
        line.onStyle = { [weak self] url in self?.styleFiles([url]) }
    }

    public func start(context: ActionContext) {
        line.start()
        // Vision's text models can take many seconds to load cold. Load them now,
        // not on the first Capture Text.
        TextRecognizer.prewarm()
        pruneLibrary()
        // `FUNMAC_BENCHMARK=1` times the pipeline at launch, writes the report, and quits.
        if let mode = ProcessInfo.processInfo.environment["FUNMAC_BENCHMARK"] {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                let gaps = mode == "series" ? ScreenshotBenchmark.seriesGaps : [0, 0, 0]
                _ = await ScreenshotBenchmark.run(gaps: gaps)
                NSApp.terminate(nil)
            }
        }
    }



    public var settingsView: AnyView? {
        AnyView(Group {
            ScreenshotSettingsView(
                styles: styles,
                onEditStyles: { [weak self] in self?.editStyles() },
                onFolderChange: { [weak self] in self?.line.restartWatcher() }
            )
            ClotheslineSettingsView()
        })
    }

    public func stop() {
        overlay = nil
        editor.close()
        styleEditor.close()
        line.stop()
    }

    private func action(
        _ id: String,
        _ title: String,
        keyCode: UInt32,
        run: @escaping @MainActor (ActionContext) -> Void
    ) -> FunAction {
        FunAction(
            id: id,
            title: title,
            symbol: symbol,
            defaultShortcut: KeyCombo(keyCode: keyCode, modifiers: Self.modifiers),
            run: run
        )
    }

    // MARK: flows

    /// A capture is starting. The line comes down, and the on-device model loads
    /// while the user picks what to capture, so it is ready for the title.
    private func warmUpNaming() {
        line.dismissForCapture()
    }

    /// Loads the on-device title model. Runs once the user has picked what to capture, so the model
    /// loads alongside the capture and encode instead of competing with the selection overlay.
    private func prewarmNamingIfEnabled() {
        if ScreenshotSettings.aiNamingEnabled() { LocalSummarizer.prewarm() }
    }

    private func startOverlay(_ mode: SelectionOverlay.Mode, purpose: Purpose) {
        guard overlay == nil, ensurePermission() else { return }
        warmUpNaming()
        self.purpose = purpose
        sourceAppName = NSWorkspace.shared.frontmostApplication?.localizedName
        let overlay = SelectionOverlay(mode: mode) { [weak self] result in
            self?.overlay = nil
            self?.handle(result)
        }
        self.overlay = overlay
        overlay.present()
    }

    private func startWindowCapture() {
        guard ensurePermission() else { return }
        sourceAppName = NSWorkspace.shared.frontmostApplication?.localizedName
        startOverlay(.window(ScreenCapturer.onScreenWindows()), purpose: .capture)
    }

    private func captureFullScreen() {
        guard ensurePermission(), let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        sourceAppName = NSWorkspace.shared.frontmostApplication?.localizedName
        warmUpNaming()
        prewarmNamingIfEnabled()
        capture(.fullScreen, origin: screen.frame) { try await ScreenCapturer.captureFullScreen(screen) }
    }

    private func handle(_ result: SelectionOverlay.Result) {
        if case .cancelled = result { return }
        // Text is read from the screen and nothing is named or saved, so the naming model stays unloaded.
        if purpose != .text { prewarmNamingIfEnabled() }
        switch result {
        case .cancelled:
            return
        case .region(let screen, let rect):
            let global = rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
            switch purpose {
            case .scroll:
                capture(.scroll, origin: global) { try await ScrollCapture.capture(region: rect, on: screen) }
            case .cutOut:
                capture(.cutOut, origin: global) { try await ScreenCapturer.captureRegion(rect, on: screen) }
            case .text:
                // A smaller region is a stray click, not a selection.
                guard rect.width >= 8, rect.height >= 8 else { return }
                captureText { try await ScreenCapturer.captureRegion(rect, on: screen) }
            default:
                capture(.region, origin: global) { try await ScreenCapturer.captureRegion(rect, on: screen) }
            }
        case .window(let window):
            sourceAppName = window.ownerName
            let primary = NSScreen.screens.first?.frame.height ?? 0
            let origin = CaptureGeometry.appKitRect(fromTopLeftGlobal: window.frame, primaryScreenHeight: primary)
            capture(.window, origin: origin) { try await ScreenCapturer.captureWindow(id: window.id) }
        case .color(let screen, let point):
            pickColor(at: point, on: screen)
        }
    }

    /// Runs a capture after the overlay has left the screen, then delivers it.
    /// `origin` is where it was taken, in AppKit screen coordinates, so the card
    /// can fly from there.
    private func capture(_ kind: CaptureKind, origin: CGRect?, _ make: @escaping @MainActor () async throws -> CGImage) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            do {
                var image = try await make()
                if kind == .cutOut {
                    // No subject found: keep the picture as it is rather than losing it.
                    image = (try? BackgroundRemover.cutOut(image)) ?? image
                }
                await deliver(image, kind: kind, origin: origin)
            } catch {
                report(error)
            }
        }
    }

    /// Captures a region, reads its text and codes, and copies them. The picture
    /// is not saved, hung on the line or added to history: the copied text reaches
    /// clipboard history through the pasteboard watcher.
    private func captureText(_ make: @escaping @MainActor () async throws -> CGImage) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            toast.show("Reading text…", style: .working)
            let started = Date()
            do {
                let image = try await make()
                ScreenshotLog.log.info("capture text: \(image.width)x\(image.height) px captured")
                let result = try await TextRecognizer.recognize(in: image)
                let text = OCRText.text(result)
                let seconds = Date().timeIntervalSince(started)
                ScreenshotLog.log.info("capture text: \(result.lines.count) lines, \(result.codes.count) codes in \(seconds, format: .fixed(precision: 2))s")
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    toast.show("No text or code found in that area", style: .failure)
                } else {
                    ScreenshotOutput.copyText(text)
                    toast.show(Self.copiedMessage(result), style: .success)
                    NSSound(named: "Tink")?.play()
                }
            } catch {
                ScreenshotLog.log.error("capture text failed: \(error.localizedDescription, privacy: .public)")
                toast.show("Couldn’t read text: \(error.localizedDescription)", style: .failure, duration: .seconds(4))
            }
        }
    }

    /// "Copied 4 lines", "Copied link from QR code", and so on.
    static func copiedMessage(_ result: OCRResult) -> String {
        let lines = result.lines.count
        if lines == 0, result.codes.count == 1 { return "Copied code: \(result.codes[0].prefix(60))" }
        let lineText = lines == 1 ? "1 line" : "\(lines) lines"
        if result.codes.isEmpty { return "Copied \(lineText)" }
        return "Copied \(lineText) and \(result.codes.count == 1 ? "1 code" : "\(result.codes.count) codes")"
    }

    private func pickColor(at point: CGPoint, on screen: NSScreen) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            do {
                let color = try await ScreenCapturer.color(at: point, on: screen)
                ScreenshotOutput.copyText(color.hex)
                toast.show("Copied \(color.hex)", style: .success)
                NSSound(named: "Tink")?.play()
            } catch {
                report(error)
            }
        }
    }

    /// Copies a capture, keeps it in the library, hangs it on the line, and saves it
    /// to the folder when the user asked for that. Styled first when a style is chosen.
    /// The saved file is written once, already styled, so nothing watching the folder sees two versions.
    private func deliver(_ captured: CGImage, kind: CaptureKind, origin: CGRect?) async {
        // Read before styling, which gives another capture the chance to start.
        let appName = sourceAppName
        let date = Date()
        var image = captured
        var kind = kind
        if let styled = await autoStyled(captured, kind: kind, origin: origin) {
            image = styled.image
            kind = AutoStyle.savingKind(kind, styledWith: styled.style)
        }
        guard let png = ScreenshotOutput.pngData(for: image) else {
            report(ScreenCapturer.CaptureError.pixelReadFailed)
            return
        }
        ScreenshotOutput.copyImage(png: png, image: image)
        ScreenshotLog.log.info("captured \(kind.rawValue, privacy: .public) \(image.width)x\(image.height) px, copied")

        let libraryFile = library.map { _ in
            ScreenshotLibrary.newFileName(date: date, fileExtension: Self.libraryFormat(for: kind).fileExtension)
        }
        let naming = ScreenshotSettings.aiNamingEnabled() && LocalModelStatus.current == .available
        var pendingSave: (url: URL, format: ImageFormat)?
        // Whether a file is being written (library copy, pending save or the
        // save folder), for the island's "Saved"/"Copied" notice.
        var wasSaved = false

        switch ScreenshotSettings.afterCapture() {
        case .copy:
            // Nothing in the save folder. The card hangs the library's copy.
            if let library, let libraryFile {
                line.hangCapture(library.url(for: libraryFile), image: image, from: origin)
                wasSaved = true
            }
            toast.show("Copied", style: .success, duration: .seconds(1.4))
        case .copyAndSave:
            if naming {
                let format = ScreenshotSettings.format(for: kind)
                let pending = ScreenshotSettings.saveFolder()
                    .appendingPathComponent(".UltraMac-pending-\(UUID().uuidString).\(format.fileExtension)")
                // The card hangs at once, from the image in memory. The file is written and named after.
                line.hangCapture(pending, image: image, from: origin)
                pendingSave = (pending, format)
                wasSaved = true
            } else {
                do {
                    let saved = try ScreenshotOutput.saveImage(image, kind: kind, appName: appName)
                    line.hang(saved, from: origin)
                    wasSaved = true
                } catch {
                    ScreenshotLog.log.error("save failed: \(error.localizedDescription, privacy: .public)")
                    toast.show("Copied, but couldn’t save: \(error.localizedDescription)", style: .failure, duration: .seconds(4))
                }
            }
        }
        ScreenshotIsland.announce(image, saved: wasSaved)
        if let history {
            try? ScreenshotOutput.addToHistory(png: png, image: image, store: history)
        }
        if ScreenshotSettings.opensEditor() {
            presentEditor(image: image, kind: kind)
        }
        process(
            image: image, textSource: captured, date: date, appName: appName, kind: kind,
            libraryFile: libraryFile, pendingSave: naming ? pendingSave : nil
        )
    }

    /// Library files are HEIC, a fraction of PNG's size with text still sharp.
    /// A cut-out stays PNG to keep its transparency.
    nonisolated static func libraryFormat(for kind: CaptureKind) -> ImageFormat {
        kind == .cutOut ? .png : .heic
    }

    /// The capture in the automatic style, or nil to deliver it as it is: no style is chosen,
    /// the kind is not styled, or rendering failed.
    private func autoStyled(
        _ image: CGImage, kind: CaptureKind, origin: CGRect?
    ) async -> (image: CGImage, style: ShotStyle)? {
        guard AutoStyle.applies(to: kind), let chosen = styles.autoStyle else { return nil }
        let style = AutoStyle.effectiveStyle(chosen, for: kind)
        let screen = origin.flatMap { rect in
            NSScreen.screens.first { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }
        } ?? NSScreen.main
        let scale = screen?.backingScaleFactor ?? 2
        let wallpaperURL = style.backdrop == .wallpaper ? DesktopWallpaper.url(for: screen) : nil
        let styled = await Task.detached(priority: .userInitiated) {
            ShotComposer.render([image], style: style, wallpaper: DesktopWallpaper.load(wallpaperURL), scale: scale)
        }.value
        return styled.map { ($0, style) }
    }

    // MARK: styling

    /// Asks for image files and opens them together in the style editor.
    private func styleChosenFiles() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        panel.directoryURL = ScreenshotSettings.saveFolder()
        panel.prompt = "Style"
        panel.message = "Choose up to \(StyleEditorController.maxImages) images. Several are combined into one picture."
        guard panel.runModal() == .OK else { return }
        styleFiles(panel.urls)
    }

    private func styleFiles(_ urls: [URL]) {
        guard urls.count <= StyleEditorController.maxImages else {
            showMessage("Choose no more than \(StyleEditorController.maxImages) images at a time.")
            return
        }
        let images = urls.compactMap(StyleCommand.loadImage)
        guard images.count == urls.count else {
            showMessage(urls.count == 1 ? "The image could not be read." : "Some of the images could not be read.")
            return
        }
        styleEditor.show(images: images, store: styles)
    }

    /// Opens the style editor on the latest screenshot, or a drawn sample when there is none.
    private func editStyles() {
        let folder = ScreenshotSettings.saveFolder()
        Task { @MainActor in
            let latest = await Task.detached(priority: .userInitiated) { StyleSample.latestImage(in: folder) }.value
            guard let image = latest ?? StyleSample.placeholder() else { return }
            styleEditor.show(images: [image], store: styles)
        }
    }

    /// Opens the editor on `image`. Its buttons work on the image as it is annotated.
    /// `sourceURL` is the screenshot's file when it came from the line: Done then
    /// saves the marked-up picture back to that file, and the card shows it.
    private func presentEditor(image: CGImage, kind: CaptureKind, sourceURL: URL? = nil) {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        editor.show(image: image, actions: EditorActions(
            copy: { rendered in
                if let data = ScreenshotOutput.pngData(for: rendered) {
                    ScreenshotOutput.copyImage(png: data, image: rendered)
                }
            },
            save: { [weak self] rendered in
                do {
                    let url = try ScreenshotOutput.saveImage(rendered, kind: kind)
                    self?.toast.show("Saved \(url.lastPathComponent)", style: .success)
                } catch {
                    self?.report(error)
                }
            },
            pin: { [pins] rendered in
                pins.pin(rendered, backingScale: scale)
            },
            copyText: { [weak self] rendered in
                self?.copyRecognizedText(from: rendered)
            },
            style: { [weak self] rendered in
                guard let self else { return }
                styleEditor.show(images: [rendered], store: styles)
            },
            close: { [weak self] in
                self?.editor.close()
            },
            done: { [weak self] rendered, changed in
                guard changed, let sourceURL else { return }
                self?.saveEdits(rendered, to: sourceURL)
            }
        ))
    }

    /// Writes the marked-up picture over the file it came from, in the same format.
    private func saveEdits(_ image: CGImage, to url: URL) {
        guard let format = ImageFormat.forExtension(url.pathExtension),
              let data = ImageEncoder.encode(image, as: format) else { return }
        do {
            try data.write(to: url, options: .atomic)
            try ScreenshotOutput.tagAsScreenCapture(url)
            line.refreshed(url)
        } catch {
            report(error)
        }
    }

    /// Opens a screenshot from the line in the editor.
    private func openInEditor(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            report(ScreenCapturer.CaptureError.pixelReadFailed)
            return
        }
        presentEditor(image: image, kind: .region, sourceURL: url)
    }

    /// The slow part of a capture, after it is already on the clipboard: writes the
    /// library file and any pending save, reads the text, asks the on-device model
    /// for a title when naming is on, indexes the capture, and gives a pending save
    /// its real name. `textSource` is the capture before styling, which is what gets read.
    private func process(
        image: CGImage, textSource: CGImage, date: Date, appName: String?, kind: CaptureKind,
        libraryFile: String?, pendingSave: (url: URL, format: ImageFormat)?
    ) {
        let library = library
        Task { @MainActor in
            let started = Date()
            // Encoding a large capture takes a while, so it happens off the main thread.
            let libraryWritten = await Task.detached(priority: .utility) { () -> Bool in
                var ok = true
                if let library, let libraryFile {
                    ok = Self.write(image, as: Self.libraryFormat(for: kind), to: library.url(for: libraryFile))
                }
                if let pendingSave {
                    _ = Self.write(image, as: pendingSave.format, to: pendingSave.url)
                }
                return ok
            }.value
            if let pendingSave { try? ScreenshotOutput.tagAsScreenCapture(pendingSave.url) }

            let result: OCRResult
            do {
                result = try await TextRecognizer.recognize(in: textSource)
            } catch {
                ScreenshotLog.log.error("OCR failed: \(error.localizedDescription, privacy: .public)")
                result = OCRResult(lines: [], codes: [])
            }
            let text = OCRText.readingOrder(result.lines).map(\.text).joined(separator: "\n")
            let wantsTitle = ScreenshotSettings.aiNamingEnabled() && LocalModelStatus.current == .available
            let summary = wantsTitle ? try? await LocalSummarizer.summarize(text) : nil

            if let library, let libraryFile, libraryWritten {
                let shot = LibraryShot(
                    createdAt: date, appName: appName, width: textSource.width, height: textSource.height,
                    fileName: libraryFile, ocrText: text, codes: result.codes.joined(separator: "\n"),
                    summary: summary
                )
                do {
                    try await Task.detached(priority: .utility) { try library.add(shot) }.value
                } catch {
                    ScreenshotLog.log.error("library insert failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            ScreenshotLog.log.info("indexed: \(result.lines.count) lines in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s")

            if let pendingSave {
                rename(pendingSave.url, summary: summary, text: text, date: date, appName: appName, format: pendingSave.format)
            }
        }
    }

    /// Encodes and writes one image, creating its folder. Safe off the main thread.
    nonisolated private static func write(_ image: CGImage, as format: ImageFormat, to url: URL) -> Bool {
        guard let data = ImageEncoder.encode(image, as: format) else {
            ScreenshotLog.log.error("encode failed for \(url.lastPathComponent, privacy: .public)")
            return false
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            ScreenshotLog.log.error("write failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Gives a pending save its real name from the title, and puts the title and
    /// text into its Spotlight description. The card follows the file.
    private func rename(_ pending: URL, summary: String?, text: String, date: Date, appName: String?, format: ImageFormat) {
        let searchable = [summary ?? "", String(text.prefix(600))].joined(separator: "\n")
        let name = ScreenshotNaming.fileName(
            date: date, appName: appName, summary: summary, fileExtension: format.fileExtension
        )
        let final = KeepsakeBox.uniqueDestination(for: name, in: ScreenshotSettings.saveFolder())
        do {
            try FileManager.default.moveItem(at: pending, to: final)
            line.renamed(from: pending, to: final)
            if !searchable.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try? ScreenshotOutput.tagSearchable(final, description: searchable)
            }
            line.log("named: \(final.lastPathComponent)")
        } catch {
            // The file keeps its temporary name, which is still a valid screenshot.
            ScreenshotLog.log.error("rename failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: library

    private func showSearch() {
        guard let library else {
            toast.show("The screenshot library couldn’t be opened", style: .failure, duration: .seconds(4))
            return
        }
        search.show(library: library, actions: LibraryActions(
            copyImage: { [weak self] url in self?.copyImageFile(url) },
            copyText: { [weak self] shot in
                guard let self else { return }
                ScreenshotOutput.copyText(shot.copyableText)
                toast.show("Copied text", style: .success)
            },
            openInEditor: { [weak self] url in self?.openInEditor(url) }
        ))
    }

    private func copyImageFile(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let png = ScreenshotOutput.pngData(for: image) else {
            toast.show("That screenshot couldn’t be read", style: .failure)
            return
        }
        ScreenshotOutput.copyImage(png: png, image: image)
        toast.show("Copied image", style: .success)
    }

    /// Drops captures older than the chosen retention, and entries whose file is gone.
    private func pruneLibrary() {
        let cutoff = ScreenshotSettings.libraryRetention().cutoff()
        Task.detached(priority: .background) { [library] in
            guard let library else { return }
            do {
                let removed = try library.prune(before: cutoff)
                if removed > 0 { ScreenshotLog.log.info("library pruned \(removed) shots") }
            } catch {
                ScreenshotLog.log.error("library prune failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func copyRecognizedText(from image: CGImage) {
        Task { @MainActor in
            do {
                let result = try await TextRecognizer.recognize(in: image)
                let text = OCRText.text(result)
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    toast.show("No text found in the screenshot", style: .failure)
                } else {
                    ScreenshotOutput.copyText(text)
                    toast.show(Self.copiedMessage(result), style: .success)
                }
            } catch {
                report(error)
            }
        }
    }

    /// Copies the text of a screenshot on the line, from its card menu.
    private func copyTextFromLine(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            report(ScreenCapturer.CaptureError.pixelReadFailed)
            return
        }
        copyRecognizedText(from: image)
    }

    // MARK: permission and errors

    private func ensurePermission() -> Bool {
        if ScreenCapturer.hasPermission { return true }
        ScreenCapturer.requestPermission()
        showMessage(
            "Allow Ultra Mac in System Settings → Privacy & Security → Screen Recording, then try again. "
                + "macOS may ask you to restart Ultra Mac after you allow it."
        )
        return false
    }

    private func report(_ error: Error) {
        ScreenshotLog.log.error("\(error.localizedDescription, privacy: .public)")
        toast.show(error.localizedDescription, style: .failure, duration: .seconds(4))
    }

    private func showMessage(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Screenshot"
        alert.informativeText = message
        alert.runModal()
    }
}
