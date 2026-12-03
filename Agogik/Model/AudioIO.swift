import Foundation
import Combine
import AVFoundation

/// Records the piano with the system's signal processing switched off (measurement mode),
/// so that loudness differences are not flattened by automatic gain control.
@MainActor
final class Recorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published var isRecording = false
    @Published var level: Float = 0          // 0...1
    @Published var elapsed: TimeInterval = 0
    @Published var permissionDenied = false

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private(set) var fileName: String?

    func requestPermission() async -> Bool {
        let granted = await AVAudioApplication.requestRecordPermission()
        permissionDenied = !granted
        return granted
    }

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try session.setActive(true)
        let name = UUID().uuidString.lowercased() + ".m4a"
        let url = Library.audioDir.appendingPathComponent(name)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128_000,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        let r = try AVAudioRecorder(url: url, settings: settings)
        r.isMeteringEnabled = true
        r.delegate = self
        guard r.record() else { throw AudioDecodeError.unreadable }
        recorder = r
        fileName = name
        isRecording = true
        elapsed = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let r = recorder else { return }
        r.updateMeters()
        let db = r.averagePower(forChannel: 0)
        level = max(0, min(1, (db + 60) / 60))
        elapsed = r.currentTime
    }

    /// Stops and returns the recorded file name.
    func stop() -> String? {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return fileName
    }

    func discard() {
        if let n = stop() { try? FileManager.default.removeItem(at: Library.audioDir.appendingPathComponent(n)) }
        fileName = nil
    }
}

/// Plays a performance and reports the playback time for the chart cursor.
@MainActor
final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playingID: String?
    @Published var time: TimeInterval = 0
    private var player: AVAudioPlayer?
    private var timer: Timer?

    func toggle(id: String, url: URL, from start: TimeInterval = 0) {
        if playingID == id { stop(); return }
        stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.currentTime = start
            p.play()
            player = p
            playingID = id
            timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let p = self.player else { return }
                    self.time = p.currentTime
                }
            }
        } catch {
            stop()
        }
    }

    /// Plays `id` from `start`, seeking if it is already playing (used to hear the same measure in several recordings).
    func play(id: String, url: URL, from start: TimeInterval) {
        if playingID == id, let p = player {
            p.currentTime = max(0, start)
            time = p.currentTime
            if !p.isPlaying { p.play() }
            return
        }
        toggle(id: id, url: url, from: max(0, start))
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        playingID = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}
