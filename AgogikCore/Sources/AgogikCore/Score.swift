import Foundation

/// A note of the written score, positioned in quarter notes from the start of its written measure.
public struct WrittenNote: Codable, Hashable, Sendable {
    public var measure: Int          // index of the written measure
    public var onset: Double         // quarter notes from the start of the measure
    public var duration: Double      // quarter notes (tied continuations merged in)
    public var pitch: Int            // MIDI note number
    public var isGrace: Bool
    public var trill: Bool = false
}

/// A measure as written, before repeats are unfolded.
public struct WrittenMeasure: Codable, Hashable, Sendable {
    public var number: String
    public var length: Double            // actual length in quarter notes
    public var nominalLength: Double     // length implied by the time signature
    public var beats: Int
    public var beatType: Int
    public var forwardRepeat = false
    public var backwardRepeat = false
    public var repeatTimes = 2
    public var endings: [Int] = []       // volta numbers this measure belongs to
    public var tempoQPM: Double?         // first tempo marking in this measure
}

public enum RepeatMode: String, Codable, Sendable, CaseIterable {
    case unfold   // play repeats as written
    case none     // skip repeats, take the last ending
}

/// The written score as parsed from MusicXML.
public struct WrittenScore: Sendable {
    public var title: String
    public var composer: String
    public var measures: [WrittenMeasure]
    public var notes: [WrittenNote]

    public var hasRepeats: Bool {
        measures.contains { $0.backwardRepeat || !$0.endings.isEmpty }
    }

    /// Stable 64-bit FNV-1a fingerprint of the musical content (pitches and positions), hex encoded.
    /// Independent of title, layout and encoding details so that the same edition gives the same key.
    public var fingerprint: String {
        var h: UInt64 = 0xcbf29ce484222325
        func mix(_ v: Int64) {
            var x = UInt64(bitPattern: v)
            for _ in 0..<8 {
                h ^= x & 0xff
                h = h &* 0x100000001b3
                x >>= 8
            }
        }
        for (i, m) in measures.enumerated() {
            mix(Int64(i)); mix(Int64((m.length * 960).rounded()))
            mix(m.backwardRepeat ? 1 : 0); mix(Int64(m.endings.reduce(0) { $0 * 10 + $1 }))
        }
        let sorted = notes.filter { !$0.isGrace }.sorted {
            ($0.measure, $0.onset, $0.pitch) < ($1.measure, $1.onset, $1.pitch)
        }
        for n in sorted {
            mix(Int64(n.measure)); mix(Int64((n.onset * 960).rounded())); mix(Int64(n.pitch))
        }
        return String(format: "%016llx", h)
    }

    /// Order in which written measures are played.
    public func playbackOrder(_ mode: RepeatMode) -> [(measure: Int, pass: Int)] {
        let n = measures.count
        guard n > 0 else { return [] }
        if mode == .none {
            // Skip first endings: keep measures that are in no ending, or in the highest ending of their group.
            var order: [(Int, Int)] = []
            var i = 0
            while i < n {
                let m = measures[i]
                if m.endings.isEmpty { order.append((i, 1)); i += 1; continue }
                // gather the consecutive ending block (all voltas of this group)
                var j = i
                while j < n && !measures[j].endings.isEmpty { j += 1 }
                let maxEnding = (i..<j).map { measures[$0].endings.max() ?? 0 }.max() ?? 0
                for k in i..<j where measures[k].endings.contains(maxEnding) { order.append((k, 1)) }
                i = j
            }
            return order
        }
        var order: [(Int, Int)] = []
        var i = 0
        var repeatStart = 0
        var pass = 1
        var jumped = false
        var guardCount = 0
        while i < n && guardCount < n * 8 {
            guardCount += 1
            let m = measures[i]
            if m.forwardRepeat && !jumped { repeatStart = i; pass = 1 }
            jumped = false
            if !m.endings.isEmpty && !m.endings.contains(pass) {
                i += 1
                continue
            }
            order.append((i, pass))
            if m.backwardRepeat {
                let times = max(2, m.repeatTimes)
                if pass < times {
                    pass += 1
                    i = repeatStart
                    jumped = true
                    continue
                } else {
                    pass = 1
                    repeatStart = i + 1
                }
            } else if !m.endings.isEmpty, let last = m.endings.max(), last >= pass {
                // leaving an ending without a backward repeat: next section starts fresh
                if i + 1 < n && measures[i + 1].endings.isEmpty && pass > 1 {
                    pass = 1
                    repeatStart = i + 1
                }
            }
            i += 1
        }
        return order
    }

