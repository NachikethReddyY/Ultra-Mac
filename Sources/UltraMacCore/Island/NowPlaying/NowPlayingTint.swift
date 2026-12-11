import AppKit
import SwiftUI

/// Picks the colour the Now Playing page takes from a song's artwork.
///
/// The maths is pure so it can be tested: `vivid` lifts a dull or dark average
/// into something that reads on the island's dark glass, `average` squeezes an
/// image down to one colour.
enum NowPlayingTint {
    /// A colour as red, green and blue between 0 and 1.
    struct RGB: Equatable, Sendable {
        var red: Double
        var green: Double
        var blue: Double

        var color: Color { Color(red: red, green: green, blue: blue) }
    }

    /// The floor for brightness: below this a tint disappears into the black.
    static let minimumBrightness = 0.78

    /// Brightens `rgb` to at least `minimumBrightness` and keeps its hue and
    /// saturation, so a dark red cover gives a bright red and not a pink.
    static func vivid(_ rgb: RGB) -> RGB {
        let (hue, saturation, brightness) = hsb(of: rgb)
        // Near-black has no usable hue: land on a soft light grey.
        let nextBrightness = max(brightness, minimumBrightness)
        // A strongly saturated bright colour can glare; ease it a touch.
        let nextSaturation = min(saturation, 0.92)
        return fromHSB(hue: hue, saturation: nextSaturation, brightness: nextBrightness)
    }

    /// The mean colour of `image`, found by drawing it into a small bitmap.
    /// Transparent pixels are ignored. Returns nil for an empty image.
    static func average(of image: NSImage) -> RGB? {
        var rect = CGRect(origin: .zero, size: image.size)
        guard rect.width > 0, rect.height > 0,
              let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        else { return nil }
        return average(of: cgImage)
    }

    static func average(of image: CGImage, side: Int = 16) -> RGB? {
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        return average(premultipliedRGBA: pixels)
    }

    /// The alpha-weighted mean of premultiplied RGBA bytes.
    static func average(premultipliedRGBA bytes: [UInt8]) -> RGB? {
        var red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0
        var index = 0
        while index + 3 < bytes.count {
            red += Double(bytes[index])
            green += Double(bytes[index + 1])
            blue += Double(bytes[index + 2])
            alpha += Double(bytes[index + 3])
            index += 4
        }
        guard alpha > 0 else { return nil }
        // Premultiplied sums divided by the alpha sum give the true mean colour.
        return RGB(red: red / alpha, green: green / alpha, blue: blue / alpha)
    }

    /// The tint for an artwork: its average, made vivid. Nil when there is none.
    static func tint(for image: NSImage?) -> RGB? {
        guard let image, let mean = average(of: image) else { return nil }
        return vivid(mean)
    }

    // MARK: Colour space

    static func hsb(of rgb: RGB) -> (hue: Double, saturation: Double, brightness: Double) {
        let high = max(rgb.red, rgb.green, rgb.blue)
        let low = min(rgb.red, rgb.green, rgb.blue)
        let delta = high - low
        let saturation = high == 0 ? 0 : delta / high
        var hue = 0.0
        if delta > 0 {
            if high == rgb.red {
                hue = ((rgb.green - rgb.blue) / delta).truncatingRemainder(dividingBy: 6)
            } else if high == rgb.green {
                hue = (rgb.blue - rgb.red) / delta + 2
            } else {
                hue = (rgb.red - rgb.green) / delta + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        return (hue, saturation, high)
    }

    static func fromHSB(hue: Double, saturation: Double, brightness: Double) -> RGB {
        let sector = (hue - hue.rounded(.down)) * 6
        let whole = Int(sector) % 6
        let fraction = sector - Double(Int(sector))
        let p = brightness * (1 - saturation)
        let q = brightness * (1 - saturation * fraction)
        let t = brightness * (1 - saturation * (1 - fraction))
        switch whole {
        case 0: return RGB(red: brightness, green: t, blue: p)
        case 1: return RGB(red: q, green: brightness, blue: p)
        case 2: return RGB(red: p, green: brightness, blue: t)
        case 3: return RGB(red: p, green: q, blue: brightness)
        case 4: return RGB(red: t, green: p, blue: brightness)
        default: return RGB(red: brightness, green: p, blue: q)
        }
    }
}
