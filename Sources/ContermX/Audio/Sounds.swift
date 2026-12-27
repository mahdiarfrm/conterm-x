import AppKit
import AVFoundation

/// The sounds of the app's own actions: short, low and struck, like wood.
/// They are computed once into buffers, so there are no audio files.
///
/// One action makes one sound. Closing a tab also moves the focus and
/// releases a button; everything asked for in the same moment is collected
/// and only the most telling is played.
@MainActor
final class Sounds {
    static let shared = Sounds()

    /// From the least telling to the most.
    enum Effect: Int, CaseIterable, Comparable {
        case click, move, folder, toggle, paneSwitch, tabSwitch
        case close, open, confirm, zoom
        case paneRemove, paneAdd, tabRemove, tabAdd
        case paste, copy, disconnect, connect
        case done, attention, error
        static func < (a: Effect, b: Effect) -> Bool { a.rawValue < b.rawValue }
    }

    nonisolated static let key = "conterm.soundEffects", volumeKey = "conterm.soundVolume"
    /// Until the windows of the last launch are back, what opens is no action
    /// of the user's.
    var isReady = false

    private var allowed: Bool {
        isReady && !AppDelegate.inBackground && NSApp.isActive
            && InstanceState.defaults.object(forKey: Self.key) as? Bool ?? true
    }

    // MARK: Choosing

    private var wanted: Effect?
    private var last: (effect: Effect, at: TimeInterval)?

    static func play(_ effect: Effect) { shared.want(effect) }

