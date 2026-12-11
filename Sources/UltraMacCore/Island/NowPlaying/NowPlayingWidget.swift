import SwiftUI

/// The Home widget for what is playing: artwork, title and artist, and play and
/// next buttons tinted from the artwork. A click elsewhere opens the player page.
enum NowPlayingWidget {
    static let id = "home.nowPlaying"

    @MainActor
    static func make(service: NowPlayingService, center: IslandCenter) -> IslandWidget {
        IslandWidget(
            id: id, title: "Now Playing", symbol: "music.note", order: 0, size: .wide,
            tabID: IslandTabID.nowPlaying
        ) {
            NowPlayingWidgetView(service: service, center: center)
        }
    }
}

private struct NowPlayingWidgetView: View {
    let service: NowPlayingService
    let center: IslandCenter
    @State private var tint: Color?

    private var accent: Color { tint ?? IslandStyle.pink }
    /// Changes with the song or its artwork, so the tint is found once per track.
    private var tintKey: String {
        let art = service.artwork.map { "\(ObjectIdentifier($0).hashValue)" } ?? "none"
        return "\(service.info?.trackKey ?? "")|\(art)"
    }

    var body: some View {
        Group {
            if service.hasTrack {
                playing
            } else {
                WidgetQuietState(symbol: "music.note", title: "Nothing playing", axis: .horizontal)
            }
        }
        .opensTab(IslandTabID.nowPlaying, in: center)
        .task(id: tintKey) {
            tint = NowPlayingTint.tint(for: service.artwork)?.color
        }
    }

    private var playing: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                NowPlayingArtworkView(service: service, size: 64, cornerRadius: 14)
                VStack(alignment: .leading, spacing: 3) {
                    Text(service.title)
                        .font(IslandStyle.body)
                        .lineLimit(2)
                    if !service.artist.isEmpty {
                        Text(service.artist)
                            .font(IslandStyle.caption)
                            .foregroundStyle(IslandStyle.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                IslandCircleButton(service.isPlaying ? "pause.fill" : "play.fill", label: service.isPlaying ? "Pause" : "Play", size: 34, tint: accent) {
                    service.togglePlayPause()
                }
                IslandCircleButton("forward.fill", label: "Next track", size: 34, tint: accent) {
                    service.next()
                }
                progress
            }
        }
    }

    /// A thin bar through the track, when the player says how long it is.
    @ViewBuilder
    private var progress: some View {
        if service.duration != nil {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let fraction = NowPlayingTimeline.fraction(elapsed: service.elapsed(at: context.date), duration: service.duration) ?? 0
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.16))
                        Capsule().fill(accent).frame(width: max(5, proxy.size.width * fraction))
                    }
                }
                .frame(height: 5)
            }
            .padding(.leading, 4)
        }
    }
}
