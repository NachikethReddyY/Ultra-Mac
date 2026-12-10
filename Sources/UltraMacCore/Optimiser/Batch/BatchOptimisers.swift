import Foundation

/// The optimisers a folder batch uses by default. Each file goes to the first available one that handles its category.
public enum BatchOptimisers {
    public static func standard() -> [any FileOptimiser] {
        let image = ImageFileOptimiser()
        return [image, PDFFileOptimiser(), MediaFileOptimiser(),
                ArchiveFileOptimiser(imageOptimiser: image), TextFileOptimiser()]
    }
}
