import Foundation
import Combine
import AVFoundation
import AgogikCore

enum AudioDecodeError: LocalizedError {
    case unreadable
    var errorDescription: String? { String(localized: "The audio file could not be read.") }
}

/// Decodes audio with AVFoundation and runs the Agogik engine off the main thread.
@MainActor
final class AnalysisService: ObservableObject {
    @Published var progress: Double = 0
    @Published var isRunning = false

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

    func analyze(score: WrittenScore, audioURL: URL, source: CurveSource, performer: String?,
                 options: AgogikCore.AlignmentOptions) async throws -> PerformanceCurve {
        isRunning = true
        progress = 0
        defer { isRunning = false }
        let reporter = ProgressReporter { [weak self] p in
            Task { @MainActor in self?.progress = p }
        }
        return try await Task.detached(priority: .userInitiated) {
            let samples = try AnalysisService.decode(audioURL)
            reporter.report(0.05)
            return try Analyzer.analyze(score, samples: samples, options: options, source: source,
                                        performer: performer, year: nil) { p in reporter.report(0.05 + 0.95 * p) }
        }.value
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
