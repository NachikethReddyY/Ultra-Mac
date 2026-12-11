import SwiftUI

/// One row of the history: thumbnail, first line, source app and time.
struct ClipboardRowView: View {
    let item: ClipboardItem
    let imageStore: ClipboardImageStore
    let isSelected: Bool
    /// 1…9 shows the Command+digit hint.
    let quickNumber: Int?

    var body: some View {
        HStack(spacing: 8) {
            ClipboardThumbnailView(item: item, imageStore: imageStore)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(ClipboardFormat.title(for: item))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(ClipboardFormat.subtitle(for: item))
                    .font(.subheadline)
                    .foregroundStyle(secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if item.pinned {
                Image(systemName: "pin.fill")
                    .imageScale(.small)
                    .foregroundStyle(secondary)
                    .accessibilityLabel("Pinned")
            }
            if let quickNumber {
                Text("⌘\(quickNumber)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(secondary)
                    .accessibilityLabel("Command \(quickNumber)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .background(
            isSelected ? Color(nsColor: .selectedContentBackgroundColor) : Color.clear,
            in: RoundedRectangle(cornerRadius: Look.Radius.row)
        )
        .contentShape(Rectangle())
    }

    private var secondary: Color {
        isSelected ? Color.white.opacity(0.85) : Color.secondary
    }
}

/// The image itself, the file's icon, or the source app's icon; a symbol for the
/// kind when none of those can be had.
private struct ClipboardThumbnailView: View {
    let item: ClipboardItem
    let imageStore: ClipboardImageStore

    @State private var thumbnail: NSImage?

    var body: some View {
        switch item.payload {
        case .image(let fileName, _, _):
            Group {
                if let image = thumbnail
                    ?? ClipboardImages.cachedThumbnail(fileName: fileName, maxPixels: ClipboardImages.rowPixels) {
                    picture(image)
                } else {
                    symbol
                }
            }
            .task(id: fileName) {
                thumbnail = await ClipboardImages.thumbnail(
                    fileName: fileName, in: imageStore, maxPixels: ClipboardImages.rowPixels
                )
            }
        case .files(let urls):
            if let first = urls.first, FileManager.default.fileExists(atPath: first.path) {
                picture(NSWorkspace.shared.icon(forFile: first.path))
            } else {
                symbol
            }
        case .text, .richText:
            if let icon = ClipboardImages.appIcon(bundleID: item.sourceAppBundleID) {
                picture(icon)
            } else {
                symbol
            }
        }
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Look.Radius.row, style: .continuous))
    }

    private var symbol: some View {
        Image(systemName: symbolName)
            .imageScale(.large)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var symbolName: String {
        switch item.kind {
        case .text: "text.alignleft"
        case .richText: "textformat"
        case .image: "photo"
        case .file: "doc"
        }
    }
}
