import AppKit
import AVFoundation

/// The sounds of the app's own actions: short, and struck rather than played.
/// They are written as notes (`Effect.score`) and computed when first heard, so
/// there are no audio files.
///
/// One action makes one sound. Closing a tab also moves the focus and
/// releases a button; everything asked for in the same moment is collected
/// and only the most telling is played.
@MainActor
final class Sounds {
    static let shared = Sounds()

    nonisolated static let key = "conterm.soundEffects", volumeKey = "conterm.soundVolume"
    /// Until the windows of the last launch are back, what opens is no action
    /// of the user's.
    var isReady = false

    private var allowed: Bool {
        isReady && !AppDelegate.inBackground && NSApp.isActive
            && InstanceState.defaults.object(forKey: Self.key) as? Bool ?? true
    }

    // MARK: Choosing

    private var wanted: (effect: Effect, place: Int)?
    private var last: (effect: Effect, at: TimeInterval)?

    /// `place`: which one it is of a row, where each has a note of its own.
    static func play(_ effect: Effect, at place: Int = 0) { shared.want(effect, place) }

    private func want(_ effect: Effect, _ place: Int) {
        guard allowed else { return }
        if let wanted { if effect > wanted.effect { self.wanted = (effect, place) }; return }
        wanted = (effect, place)
        DispatchQueue.main.async { [self] in
            guard let (effect, place) = wanted else { return }
            wanted = nil
            let now = ProcessInfo.processInfo.systemUptime
            guard Self.isHeard(effect, at: now, after: last) else { return }
            last = (effect, now)
            sound(effect, place)
        }
    }

    /// Lesser sounds just after a greater one belong to the same action. The
    /// same one again is a held key, and stays apart enough to be a rhythm.
    nonisolated static func isHeard(_ effect: Effect, at now: TimeInterval, after last: (effect: Effect, at: TimeInterval)?) -> Bool {
        guard let last else { return true }
        let gap = now - last.at
        return effect == last.effect ? gap > 0.035 : effect > last.effect || gap > 0.14
    }

    // MARK: Playing

    private let engine = AVAudioEngine()
    private let mixer = AVAudioMixerNode()
    /// Several, so that a sound doesn't cut the tail of the one before.
    private let players = (0..<6).map { _ in AVAudioPlayerNode() }
    private var next = 0
    /// By effect, place and one of three, slightly apart so that repeats don't
    /// rattle.
    private var buffers: [[Int]: AVAudioPCMBuffer] = [:]
    private let format = AVAudioFormat(standardFormatWithSampleRate: Score.rate, channels: 2)!
    private var stopping = 0
    private var starting = false
    /// Starting takes some 30 ms and stopping 10, too long for the main thread.
    private let queue = DispatchQueue(label: "conterm.sounds", qos: .userInitiated)

    private init() {
        engine.attach(mixer)
        engine.connect(mixer, to: engine.mainMixerNode, format: format)
        for p in players {
            engine.attach(p)
            engine.connect(p, to: mixer, format: format)
        }
    }

    func sound(_ effect: Effect, _ place: Int) {
        mixer.outputVolume = Float(InstanceState.defaults.object(forKey: Self.volumeKey) as? Double ?? 1)
        let key = [effect.rawValue, max(0, min(place, effect.places - 1)), Int.random(in: 0..<3)]
        if let made = buffers[key] { return play(made) }
        let format = format
        // The longest take some milliseconds, more than the main thread has.
        queue.async {
            nonisolated(unsafe) let made = Self.buffer(effect.score(at: key[1]).render(seed: UInt64(key[2] + 1)), format)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let made else { return }
                    Self.shared.buffers[key] = made
                    Self.shared.play(made)
                }
            }
        }
    }

    private func play(_ buffer: AVAudioPCMBuffer) { engine.isRunning ? emit(buffer) : start(then: buffer) }

    private nonisolated static func buffer(_ sound: (left: [Float], right: [Float]), _ format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.left.count)), let to = b.floatChannelData else { return nil }
        b.frameLength = b.frameCapacity
        for (i, side) in [sound.left, sound.right].enumerated() { side.withUnsafeBufferPointer { to[i].update(from: $0.baseAddress!, count: side.count) } }
        return b
    }

    private func start(then buffer: AVAudioPCMBuffer) {
        guard !starting else { return }
        starting = true
        // Only `queue` touches them while `starting` holds.
        let engine = engine, mixer = mixer, format = format
        nonisolated(unsafe) let buffer = buffer
        queue.async {
            // The output may have changed while the engine was stopped.
            engine.connect(mixer, to: engine.mainMixerNode, format: format)
            var failure: String?
            do { try engine.start() } catch { failure = "\(error)" }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Self.shared.starting = false
                    if let failure { return clog("conterm: no sound: \(failure)") }
                    if Self.shared.engine.isRunning { Self.shared.emit(buffer) }
                }
            }
        }
    }

    private func emit(_ buffer: AVAudioPCMBuffer) {
        let player = players[next]
        next = (next + 1) % players.count
        player.stop()
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        // Just after an audio device came back this raises an exception, which
        // would end the app.
        if let raised = catchingNSException({ player.play() }) { return clog("conterm: no sound: \(raised)") }
        stopLater()
    }

    /// A running engine wakes the CPU a thousand times a second, in silence
    /// too, so it runs only around a sound.
    private func stopLater() {
        stopping += 1
        let mine = stopping
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [self] in
            guard mine == stopping, !starting else { return }
            players.forEach { $0.stop() }
            let engine = engine
            queue.async { engine.stop() }
        }
    }
}