    private func want(_ effect: Effect) {
        guard allowed else { return }
        if let wanted { self.wanted = max(wanted, effect); return }
        wanted = effect
        DispatchQueue.main.async { [self] in
            guard let effect = wanted else { return }
            wanted = nil
            let now = ProcessInfo.processInfo.systemUptime
            guard Self.isHeard(effect, at: now, after: last) else { return }
            last = (effect, now)
            sound(effect)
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
    private var buffers: [Effect: [AVAudioPCMBuffer]] = [:]
    private let format = AVAudioFormat(standardFormatWithSampleRate: Tone.rate, channels: 1)!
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

    private func sound(_ effect: Effect) {
        let made = buffers[effect] ?? Tone.variants(of: effect).compactMap(buffer)
        buffers[effect] = made
        guard let buffer = made.randomElement() else { return }
        mixer.outputVolume = Float(InstanceState.defaults.object(forKey: Self.volumeKey) as? Double ?? 1)
        engine.isRunning ? emit(buffer) : start(then: buffer)
    }

    private func buffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
        b.frameLength = b.frameCapacity
        samples.withUnsafeBufferPointer { b.floatChannelData?[0].update(from: $0.baseAddress!, count: samples.count) }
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

/// How a sound is made: struck notes, each a sine with one an octave below
/// for weight and, for the heavier ones, a breath of noise at the start.
struct Tone {
    static let rate = 48_000.0
    var pitch: Double
    /// Seconds until a third of it is left.
    var decay: Double
    var gain: Double
    var body = 0.28
    var noise = 0.0
    var attack = 0.005
    /// When it comes, for a sound of two notes.
    var at = 0.0

    var end: Double { at + max(0.05, decay * 3) }

    static func render(_ notes: [Tone]) -> [Float] {
        let count = Int((notes.map(\.end).max() ?? 0) * rate)
        var mix = [Double](repeating: 0, count: count)
        for n in notes {
            var filtered = 0.0
            for i in Int(n.at * rate)..<min(count, Int(n.end * rate)) {
                let t = Double(i) / rate - n.at
                var s = 0.55 * sin(2 * .pi * n.pitch * t) + n.body * sin(.pi * n.pitch * t)
                if n.noise > 0, t < 0.025 {
                    filtered += (Double.random(in: -1...1) - filtered) * 0.08
                    s += filtered * n.noise * exp(-t / 0.012) * min(1, (0.025 - t) / 0.005)
                }
                let envelope = t < n.attack ? t / n.attack : exp(-(t - n.attack) / n.decay)
                // The decay never reaches zero, and a step at the end clicks.
                mix[i] += s * envelope * n.gain * min(1, max(0, n.at + max(0.05, n.decay * 3) - Double(i) / rate) / 0.006)
            }
        }
        return mix.map { Float(tanh($0 * 2.5)) }
    }

    /// A few of each, slightly apart in pitch, so that repeats don't rattle.
    static func variants(of effect: Sounds.Effect) -> [[Float]] {
        func each(_ pitches: [Double], _ make: (Double) -> [Tone]) -> [[Float]] { pitches.map { render(make($0)) } }
        switch effect {
        case .click: return each([210, 222, 200]) { [Tone(pitch: $0, decay: 0.015, gain: 0.14, noise: 0.08)] }
        case .move: return each([220, 230, 210]) { [Tone(pitch: $0, decay: 0.010, gain: 0.09, body: 0, attack: 0.003)] }
        case .folder: return each([236, 247]) { [Tone(pitch: $0, decay: 0.014, gain: 0.10, body: 0.18)] }
        case .toggle: return each([195, 205, 185]) { [Tone(pitch: $0, decay: 0.018, gain: 0.16, noise: 0.08)] }
        case .paneSwitch: return each([172, 180, 165]) { [Tone(pitch: $0, decay: 0.014, gain: 0.16, body: 0.24)] }
        case .tabSwitch: return each([208, 216, 200]) { [Tone(pitch: $0, decay: 0.012, gain: 0.13, body: 0.20)] }
        case .open: return each([125, 135]) { [Tone(pitch: $0, decay: 0.050, gain: 0.24, body: 0.42, noise: 0.10)] }
        case .close: return each([108, 118]) { [Tone(pitch: $0, decay: 0.050, gain: 0.22, body: 0.42, noise: 0.10)] }
        case .confirm: return each([175, 188]) { [Tone(pitch: $0, decay: 0.045, gain: 0.24, body: 0.38, noise: 0.14)] }
        case .zoom: return each([148, 156]) { [Tone(pitch: $0, decay: 0.034, gain: 0.24, body: 0.40)] }
        case .paneAdd: return each([165, 175, 158]) { [Tone(pitch: $0, decay: 0.026, gain: 0.30)] }
        case .paneRemove: return each([142, 134, 150]) { [Tone(pitch: $0, decay: 0.026, gain: 0.28)] }
        case .tabAdd: return each([200, 212, 192]) { [Tone(pitch: $0, decay: 0.018, gain: 0.24, body: 0.24)] }
        case .tabRemove: return each([180, 168, 192]) { [Tone(pitch: $0, decay: 0.018, gain: 0.22, body: 0.24)] }
        // Pairs: up for what arrives, down for what goes.
        case .copy: return each([262, 270]) { [Tone(pitch: $0, decay: 0.016, gain: 0.15), Tone(pitch: $0 * 1.5, decay: 0.018, gain: 0.13, at: 0.055)] }
        case .paste: return each([262, 270]) { [Tone(pitch: $0 * 1.5, decay: 0.016, gain: 0.12), Tone(pitch: $0, decay: 0.022, gain: 0.18, body: 0.38, at: 0.055)] }
        case .connect: return each([196]) { [Tone(pitch: $0, decay: 0.040, gain: 0.18), Tone(pitch: $0 * 1.5, decay: 0.060, gain: 0.16, at: 0.09)] }
        case .disconnect: return each([196]) { [Tone(pitch: $0, decay: 0.040, gain: 0.18), Tone(pitch: $0 * 2 / 3, decay: 0.060, gain: 0.20, at: 0.09)] }
        case .done: return each([247, 262]) { [Tone(pitch: $0, decay: 0.060, gain: 0.18, body: 0.40), Tone(pitch: $0 * 4 / 3, decay: 0.090, gain: 0.16, at: 0.10)] }
        case .attention: return each([330]) { [Tone(pitch: $0, decay: 0.070, gain: 0.20, body: 0.40, noise: 0.10), Tone(pitch: $0, decay: 0.090, gain: 0.20, body: 0.40, at: 0.16)] }
        case .error: return each([110]) { [Tone(pitch: $0, decay: 0.100, gain: 0.24, body: 0.32, attack: 0.012)] }
        }
    }
}
