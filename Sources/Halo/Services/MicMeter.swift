import AVFoundation

/// Live input level of the current microphone, only while the user tests it.
@MainActor
final class MicMeter: ObservableObject {
    @Published private(set) var level: Double = 0
    @Published private(set) var isRunning = false
    @Published private(set) var denied = false

    private var engine: AVAudioEngine?

    func toggle() {
        if isRunning { stop() } else { start() }
    }

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            begin()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if granted { self?.begin() } else { self?.denied = true }
                    }
                }
            }
        default:
            denied = true
        }
    }

    func stop() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        isRunning = false
        level = 0
    }

    func restartIfRunning() {
        if isRunning { begin() }
    }

    private func begin() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.makeTap { [weak self] value in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isRunning else { return }
                    // Fast attack, slow release, like a real meter.
                    self.level = max(value, self.level * 0.85)
                }
            }
        })
        do {
            try engine.start()
            self.engine = engine
            isRunning = true
            denied = false
        } catch {
            input.removeTap(onBus: 0)
            isRunning = false
        }
    }

    /// Built outside the main actor: the audio thread calls it.
    nonisolated private static func makeTap(_ report: @escaping @Sendable (Double) -> Void) -> AVAudioNodeTapBlock {
        return { buffer, _ in
            guard let data = buffer.floatChannelData?[0] else { return }
            let n = Int(buffer.frameLength)
            guard n > 0 else { return }
            var sum: Float = 0
            for i in 0..<n { sum += data[i] * data[i] }
            let rms = sqrt(sum / Float(n))
            let db = 20 * log10(max(rms, 0.000_001))
            report(Double(min(max((db + 55) / 50, 0), 1)))
        }
    }
}
