import Foundation
import Combine
import AVFoundation
import AgogikCore

enum AudioDecodeError: LocalizedError {
    case unreadable
    var errorDescription: String? { String(localized: "The audio file could not be read.") }
}

enum CompareError: LocalizedError {
    case noAudio
    var errorDescription: String? { String(localized: "The recording to compare with is not on this device.") }
}

/// Decodes audio with AVFoundation and runs the Agogik engine off the main thread.
@MainActor
final class AnalysisService: ObservableObject {
    @Published var progress: Double = 0
    @Published var isRunning = false

    /// Features of recently used recordings (by file URL), so that comparing several takes with one model
    /// decodes the model once.
    private var featureCache: [URL: AudioFeatures] = [:]
    private var cacheOrder: [URL] = []

    /// Mono float samples at the engine's sample rate.
    nonisolated static func decode(_ url: URL) throws -> [Float] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw AudioDecodeError.unreadable }
        let format = file.processingFormat
        let channels = Int(format.channelCount)
        let total = Int(file.length)
        guard total > 0, channels > 0 else { throw AudioDecodeError.unreadable }
        var mono = [Float](repeating: 0, count: total)
        let chunk: AVAudioFrameCount = 1 << 16
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw AudioDecodeError.unreadable }
        var offset = 0
        while offset < total {
            buffer.frameLength = 0
            do { try file.read(into: buffer, frameCount: min(chunk, AVAudioFrameCount(total - offset))) } catch { break }
            let n = Int(buffer.frameLength)
            if n == 0 { break }
            if let data = buffer.floatChannelData {
                for c in 0..<channels {
                    let p = data[c]
                    for i in 0..<n { mono[offset + i] += p[i] }
                }
                if channels > 1 {
                    let inv = 1 / Float(channels)
                    for i in 0..<n { mono[offset + i] *= inv }
                }
            }
            offset += n
        }
        if offset < total { mono.removeLast(total - offset) }
        return Resampler.resample(mono, from: format.sampleRate, to: AnalysisConfig.sampleRate)
    }

    /// Measures a recording: what the sound alone shows (onsets, pauses, level), and, when the piece has a score,
    /// tempo and dynamics on every beat.
    func measure(audioURL: URL, score: WrittenScore?, source: CurveSource, performer: String?,
                 options: AgogikCore.AlignmentOptions) async throws -> (PerformanceCurve?, RecordingProfile) {
        isRunning = true
        progress = 0
        defer { isRunning = false }
        let reporter = ProgressReporter { [weak self] p in
            Task { @MainActor in self?.progress = p }
        }
        let (features, curve, profile) = try await Task.detached(priority: .userInitiated) { () throws -> (AudioFeatures, PerformanceCurve?, RecordingProfile) in
            let samples = try AnalysisService.decode(audioURL)
            reporter.report(0.05)
            let f = FeatureExtractor.extract(samples: samples) { p in reporter.report(0.05 + 0.8 * p) }
            let profile = Profiler.profile(f)
            guard let w = score else {
                reporter.report(1)
                return (f, nil, profile)
            }
            // a recording that does not match the score is still kept, measured from its sound alone
            guard let a = try? Aligner.align(w, features: f, options: options) else {
                reporter.report(1)
                return (f, nil, profile)
            }
            let curve = Analyzer.makeCurve(a, features: f, gridBeats: w.performanceScore(a.score.repeatMode).beats.count,
                                           source: source, performer: performer, year: nil)
            reporter.report(1)
            return (f, curve, profile)
        }.value
        remember(features, for: audioURL)
        return (curve, profile)
    }

    /// The profile of a recording measured before profiles existed (or a historical recording).
    func profile(audioURL: URL) async throws -> RecordingProfile {
        let f = try await features(audioURL)
        return Profiler.profile(f)
    }

    /// Finds how `take` lines up with `model` from the sound alone.
    func timeMap(take takeURL: URL, takeProfile: RecordingProfile, model modelURL: URL, modelProfile: RecordingProfile,
                 instrument: Instrument) async throws -> TimeMap {
        isRunning = true
        progress = 0.3
        defer { isRunning = false }
        let tf = try await features(takeURL)
        progress = 0.6
        let mf = try await features(modelURL)
        progress = 0.8
        return try await Task.detached(priority: .userInitiated) {
            try RecordingAligner.align(model: mf, modelProfile: modelProfile, take: tf, takeProfile: takeProfile, instrument: instrument)
        }.value
    }

    private func features(_ url: URL) async throws -> AudioFeatures {
        if let f = featureCache[url] { return f }
        let f = try await Task.detached(priority: .userInitiated) { () throws -> AudioFeatures in
            let samples = try AnalysisService.decode(url)
            return FeatureExtractor.extract(samples: samples)
        }.value
        remember(f, for: url)
        return f
    }

    private func remember(_ f: AudioFeatures, for url: URL) {
        featureCache[url] = f
        cacheOrder.removeAll { $0 == url }
        cacheOrder.append(url)
        while cacheOrder.count > 4 { featureCache[cacheOrder.removeFirst()] = nil }
    }
}

/// Throttled, thread-safe progress forwarding.
final class ProgressReporter: @unchecked Sendable {
    private let handler: (Double) -> Void
    private var last = -1.0
    private let lock = NSLock()

    init(_ handler: @escaping (Double) -> Void) { self.handler = handler }

    func report(_ p: Double) {
        lock.lock()
        let send = p - last >= 0.01 || p >= 1
        if send { last = p }
        lock.unlock()
        if send { handler(p) }
    }
}
