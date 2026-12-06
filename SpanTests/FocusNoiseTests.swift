import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import Span

@MainActor
private final class RecordingNoisePlayer: FocusNoisePlaying {
    var playing: FocusNoise?
    var shouldFail = false

    func play(_ noise: FocusNoise) throws {
        if shouldFail { throw CocoaError(.fileReadUnknown) }
        playing = noise
    }

    func stop() { playing = nil }
}

@MainActor
@Suite("Focus noise", .serialized)
struct FocusNoiseTests {
    private func withModel(_ body: (AppModel, RecordingNoisePlayer, ModelContainer) throws -> Void) throws {
        let container = try TestStore.inMemory()
        let name = "SpanTests.FocusNoise.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: name))
        defer { preferences.removePersistentDomain(forName: name) }
        let player = RecordingNoisePlayer()
        let model = AppModel(container: container, logPreferences: preferences, focusNoisePlayer: player)
        model.idleClock = { 0 }
        defer { model.stop() }
        try body(model, player, container)
    }

    @Test("new blocks default to white noise and can toggle without changing the timer")
    func defaultsAndToggle() throws {
        try withModel { model, player, _ in
            let session = try #require(model.startSession(title: "Write", category: "Work", minutes: 25))
            #expect(model.isFocusNoiseEnabled)
            #expect(player.playing == .white)
            model.toggleFocusNoise()
            #expect(!model.isFocusNoiseEnabled)
            #expect(player.playing == nil)
            #expect(session.status == .active)
            model.toggleFocusNoise()
            #expect(player.playing == .white)
            _ = model.finishSession()
            #expect(player.playing == nil)
        }
    }

    @Test("pink noise can start off, and follows pause, resume, and breaks")
    func pinkLifecycle() throws {
        try withModel { model, player, _ in
            model.startSession(title: "Read", category: "Work", minutes: 25, noise: .pink, noiseEnabled: false)
            #expect(player.playing == nil)
            model.toggleFocusNoise()
            #expect(player.playing == .pink)
            model.pauseSession()
            #expect(player.playing == nil)
            #expect(model.isFocusNoiseEnabled)
            model.resumeSession()
            #expect(player.playing == .pink)
            model.startBreak(minutes: 5)
            #expect(player.playing == nil)
            model.endBreak()
            #expect(player.playing == .pink)
            model.toggleFocusNoise()
            model.pauseSession()
            model.resumeSession()
            #expect(player.playing == nil)
            _ = model.finishSession()
            model.startSession(title: "Next", category: "Work", minutes: 25)
            #expect(model.isFocusNoiseEnabled)
            #expect(player.playing == .white)
        }
    }

    @Test("deletion, automatic finish, and shutdown silence playback")
    func stoppingPaths() throws {
        try withModel { model, player, container in
            let session = try #require(model.startSession(title: "Read", category: "Work", minutes: 25))
            container.mainContext.delete(session)
            try container.mainContext.save()
            #expect(player.playing == nil)
            let next = try #require(model.startSession(title: "Next", category: "Work", minutes: 25))
            model.finishAtPlannedEndIfDue(at: next.startedAt.addingTimeInterval(26 * 60))
            #expect(player.playing == nil)
            model.startSession(title: "Last", category: "Work", minutes: 25)
            #expect(player.playing == .white)
            model.stop()
            #expect(player.playing == nil)
        }
    }

    @Test("audio failure leaves work running and allows a retry")
    func playbackFailure() throws {
        try withModel { model, player, _ in
            player.shouldFail = true
            model.startSession(title: "Read", category: "Work", minutes: 25)
            #expect(model.activeSession?.status == .active)
            #expect(!model.isFocusNoiseEnabled)
            #expect(model.focusNoiseError != nil)
            player.shouldFail = false
            model.toggleFocusNoise()
            #expect(player.playing == .white)
            #expect(model.focusNoiseError == nil)
        }
    }

    @Test("switching sounds updates playback immediately and preserves mute and pause")
    func switchingSounds() throws {
        try withModel { model, player, _ in
            let session = try #require(model.startSession(title: "Read", category: "Work", minutes: 25))
            model.setFocusNoise(.pink)
            #expect(model.focusNoise == .pink)
            #expect(player.playing == .pink)
            #expect(model.activeSession?.id == session.id)
            model.toggleFocusNoise()
            model.setFocusNoise(.white)
            #expect(!model.isFocusNoiseEnabled)
            #expect(player.playing == nil)
            model.toggleFocusNoise()
            #expect(player.playing == .white)
            model.pauseSession()
            model.setFocusNoise(.pink)
            #expect(player.playing == nil)
            model.resumeSession()
            #expect(player.playing == .pink)
        }
    }

    @Test("the playback graph renders audible samples for both sounds without speakers")
    nonisolated func renderAudioGraph() throws {
        for noise in FocusNoise.allCases {
            let engine = FocusNoisePlayer.makeEngine(noise: noise)
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
            try engine.start()
            defer { engine.stop() }
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
            var energy: Float = 0
            for _ in 0..<8 {
                let status = try engine.renderOffline(1024, to: buffer)
                #expect(status == .success)
                let samples = try #require(buffer.floatChannelData)
                for index in 0..<Int(buffer.frameLength) {
                    energy += samples[0][index] * samples[0][index]
                    #expect(samples[0][index].isFinite)
                }
            }
            #expect(energy > 1)
        }
    }

    @Test("pink samples have less high-frequency energy than white samples")
    func generatedAudio() {
        func energy(_ noise: FocusNoise) -> (signal: Double, difference: Double) {
            let generator = FocusNoiseGenerator(noise: noise, seed: 12345)
            var previous: Float = 0
            var signal: Double = 0
            var difference: Double = 0
            for index in 0..<131_072 {
                let sample = generator.nextSample()
                #expect(sample.isFinite && abs(sample) <= 1)
                if index > 1024 {
                    signal += Double(sample * sample)
                    let delta = sample - previous
                    difference += Double(delta * delta)
                }
                previous = sample
            }
            return (signal, difference)
        }
        let white = energy(.white)
        let pink = energy(.pink)
        #expect(white.signal > 0)
        #expect(pink.signal > 0)
        #expect(white.difference / white.signal > 1.8)
        #expect(pink.difference / pink.signal < 0.8)
    }
}
