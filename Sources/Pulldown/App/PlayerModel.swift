import AVFoundation
import Observation
import PulldownCore

/// Plays the current file. While an edit is shown, playback skips the parts that will go.
@MainActor @Observable
final class PlayerModel {
    private(set) var time = 0.0
    private(set) var isPlaying = false
    /// True once the first picture of the current item is on screen.
    var isReady = false
    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored var kept: [TimeSpan] = []
    @ObservationIgnored private var observer: Any?
    @ObservationIgnored private var status: NSKeyValueObservation?
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var wanted: Double?

    init() {
        player.actionAtItemEnd = .pause
        status = player.observe(\.timeControlStatus) { [weak self] p, _ in
            let playing = p.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = playing }
        }
        // Only fires while playing or seeking, so an idle window stays idle.
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
    }

    func load(_ url: URL?) {
        isReady = false
        time = 0
        wanted = nil
        seeking = false
        player.pause()
        player.replaceCurrentItem(with: url.map { AVPlayerItem(url: $0) })
    }

    private func tick(_ t: Double) {
        guard t.isFinite, !seeking else { return }
        time = t
        guard isPlaying, !kept.isEmpty else { return }
        if let next = kept.first(where: { t < $0.end - 0.02 }) {
            if t < next.start - 0.05 { seek(next.start) }
        } else if let end = kept.last?.end, t < (player.currentItem?.duration.seconds ?? 0) - 0.1 {
            player.pause()
            seek(end)
        }
    }

    func toggle() {
        guard player.currentItem != nil else { return }
        if isPlaying { player.pause(); return }
        let end = kept.last?.end ?? player.currentItem?.duration.seconds ?? 0
        if time >= end - 0.1 { seek(kept.first?.start ?? 0) }
        player.play()
    }

    func pause() { player.pause() }

    /// Follows the pointer without piling up seeks: only the newest wish counts.
    func seek(_ t: Double) {
        time = max(0, t)
        wanted = time
        guard !seeking else { return }
        next()
    }

    private func next() {
        guard let t = wanted, player.currentItem != nil else { seeking = false; return }
        wanted = nil
        seeking = true
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.next() }
        }
    }
}
