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
    let service: NowPlayingService

    var body: some View {
        // Read here, not inside the timeline, so a change in playback redraws this view.
        let playing = service.isPlaying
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

/// A bar for the playing position. Drag to seek; it moves by itself while playing.
struct NowPlayingScrubber: View {
    let service: NowPlayingService
    /// While the pointer is down: the position it points at, 0 to 1.
    @State private var dragFraction: Double?

    var body: some View {
        // Read here, so a new song or a pause redraws; the timeline only moves the clock.
        let info = service.info
        let playing = info?.isPlaying ?? false
        let duration = info?.duration
        TimelineView(.animation(minimumInterval: 0.25, paused: !playing || dragFraction != nil)) { context in
            let played = playedSeconds(info: info, duration: duration, now: context.date)
            VStack(spacing: 4) {
                bar(fraction: NowPlayingTimeline.fraction(elapsed: played, duration: duration), duration: duration)
                HStack {
                    Text(NowPlayingTimeFormat.clock(played))
                    Spacer()
                    if let duration {
                        Text(NowPlayingTimeFormat.remaining(elapsed: played, duration: duration))
                    }
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.6))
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
                Capsule().fill(.white.opacity(0.22))
                Capsule().fill(.white).frame(width: max(5, width * (fraction ?? 0)))
                    .opacity(fraction == nil ? 0 : 1)
            }
            .frame(height: dragFraction == nil ? 5 : 8)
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
    }
}

/// The Now Playing page of the open island.
struct NowPlayingTabView: View {
    let service: NowPlayingService
    /// Called after the playing app is brought forward, so the island can close.
    let onActivateSource: () -> Void

    var body: some View {
        if service.hasTrack {
            HStack(alignment: .center, spacing: 18) {
                Button {
                    service.activateSource()
                    onActivateSource()
                } label: {
                    NowPlayingArtworkView(service: service, size: 80, cornerRadius: 14)
                }
                .buttonStyle(.plain)
                .help("Open the playing app")
                .accessibilityLabel("Open the playing app")

                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(service.title)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                    NowPlayingScrubber(service: service)
                    controls
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "music.note").font(.title2)
                Text("Nothing playing").font(.callout)
            }
            .foregroundStyle(.white.opacity(0.55))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var subtitle: String {
        let parts = [service.artist, service.album].filter { !$0.isEmpty }
        return parts.isEmpty ? " " : parts.joined(separator: " — ")
    }

    private var controls: some View {
        HStack(spacing: 26) {
            Spacer(minLength: 0)
            control("backward.fill", label: "Previous", size: 16) { service.previous() }
            control(service.isPlaying ? "pause.fill" : "play.fill", label: service.isPlaying ? "Pause" : "Play", size: 24) {
                service.togglePlayPause()
            }
            control("forward.fill", label: "Next", size: 16) { service.next() }
            Spacer(minLength: 0)
        }
        .frame(height: 30)
    }

    private func control(_ symbol: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 34, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel(label)
    }
}
