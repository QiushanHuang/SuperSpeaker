import Foundation
import Synchronization

/// Owned by one playback or volume operation. Invalidation is visible to
/// queued work before it sends the next command to the receiver.
final class TVCommandLifetime: Sendable {
    private let cancelled = Atomic(false)
    private let request = Mutex<URLSessionTask?>(nil)

    var isCurrent: Bool { !cancelled.load(ordering: .acquiring) }

    // Only reads are interruptible. An in-flight Play/Set must finish in
    // serialization order, before we check ownership for a subsequent Stop.
    func startRead(_ task: URLSessionTask) throws {
        try request.withLock { current in
            guard isCurrent else {
                task.cancel()
                throw CancellationError()
            }
            current = task
            task.resume()
        }
    }

    func finishRead(_ task: URLSessionTask) {
        request.withLock { current in
            if current === task { current = nil }
        }
    }

    func cancel() {
        cancelled.store(true, ordering: .releasing)
        let pending = request.withLock { current in
            defer { current = nil }
            return current
        }
        pending?.cancel()
    }
}

/// Evaluate on the panel's existing tick, without adding a discovery timer.
struct TVDiscoveryCadence {
    private var last = -Double.infinity
    private var misses = 0

    mutating func shouldCheck(now: TimeInterval, force: Bool, visible: Bool, requested: Bool) -> Bool {
        guard force || visible || requested else { return false }
        let interval = requested ? 6.0 : [15.0, 6, 12, 24, 30][misses]
        guard force || now - last >= interval else { return false }
        last = now
        return true
    }

    mutating func record(found: Bool) {
        misses = found ? 0 : min(misses + 1, 4)
    }
}

struct TVPlaybackHealth {
    enum Status: Equatable {
        case playing, connecting, waitingForAudio, pausedAtReceiver, failed(offline: Bool)
    }

    private var confirmedPlaying = false
    private var disruptedAt: TimeInterval?
    private var networkMisses = 0
    private var lastStableState: Status?

    init(announcedAt: TimeInterval) {
        disruptedAt = announcedAt
    }

    func probeInterval(visible: Bool, producing: Bool, delivering: Bool) -> TimeInterval {
        guard networkMisses == 0, disruptedAt == nil else { return 2 }
        if lastStableState == .pausedAtReceiver { return visible ? 6 : 8 }
        if lastStableState == .waitingForAudio, !producing, !delivering { return 12 }
        if lastStableState == .playing, producing, delivering { return visible ? 6 : 8 }
        return 2
    }

    mutating func observe(now: TimeInterval, transport: String?, producing: Bool, delivering: Bool) -> Status {
        networkMisses = transport == nil ? networkMisses + 1 : 0
        if let transport {
            if transport == "PAUSED_PLAYBACK" {
                // Respect Pause on the TV, even if its player keeps fetching.
                lastStableState = .pausedAtReceiver
            } else if transport == "PLAYING", delivering {
                confirmedPlaying = true
                lastStableState = .playing
            } else if !producing, !delivering, transport != "ERROR_OCCURRED" {
                lastStableState = .waitingForAudio
            } else {
                lastStableState = nil
            }
            if let lastStableState {
                disruptedAt = nil
                return lastStableState
            }
        }
        // A player can keep prefetching after losing control.
        // Download activity alone must not reset a failed transport deadline.
        if disruptedAt == nil { disruptedAt = now }

        if transport == nil {
            if networkMisses >= 3, timedOut(now) { return .failed(offline: !delivering) }
            if lastStableState == .playing, delivering, networkMisses < 3 { return .playing }
            if lastStableState == .pausedAtReceiver, networkMisses < 3 { return .pausedAtReceiver }
        }

        if networkMisses == 0, timedOut(now) { return .failed(offline: false) }
        return .connecting
    }

    private func timedOut(_ now: TimeInterval) -> Bool {
        guard let disruptedAt else { return false }
        return now - disruptedAt >= (confirmedPlaying ? 8 : 20)
    }
}
