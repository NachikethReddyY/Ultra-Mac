import AppKit
import SwiftUI

/// Cover art, or the playing app's icon, or a note symbol, in a rounded square.
struct NowPlayingArtworkView: View {
    let service: NowPlayingService
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if let artwork = service.artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else if let icon = service.sourceIcon {
                Image(nsImage: icon).resizable().scaledToFit().padding(size * 0.08)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(width: size, height: size)
        .background(shape.fill(.white.opacity(0.12)))
        .clipShape(shape)
        .accessibilityHidden(true)
    }
}

/// Four small bars that dance while music plays and rest while it is paused.
struct NowPlayingEqualiser: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let service: NowPlayingService

    var body: some View {
        // Read here, not inside the timeline, so a change in playback redraws this view.
        let playing = service.isPlaying && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !playing)) { context in
            let heights = EqualiserBars.heights(at: context.date.timeIntervalSinceReferenceDate, playing: playing)
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<heights.count, id: \.self) { index in
                    Capsule()
                        .fill(.white)
                        .frame(width: 2.5, height: 3 + 11 * heights[index])
                }
            }
            .frame(height: 14)
        }
        .accessibilityHidden(true)
    }
}

/// A capsule for the playing position. Drag to seek; it moves by itself while playing.
struct NowPlayingScrubber: View {
    let service: NowPlayingService
    var tint: Color = IslandStyle.pink
    /// While the pointer is down: the position it points at, 0 to 1.
    @State private var dragFraction: Double?

    var body: some View {
        // Read here, so a new song or a pause redraws; the timeline only moves the clock.
        let info = service.info
        let playing = info?.isPlaying ?? false
        let duration = info?.duration
        TimelineView(.animation(minimumInterval: 0.25, paused: !playing || dragFraction != nil)) { context in
            let played = playedSeconds(info: info, duration: duration, now: context.date)
            VStack(spacing: 5) {
                bar(fraction: NowPlayingTimeline.fraction(elapsed: played, duration: duration), duration: duration)
                HStack {
                    Text(NowPlayingTimeFormat.clock(played))
                    Spacer()
                    if let duration {
                        Text(NowPlayingTimeFormat.remaining(elapsed: played, duration: duration))
                    }
                }
                .font(IslandStyle.caption.monospacedDigit())
                .foregroundStyle(IslandStyle.secondary)
            }
        }
    }

    private func playedSeconds(info: NowPlayingInfo?, duration: TimeInterval?, now: Date) -> TimeInterval {
        if let dragFraction, let duration { return dragFraction * duration }
        return info?.elapsed(at: now) ?? 0
    }

    private func bar(fraction: Double?, duration: TimeInterval?) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(IslandStyle.fill)
                Capsule().fill(tint).frame(width: max(8, width * (fraction ?? 0)))
                    .opacity(fraction == nil ? 0 : 1)
            }
            .frame(height: dragFraction == nil ? 6 : 10)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard duration != nil, width > 0 else { return }
                        dragFraction = min(1, max(0, value.location.x / width))
                    }
                    .onEnded { value in
                        defer { dragFraction = nil }
                        guard let duration, width > 0 else { return }
                        service.seek(to: min(1, max(0, value.location.x / width)) * duration)
                    }
            )
            .animation(.easeOut(duration: 0.12), value: dragFraction == nil)
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(fraction.map { "\(Int($0 * 100)) percent" } ?? "unknown")
        .accessibilityAdjustableAction { direction in
            guard let duration else { return }
            let now = service.elapsed(at: .now)
            switch direction {
            case .increment: service.seek(to: min(duration, now + 10))
            case .decrement: service.seek(to: max(0, now - 10))
            @unknown default: break
            }
        }
    }
}

/// The Now Playing page of the open island.
///
/// Header: the playing app's icon and name left of the camera, an "open app"
/// button right of it. Body: artwork on the left; on the right the title,
/// artist, a seek capsule with times, and the transport row. The scrubber and
/// the play button take their colour from the artwork.
struct NowPlayingTabView: View {
    let service: NowPlayingService
    /// Called after the playing app is brought forward, so the island can close.
    let onActivateSource: () -> Void

    @State private var tint: Color?
    @State private var sourceName = ""

    private var accent: Color { tint ?? IslandStyle.pink }
    /// Changes when the song or its artwork does, so the tint is worked out once per track.
    private var tintKey: String {
        let art = service.artwork.map { "\(ObjectIdentifier($0).hashValue)" } ?? "none"
        return "\(service.info?.trackKey ?? "")|\(art)"
    }

    var body: some View {
        IslandPage {
            header
        } trailing: {
            if service.hasTrack {
                IslandCircleButton("arrow.up.forward.app", label: "Open the playing app", size: 28) { openSource() }
            }
        } content: {
            if service.hasTrack {
                playing
            } else {
                IslandEmptyState(symbol: "music.note", title: "Nothing playing")
            }
        }
        .task(id: tintKey) {
            tint = NowPlayingTint.tint(for: service.artwork)?.color
        }
        .task(id: service.sourceBundleID) {
            sourceName = service.sourceBundleID.map(NowPlayingSourceName.name(for:)) ?? ""
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private var header: some View {
        if service.hasTrack {
            HStack(spacing: 6) {
                if let icon = service.sourceIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                }
                Text(sourceName)
                    .font(IslandStyle.caption)
                    .foregroundStyle(IslandStyle.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var playing: some View {
        HStack(alignment: .center, spacing: 18) {
            Button { openSource() } label: {
                NowPlayingArtworkView(service: service, size: 110, cornerRadius: 14)
            }
            .buttonStyle(.plain)
            .help("Open the playing app")
            .accessibilityLabel("Open the playing app")

            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(service.title)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(IslandStyle.body)
                        .foregroundStyle(IslandStyle.secondary)
                        .lineLimit(1)
                }
                NowPlayingScrubber(service: service, tint: accent)
                controls
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.snappy(duration: 0.3), value: accent)
    }

    private var subtitle: String {
        let parts = [service.artist, service.album].filter { !$0.isEmpty }
        return parts.isEmpty ? " " : parts.joined(separator: " — ")
    }

    private var controls: some View {
        HStack(spacing: 30) {
            Spacer(minLength: 0)
            glyph("backward.fill", label: "Previous") { service.previous() }
            Button { service.togglePlayPause() } label: {
                Image(systemName: service.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(accent.opacity(0.26)))
                    .contentShape(Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(service.isPlaying ? "Pause" : "Play")
            glyph("forward.fill", label: "Next") { service.next() }
            Spacer(minLength: 0)
        }
        .frame(height: 46)
    }

    private func glyph(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func openSource() {
        service.activateSource()
        onActivateSource()
    }
}

/// The display name of the app that owns a bundle identifier.
enum NowPlayingSourceName {
    static func name(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
