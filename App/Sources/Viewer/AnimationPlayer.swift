import CoreGraphics
import Foundation
import ViewerCore

/// Plays an animated picture. Frames are decoded in the background, one ahead. Stops when released.
@MainActor
final class AnimationPlayer {
    private let show: (CGImage) -> Void
    private let queue = DispatchQueue(label: "Pixstep.animation", qos: .userInteractive)
    private var frames: AnimationFrames?
    private var timer: DispatchWorkItem?

    init(url: URL, show: @escaping (CGImage) -> Void) {
        self.show = show
        queue.async { [weak self] in
            let frames = AnimationFrames(url: url)
            DispatchQueue.main.async { [weak self] in
                guard let self, let frames else { return }
                self.frames = frames
                self.prepare(1, round: 0, showAt: .now() + frames.info.delays[0])
            }
        }
    }

    deinit { timer?.cancel() }

    private func prepare(_ index: Int, round: Int, showAt deadline: DispatchTime) {
        guard let frames else { return }
        let wrapped = index % frames.info.delays.count
        let round = index >= frames.info.delays.count ? round + 1 : round
        // A loop count of 0 means forever.
        if frames.info.loopCount > 0, round >= frames.info.loopCount { return }
        queue.async { [weak self] in
            let image = frames.frame(wrapped)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    if let image { self.show(image) }
                    // Timed from the deadline, not from now, so that small delays do not add up.
                    self.prepare(wrapped + 1, round: round, showAt: max(deadline, .now() - 0.1) + frames.info.delays[wrapped])
                }
                self.timer = work
                DispatchQueue.main.asyncAfter(deadline: deadline, execute: work)
            }
        }
    }
}