    /// Unfold into a performance score.
    public func performanceScore(_ mode: RepeatMode) -> Score {
        let order = playbackOrder(mode)
        var notesByMeasure: [Int: [WrittenNote]] = [:]
        for n in notes { notesByMeasure[n.measure, default: []].append(n) }

        var measuresOut: [ScoreMeasure] = []
        var notesOut: [ScoreNote] = []
        var beatsOut: [ScoreBeat] = []
        var pos = 0.0
        var firstTempo: Double?
        let initialTempo = measures.compactMap { $0.tempoQPM }.first.map { min(400, max(20, $0)) } ?? 100
        var tempo = initialTempo
        for (k, entry) in order.enumerated() {
            let wm = measures[entry.measure]
            if firstTempo == nil, let t = wm.tempoQPM { firstTempo = t }
            if let t = wm.tempoQPM { tempo = min(400, max(20, t)) }
            var sm = ScoreMeasure(index: k, written: entry.measure, number: wm.number, start: pos,
                                  length: wm.length, beats: wm.beats, beatType: wm.beatType, pass: entry.pass)
            sm.tempo = tempo
            measuresOut.append(sm)
            for n in notesByMeasure[entry.measure] ?? [] {
                notesOut.append(ScoreNote(onset: pos + n.onset, duration: n.duration, pitch: n.pitch,
                                          measure: k, isGrace: n.isGrace, trill: n.trill))
            }
            // beat grid
            let compound = wm.beatType >= 8 && wm.beats > 3 && wm.beats % 3 == 0
            let beatLen = (compound ? 3.0 : 1.0) * 4.0 / Double(wm.beatType)
            let count = compound ? wm.beats / 3 : wm.beats
            let isPickup = wm.length < wm.nominalLength - 1e-6 && (k == 0 || entry.measure == 0)
            let offset = isPickup ? wm.nominalLength - wm.length : 0
            for b in 0..<max(count, 1) {
                let rel = Double(b) * beatLen - offset
                if rel < -1e-6 { continue }
                if rel > wm.length - 1e-6 { break }
                beatsOut.append(ScoreBeat(index: beatsOut.count, position: pos + rel,
                                          length: min(beatLen, wm.length - rel), measure: k,
                                          measureNumber: wm.number, beatInMeasure: b + 1, pass: entry.pass))
            }
            pos += wm.length
        }
        notesOut.sort { ($0.onset, $0.pitch) < ($1.onset, $1.pitch) }
        // Correct beat lengths to the distance to the next beat (handles odd measure lengths).
        for i in 0..<beatsOut.count {
            let next = i + 1 < beatsOut.count ? beatsOut[i + 1].position : pos
            beatsOut[i].length = max(1e-6, next - beatsOut[i].position)
        }
        return Score(title: title, composer: composer, notes: notesOut, measures: measuresOut,
                     beats: beatsOut, tempoQPM: firstTempo, length: pos,
                     key: fingerprint + (mode == .unfold && hasRepeats ? "-r" : ""), repeatMode: mode)
    }
}

public struct ScoreNote: Codable, Hashable, Sendable {
    public var onset: Double      // quarter notes from the start of the performance score
    public var duration: Double
    public var pitch: Int
    public var measure: Int       // index into Score.measures
    public var isGrace: Bool
    public var trill: Bool = false
}

public struct ScoreMeasure: Codable, Hashable, Sendable {
    public var index: Int
    public var written: Int
    public var number: String
    public var start: Double
    public var length: Double
    public var beats: Int
    public var beatType: Int
    public var pass: Int
    /// Notated tempo in effect (quarter notes per minute); 100 when the score has none.
    public var tempo: Double = 100
}

public struct ScoreBeat: Codable, Hashable, Sendable {
    public var index: Int
    public var position: Double   // quarter notes
    public var length: Double     // quarter notes to the next beat
    public var measure: Int       // index into Score.measures
    public var measureNumber: String
    public var beatInMeasure: Int // 1-based
    public var pass: Int

    /// Human label such as "12.3" (measure 12, beat 3); repeats get a prime: "12'.3".
    public var label: String {
        "\(measureNumber)\(pass > 1 ? String(repeating: "'", count: pass - 1) : "").\(beatInMeasure)"
    }
}

/// The score in performance order (repeats resolved), on which all measurements are indexed.
public struct Score: Sendable {
    public var title: String
    public var composer: String
    public var notes: [ScoreNote]
    public var measures: [ScoreMeasure]
    public var beats: [ScoreBeat]
    public var tempoQPM: Double?
    public var length: Double
    /// Identifies the beat grid: fingerprint of the edition plus repeat handling.
    public var key: String
    public var repeatMode: RepeatMode

    /// Distinct onset positions (quarters) of sounding, non-grace notes, with their pitches.
    public func onsetGroups() -> [(position: Double, pitches: [Int])] {
        var groups: [(Double, [Int])] = []
        for n in notes where !n.isGrace {
            if let last = groups.last, abs(last.0 - n.onset) < 1e-5 {
                groups[groups.count - 1].1.append(n.pitch)
            } else {
                groups.append((n.onset, [n.pitch]))
            }
        }
        return groups
    }

    /// Subscore restricted to beats in [fromBeat, toBeat] (inclusive), keeping absolute positions.
    public func restricted(fromBeat: Int, toBeat: Int) -> Score {
        guard !beats.isEmpty else { return self }
        let a = max(0, min(fromBeat, beats.count - 1))
        let b = max(a, min(toBeat, beats.count - 1))
        let start = beats[a].position
        let end = b + 1 < beats.count ? beats[b + 1].position : length
        var s = self
        s.notes = notes.filter { $0.onset >= start - 1e-6 && $0.onset < end - 1e-6 }
        s.beats = Array(beats[a...b])
        return s
    }

    /// Nominal time (s) of a score position, following the notated tempo marks.
    public func nominalSeconds(_ q: Double) -> Double {
        var t = 0.0
        for m in measures {
            let spq = 60 / m.tempo
            if q <= m.start + m.length || m.index == measures.count - 1 {
                return t + max(0, q - m.start) * spq
            }
            t += m.length * spq
        }
        return t
    }

    public var startPosition: Double { beats.first?.position ?? 0 }
    public var endPosition: Double {
        guard let last = beats.last else { return length }
        return last.position + last.length
    }
}
