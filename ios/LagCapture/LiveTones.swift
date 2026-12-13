import AVFoundation

/// Separate voices let a Press Outcome sound at the same time as a rhythm cue.
/// After initialization the serial queue owns the engine, nodes and session
/// state. Session activation can block, and Stop must stay ordered with Play.
nonisolated final class LiveTones: @unchecked Sendable {
    enum Cue: Sendable { case press, release, success, error }
    private let queue = DispatchQueue(label: "LagCapture.guide", qos: .userInitiated)
    private let session = AVAudioSession.sharedInstance()
    private var active = false
    private let engine = AVAudioEngine()
    private let guide = AVAudioPlayerNode()
    private let feedback = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    init() {
        for node in [guide, feedback] {
            engine.attach(node)
            try? engine.connectNode(node, to: engine.mainMixerNode, format: format)
        }
    }

    func play(_ cue: Cue) {
        queue.async { self.playNow(cue) }
    }

    func stop() {
        queue.async { self.stopNow() }
    }

    private func playNow(_ cue: Cue) {
        let frequency: Double
        let node: AVAudioPlayerNode
        switch cue {
        case .press:
            frequency = 880
            node = guide
        case .release:
            frequency = 440
            node = guide
        case .success:
            frequency = 1320
            node = feedback
        case .error:
            frequency = 220
            node = feedback
        }
        let count = AVAudioFrameCount(format.sampleRate * (node === guide ? 0.046 : 0.12))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
            let samples = buffer.floatChannelData?[0]
        else { return }
        buffer.frameLength = count
        for index in 0..<Int(count) {
            let phase = Double(index) / format.sampleRate * frequency * 2 * .pi
            let envelope = sin(.pi * Double(index) / Double(count))
            samples[index] = Float(0.25 * sin(phase) * envelope)
        }
        if !engine.isRunning {
            do {
                // Guide cues follow media volume even when the Ring/Silent switch is silent.
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try session.setActive(true)
                active = true
                try engine.start()
            } catch {
                stopNow()
                return
            }
        }
        node.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !node.isPlaying { try? node.playAudio() }
    }

    private func stopNow() {
        guide.stop()
        feedback.stop()
        engine.stop()
        if active {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            active = false
        }
    }
}
