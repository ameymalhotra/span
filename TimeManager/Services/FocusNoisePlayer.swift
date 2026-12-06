import AVFoundation
import Foundation

enum FocusNoise: String, CaseIterable, Identifiable, Sendable {
    case white, pink

    var id: String { rawValue }
    var title: String { self == .white ? "White noise" : "Pink noise" }
}

@MainActor
protocol FocusNoisePlaying: AnyObject {
    func play(_ noise: FocusNoise) throws
    func stop()
}

/// Generates continuous audio locally. The mixer stays at unity gain, so the
/// Mac's output volume and mute keys control playback without a separate slider.
@MainActor
final class FocusNoisePlayer: FocusNoisePlaying {
    private var engine: AVAudioEngine?
    private var currentNoise: FocusNoise?

    func play(_ noise: FocusNoise) throws {
        if currentNoise == noise, engine?.isRunning == true { return }
        stop()
        // Unit/UI tests must never emit sound on the host machine.
        guard ProcessInfo.processInfo.environment["SPAN_TESTING"] == nil else { return }

        let engine = Self.makeEngine(noise: noise)
        do {
            try engine.start()
            self.engine = engine
            currentNoise = noise
        } catch {
            engine.stop()
            throw error
        }
    }

    /// Also used by the offline render test to exercise the actual audio graph.
    nonisolated static func makeEngine(noise: FocusNoise) -> AVAudioEngine {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let generator = FocusNoiseGenerator(noise: noise)
        let source = AVAudioSourceNode(format: format) { @Sendable _, _, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for frame in 0..<Int(frameCount) {
                let sample = generator.nextSample()
                for buffer in buffers {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = sample
                }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        return engine
    }

    func stop() {
        engine?.stop()
        engine = nil
        currentNoise = nil
    }
}

/// Owned by one audio source and accessed only on its serial render thread.
/// Fixed storage and a small PRNG keep allocation and locking out of rendering.
final class FocusNoiseGenerator: @unchecked Sendable {
    private let noise: FocusNoise
    private var randomState: UInt64
    private var rows = [Float](repeating: 0, count: 16)
    private var rowSum: Float = 0
    private var counter: UInt32 = 0
    private var ramp: Float = 0

    init(noise: FocusNoise, seed: UInt64 = UInt64.random(in: 1...UInt64.max)) {
        self.noise = noise
        randomState = max(1, seed)
        for index in rows.indices {
            rows[index] = white()
            rowSum += rows[index]
        }
    }

    private func white() -> Float {
        randomState ^= randomState << 13
        randomState ^= randomState >> 7
        randomState ^= randomState << 17
        return Float(randomState >> 40) / Float(1 << 23) - 1
    }

    func nextSample() -> Float {
        let sample: Float
        switch noise {
        case .white:
            sample = white() * 0.25
        case .pink:
            // Voss–McCartney: octave-spaced random rows, plus a full-rate row.
            counter &+= 1
            let index = min(counter.trailingZeroBitCount, rows.count - 1)
            rowSum -= rows[index]
            rows[index] = white()
            rowSum += rows[index]
            sample = (rowSum + white()) * 0.06
        }
        ramp = min(1, ramp + 1 / 441)
        return max(-1, min(1, sample)) * ramp
    }
}
