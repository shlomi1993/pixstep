import AVFoundation
import AppKit
import Combine
import ViewerCore

/// Plays one video at a time. The picture is drawn by a layer that `open` hands out.
@MainActor
final class Playback: ObservableObject {
    /// What the user asked for. A video that is still loading counts as playing.
    @Published private(set) var isPlaying = false
    @Published private(set) var time: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var hasSound = false
    @Published private(set) var volume = Preferences.volume
    @Published private(set) var isMuted = Preferences.isMuted

    /// The video is over.
    var onEnd: (() -> Void)?
    /// It stopped early, or never started, although its first frame could be read.
    var onFailure: (() -> Void)?

    /// Only one window makes sound at a time.
    private static weak var active: Playback?
    /// Holding an arrow key passes many videos. Players are created only for the ones the user stops at.
    private static let startDelay: TimeInterval = 0.12

    private(set) var player: AVPlayer?
    private var file: FileID?
    private var pendingStart: DispatchWorkItem?
    private var timeObserver: Any?
    private var observers: Set<AnyCancellable> = []
    private var isSeeking = false
    private var isScrubbing = false

    /// - Parameter attach: Called shortly after with the layer to put over the first frame.
    func open(_ item: ImageItem, _ video: VideoInfo, plays: Bool, attach: @escaping (AVPlayerLayer) -> Void) {
        close()
        file = item.fileID
        duration = video.duration
        hasSound = video.hasSound
        volume = Preferences.volume
        isMuted = Preferences.isMuted
        if plays { play() }
        let start = DispatchWorkItem { [weak self] in
            guard let self else { return }
            attach(self.makePlayer(item.url))
        }
        pendingStart = start
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startDelay, execute: start)
    }

    /// The last frame stays in its layer until the layer is removed.
    func close() {
        pendingStart?.cancel()
        pendingStart = nil
        player?.pause()
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        observers = []
        player = nil
        file = nil
        isPlaying = false
        isSeeking = false
        isScrubbing = false
        time = 0
        duration = 0
        hasSound = false
    }

    /// Whether this is the file being played, even if it was renamed or is still growing.
    func isShowing(_ item: ImageItem) -> Bool { file != nil && file == item.fileID }

    private func makePlayer(_ url: URL) -> AVPlayerLayer {
        let playerItem = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: playerItem)
        self.player = player
        applyVolume()
        let interval = min(max(duration / 300, 1.0 / 30), 0.25)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: interval, preferredTimescale: 600), queue: .main) { [weak self] now in
            MainActor.assumeIsolated { self?.timeChanged(now.seconds) }
        }
        let center = NotificationCenter.default
        center.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: playerItem).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.ended() }.store(in: &observers)
        center.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: playerItem).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.failed() }.store(in: &observers)
        playerItem.publisher(for: \.status).filter { $0 == .failed }.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.failed() }.store(in: &observers)
        // The user may already have moved the slider or pressed pause.
        if time > 0 { startSeek() }
        if isPlaying { player.play() }
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resize
        return layer
    }

    private func timeChanged(_ now: TimeInterval) {
        guard isPlaying, !isSeeking, !isScrubbing, now.isFinite else { return }
        time = min(max(now, 0), duration)
    }

    private func ended() {
        guard isPlaying else { return }
        pause()
        // The last frame can be a little before or after the length that the file states.
        time = duration
        onEnd?()
    }

    private func failed() {
        guard player != nil else { return }
        pause()
        onFailure?()
    }

    // MARK: Commands

    func togglePlaying() { if isPlaying { pause() } else { play() } }

    /// Starts again from the beginning after the end.
    func play() {
        guard duration > 0 else { return }
        if Self.active !== self { Self.active?.pause() }
        Self.active = self
        if time >= duration - 0.05 { seek(to: 0) }
        isPlaying = true
        player?.play()
    }

    func pause() {
        isPlaying = false
        player?.pause()
    }

    func skip(by seconds: TimeInterval) { seek(to: time + seconds) }

    func seek(to seconds: TimeInterval) {
        time = min(max(seconds, 0), duration)
        if !isSeeking { startSeek() }
        if time >= duration, !isScrubbing { ended() }
    }

    /// Follows the slider. The video holds still while the mouse button is down.
    func scrub(to seconds: TimeInterval, isFinished: Bool) {
        isScrubbing = !isFinished
        seek(to: seconds)
        if isFinished, isPlaying { player?.play() } else { player?.pause() }
    }

    /// One seek at a time, always to the newest position. Starting another before the last one is done would show nothing at all.
    private func startSeek() {
        guard let player else { return }
        isSeeking = true
        let target = time
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] _ in
            DispatchQueue.main.async { [weak self, weak player] in
                guard let self, let player, player === self.player else { return }
                if self.time != target { self.startSeek() } else { self.isSeeking = false }
            }
        }
    }

    // MARK: Sound

    func setVolume(_ volume: Double) {
        self.volume = min(max(volume, 0), 1)
        isMuted = false
        Preferences.volume = self.volume
        Preferences.isMuted = false
        applyVolume()
    }

    func toggleMuted() {
        isMuted.toggle()
        Preferences.isMuted = isMuted
        applyVolume()
    }

    private func applyVolume() {
        player?.volume = Float(volume)
        player?.isMuted = isMuted
    }
}
