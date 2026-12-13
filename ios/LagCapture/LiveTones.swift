import AVFoundation

/// Separate voices let a Press Outcome sound at the same time as a rhythm cue.
final class LiveTones {
    enum Cue { case press, release, success, error }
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
                try AVAudioSession.sharedInstance().setCategory(.ambient)
                try engine.start()
            } catch { return }
        }
        node.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !node.isPlaying { try? node.playAudio() }
    }

    func stop() {
        guide.stop()
        feedback.stop()
        engine.stop()
    }
}
