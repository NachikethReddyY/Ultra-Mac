import SwiftUI

/// What the island shows for the optimiser right now.
enum OptimiserIslandState: Equatable {
    case idle
    /// A folder run, or a burst of watched files, with how far it is.
    case working(done: Int, total: Int)
    /// A run ended having saved this many bytes.
    case finished(savedBytes: Int64)
}

/// Follows a burst of files from the watched folders: a run of jobs that starts when the
/// queue gets busy and ends when it empties. Pure, for tests.
struct OptimiserWave: Equatable {
    /// A burst this small is not worth the island's attention (one screenshot, say).
    static let minimumFiles = 3

    /// A burst that has just ended.
    struct Ended: Equatable {
        var files: Int
        var startedAt: Date
        var isWorthShowing: Bool { files >= OptimiserWave.minimumFiles }
    }

    private(set) var total = 0
    private(set) var pending = 0
    private(set) var startedAt: Date?

    var isActive: Bool { total > 0 }
    var done: Int { max(0, total - pending) }
    /// Shown on the island only once the burst is big enough.
    var isWorthShowing: Bool { total >= Self.minimumFiles }

    /// Records how many files wait now. Returns the burst when it has just ended.
    mutating func update(pending now: Int, at date: Date) -> Ended? {
        if now > 0 {
            if startedAt == nil { startedAt = date }
            // Files that arrived while the others ran extend the burst.
            if now > pending { total += now - pending }
            pending = now
            return nil
        }
        defer { self = OptimiserWave() }
        guard total > 0, let startedAt else { return nil }
        return Ended(files: total, startedAt: startedAt)
    }
}

/// Shows the optimiser's folder runs and watched-folder bursts beside the notch:
/// a progress ring with how far it is, then "Saved 120 MB" for a few seconds.
@MainActor
final class OptimiserIsland {
    static let activityID = "optimiser"

    private struct Snapshot: Equatable {
        var islandRunning: Bool
        var stage: OptimiserBatchModel.Stage
        var done: Int
        var total: Int
        var batchSaved: Int64
        var pending: Int
    }

    private let service: OptimiserService
    private let center: IslandCenter
    private var loop: ObservationLoop<Snapshot>?
    private var lastStage: OptimiserBatchModel.Stage = .choosing
    private var wave = OptimiserWave()
    private var lastState: OptimiserIslandState = .idle

    init(service: OptimiserService = .shared, center: IslandCenter = .shared) {
        self.service = service
        self.center = center
        loop = ObservationLoop(
            read: { [service, center] in
                let batch = service.batch
                return Snapshot(
                    islandRunning: center.isRunning,
                    stage: batch.stage,
                    done: batch.progress?.done ?? 0,
                    total: batch.progress?.total ?? batch.files.count,
                    batchSaved: batch.summary.bytesSaved,
                    pending: service.pendingCount
                )
            },
            apply: { [weak self] in self?.apply($0) }
        )
    }

    func stop() {
        loop?.stop()
        loop = nil
        center.end(Self.activityID)
        lastState = .idle
        wave = OptimiserWave()
    }

    private func apply(_ snapshot: Snapshot) {
        let stageBefore = lastStage
        lastStage = snapshot.stage
        // The watched-folder burst is followed even while the island is off, so it is whole when it turns on.
        let ended = wave.update(pending: snapshot.pending, at: Date())
        guard snapshot.islandRunning else {
            if lastState != .idle { center.end(Self.activityID) }
            lastState = .idle
            return
        }

        if snapshot.stage == .running {
            present(.working(done: snapshot.done, total: snapshot.total))
        } else if stageBefore == .running, snapshot.stage == .finished {
            present(.finished(savedBytes: snapshot.batchSaved))
        } else if wave.isActive, wave.isWorthShowing {
            present(.working(done: wave.done, total: wave.total))
        } else if let ended, ended.isWorthShowing {
            let saved = service.recent.prefix { $0.date >= ended.startedAt }.reduce(0) { $0 + $1.bytesSaved }
            present(.finished(savedBytes: saved))
        } else if case .finished = lastState {
            // The notice runs its course on its own.
        } else {
            present(.idle)
        }
    }

    private func present(_ state: OptimiserIslandState) {
        if case .finished = state {} else if state == lastState { return }
        lastState = state
        let id = Self.activityID
        switch state {
        case .idle:
            center.end(id)
        case .working(let done, let total):
            center.post(IslandActivity(
                id: id, kind: .progress,
                leading: OptimiserRing(fraction: IslandBridge.progress(done: done, total: total)),
                trailing: Text(IslandBridge.fraction(done: done, total: total))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
            ))
        case .finished(let saved):
            guard saved > 0 else { center.end(id); lastState = .idle; return }
            center.post(.transient(
                id: id, kind: .notice, seconds: IslandBridge.noticeSeconds,
                leading: { Image(systemName: "arrow.down.right.and.arrow.up.left.circle.fill").font(.system(size: 14)).foregroundStyle(.green) },
                trailing: {
                    Text("Saved \(IslandBridge.bytes(saved))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                }
            ))
        }
    }
}

/// A thin ring that fills clockwise.
private struct OptimiserRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.2), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(0.02, fraction))
                .stroke(Color.green, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
        .accessibilityLabel("Optimising, \(Int(fraction * 100)) percent")
    }
}
