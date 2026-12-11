import AppKit
import SwiftUI

/// Settings sections for where captures are saved and how they are taken.
struct ScreenshotSettingsView: View {
    var styles: StyleStore
    var onEditStyles: () -> Void
    var onFolderChange: () -> Void

    @State private var crosshair = ScreenshotSettings.crosshairEnabled()
    @State private var opensEditor = ScreenshotSettings.opensEditor()
    @State private var afterCapture = ScreenshotSettings.afterCapture()
    @State private var retention = ScreenshotSettings.libraryRetention()

    @State private var folder = ScreenshotSettings.saveFolder()
    @State private var aiNaming = ScreenshotSettings.aiNamingEnabled()
    @State private var status = LocalModelStatus.current
    @State private var formats: [CaptureKind: ImageFormat] = Dictionary(uniqueKeysWithValues: CaptureKind.allCases.map {
        ($0, ScreenshotSettings.format(for: $0))
    })

    var body: some View {
        Section("Capturing") {
            Picker(selection: Binding(
                get: { afterCapture },
                set: { afterCapture = $0; ScreenshotSettings.setAfterCapture($0) }
            )) {
                ForEach(AfterCapture.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: {
                Text("After capture")
                Text("Every capture is also kept in the library, searchable by its text.")
            }
            Toggle(isOn: Binding(
                get: { opensEditor },
                set: { opensEditor = $0; ScreenshotSettings.setOpensEditor($0) }
            )) {
                Text("Open the editor after each capture")
                Text("When off, captures hang on the clothesline.")
            }
            Toggle("Show crosshair guides while selecting", isOn: Binding(
                get: { crosshair },
                set: { crosshair = $0; ScreenshotSettings.setCrosshair($0) }
            ))
        }

        Section("Saving") {
            LabeledContent {
                Menu("Change") {
                    Button("Choose Folder…", action: chooseFolder)
                    Button("Use the macOS Screenshot Folder") {
                        ScreenshotSettings.setSaveFolder(nil)
                        folder = ScreenshotSettings.saveFolder()
                        onFolderChange()
                    }
                }
                .fixedSize()
                Button("Show in Finder") { NSWorkspace.shared.open(folder) }
            } label: {
                Text("Save to")
                Text((folder.path as NSString).abbreviatingWithTildeInPath)
            }
            Toggle(isOn: Binding(
                get: { aiNaming },
                set: { aiNaming = $0; ScreenshotSettings.setAINaming($0) }
            )) {
                Text("Name files from their text")
                Text(status == .available
                    ? "Uses the model built into macOS. Nothing leaves this Mac."
                    : status.message)
            }
        }

        Section("Library") {
            Picker(selection: Binding(
                get: { retention },
                set: { retention = $0; ScreenshotSettings.setLibraryRetention($0) }
            )) {
                ForEach(LibraryRetention.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: {
                Text("Keep screenshots for")
                Text("Search them with Control-Option-Shift-F. Older ones are removed at launch.")
            }
            Button("Show Library in Finder") {
                if let url = try? ScreenshotLibrary.defaultDirectory() {
                    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(url)
                }
            }
        }

        Section("Styling") {
            Picker("Style after each capture", selection: Binding(
                get: { styles.autoStyle?.id },
                set: { styles.setAutoStyle($0) }
            )) {
                Text("None").tag(UUID?.none)
                ForEach(styles.styles) { style in
                    Text(style.name).tag(UUID?.some(style.id))
                }
            }
            Button("Edit Styles…", action: onEditStyles)
        }

        Section("Formats") {
            ForEach(CaptureKind.allCases, id: \.self) { kind in
                Picker(kind.title, selection: Binding(
                    get: { formats[kind] ?? .png },
                    set: { newValue in
                        formats[kind] = newValue
                        ScreenshotSettings.setFormat(newValue, for: kind)
                    }
                )) {
                    ForEach(ImageFormat.allCases, id: \.self) { format in
                        Text(format.title).tag(format)
                    }
                }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose where Ultra Mac saves screenshots."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ScreenshotSettings.setSaveFolder(url)
        folder = url
        onFolderChange()
    }
}
