import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum ScoreError: Error, LocalizedError, Sendable {
    case notMusicXML
    case timewiseNotSupported
    case noNotes
    case compressedNotSupported
    case parse(String)

    public var errorDescription: String? {
        switch self {
        case .notMusicXML: return "The file is not MusicXML."
        case .timewiseNotSupported: return "Timewise MusicXML is not supported."
        case .noNotes: return "The score contains no notes."
        case .compressedNotSupported: return "Compressed MusicXML (.mxl) could not be opened."
        case .parse(let s): return "MusicXML parse error: \(s)"
        }
    }
}

public enum MusicXML {
    /// Parse MusicXML (.musicxml / .xml) or compressed MusicXML (.mxl) data.
    public static func parse(data: Data) throws -> WrittenScore {
        if data.count > 4, data[data.startIndex] == 0x50, data[data.startIndex + 1] == 0x4B {
            let xml = try MXLArchive.rootScore(from: data)
            return try parseXML(xml)
        }
        return try parseXML(data)
    }

    public static func parse(url: URL) throws -> WrittenScore {
        try parse(data: Data(contentsOf: url))
    }

    static func parseXML(_ data: Data) throws -> WrittenScore {
        let delegate = MusicXMLDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        let ok = parser.parse()
        if let e = delegate.fatal { throw e }
        if !ok && delegate.measures.isEmpty {
            throw ScoreError.parse(parser.parserError?.localizedDescription ?? "unknown")
        }
        if !delegate.sawRoot { throw ScoreError.notMusicXML }
        let score = delegate.finish()
        if score.notes.isEmpty { throw ScoreError.noNotes }
        return score
    }
}

private struct PendingNote {
    var isChord = false
    var isGrace = false
    var isRest = false
    var isCue = false
    var step: String?
    var alter: Double = 0
    var octave: Int?
    var duration: Double = 0
    var tieStart = false
    var tieStop = false
    var voice = "1"
    var staff = "1"
    var tremolo = 0
    var trill = false
    var actual = 0
    var normal = 0
}

private final class MusicXMLDelegate: NSObject, XMLParserDelegate {
    var fatal: ScoreError?
    var sawRoot = false

    var title = ""
    var movementTitle = ""
    var composer = ""

    struct MeasureAcc {
        var number = ""
        var implicit = false
        var maxPos = 0.0
        var beats: Int?
        var beatType: Int?
        var forwardRepeat = false
        var backwardRepeat = false
        var repeatTimes = 2
        var endingNumbers: [Int] = []
        var tempo: Double?
    }
    var measures: [MeasureAcc] = []
    var notes: [WrittenNote] = []

    // per part state
    var partIndex = -1
    var measureInPart = -1
    var divisions = 1.0
    var pos = 0.0
    var lastOnset = 0.0
    var openTies: [String: Int] = [:]   // "pitch" -> index in notes

    // element state
    var path: [String] = []
    var text = ""
    var note: PendingNote?
    var inBackup = false, inForward = false
    var moveDuration = 0.0
    var timeBeats: String?, timeType: String?
    var creatorType: String?
    var tremoloType = "single"
    var currentNominal = 4.0

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes a: [String: String] = [:]) {
        path.append(name)
        text = ""
        switch name {
        case "score-partwise": sawRoot = true
        case "score-timewise":
            sawRoot = true
            fatal = .timewiseNotSupported
            parser.abortParsing()
        case "part":
            partIndex += 1
            measureInPart = -1
            divisions = 1
            openTies = [:]
        case "measure":
            measureInPart += 1
            pos = 0
            lastOnset = 0
            if partIndex == 0 || measureInPart >= measures.count {
                if measureInPart >= measures.count { measures.append(MeasureAcc()) }
                measures[measureInPart].number = a["number"] ?? "\(measureInPart + 1)"
                measures[measureInPart].implicit = (a["implicit"] == "yes")
            }
        case "note": note = PendingNote()
        case "chord": note?.isChord = true
        case "grace": note?.isGrace = true
        case "rest": note?.isRest = true
        case "cue": note?.isCue = true
        case "tie":
            if a["type"] == "start" { note?.tieStart = true }
            if a["type"] == "stop" { note?.tieStop = true }
        case "tied":
            if a["type"] == "start" { note?.tieStart = true }
            if a["type"] == "stop" { note?.tieStop = true }
        case "backup": inBackup = true; moveDuration = 0
        case "forward": inForward = true; moveDuration = 0
        case "time": timeBeats = nil; timeType = nil
        case "repeat":
            guard measureInPart >= 0, measureInPart < measures.count else { break }
            if a["direction"] == "forward" { measures[measureInPart].forwardRepeat = true }
            if a["direction"] == "backward" {
                measures[measureInPart].backwardRepeat = true
                if let t = a["times"], let n = Int(t) { measures[measureInPart].repeatTimes = n }
            }
        case "ending":
            guard measureInPart >= 0, measureInPart < measures.count else { break }
            if a["type"] == "start", let num = a["number"] {
                let nums = num.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Int($0) }
                if !nums.isEmpty { measures[measureInPart].endingNumbers = nums }
            } else if a["type"] == "stop" || a["type"] == "discontinue" {
                endingClosed.insert(measureInPart)
            }
        case "sound":
            if let t = a["tempo"], let v = Double(t), v > 0, measureInPart >= 0, measureInPart < measures.count,
               measures[measureInPart].tempo == nil {
                measures[measureInPart].tempo = v
            }
        case "creator": creatorType = a["type"]
        case "tremolo": tremoloType = a["type"] ?? "single"
        case "trill-mark": note?.trill = true
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defer {
            if !path.isEmpty { path.removeLast() }
            text = ""
        }
        let parent = path.count >= 2 ? path[path.count - 2] : ""
        switch name {
        case "work-title": if title.isEmpty { title = t }
        case "movement-title": movementTitle = t
        case "creator":
            if (creatorType == "composer" || creatorType == nil) && composer.isEmpty { composer = t }
        case "divisions":
            if let d = Double(t), d > 0 { divisions = d }
        case "beats" where parent == "time": timeBeats = t
        case "beat-type" where parent == "time": timeType = t
        case "time":
            if let b = timeBeats, let bt = timeType, measureInPart >= 0, measureInPart < measures.count {
                let beats = b.split(separator: "+").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.reduce(0, +)
                if beats > 0, let btv = Int(bt.split(separator: "+").first ?? ""), btv > 0 {
                    measures[measureInPart].beats = beats
                    measures[measureInPart].beatType = btv
                    currentNominal = Double(beats) * 4 / Double(btv)
                }
            }
        case "step": note?.step = t
        case "alter": note?.alter = Double(t) ?? 0
        case "octave": note?.octave = Int(t)
        case "voice": note?.voice = t
        case "tremolo":
            if tremoloType == "single", let v = Int(t), v > 0 { note?.tremolo = min(4, v) }
        case "actual-notes" where parent == "time-modification": note?.actual = Int(t) ?? 0
        case "normal-notes" where parent == "time-modification": note?.normal = Int(t) ?? 0
        case "staff": note?.staff = t
        case "duration":
            let d = (Double(t) ?? 0) / divisions
            if note != nil && parent == "note" { note?.duration = d }
            else if inBackup || inForward { moveDuration = d }
        case "backup":
            // Some exporters write a backup past the start of the measure; ignore such moves.
            if pos - moveDuration >= -1e-6 { pos = max(0, pos - moveDuration) }
            inBackup = false
        case "forward":
            // ...and forwards past the end of the measure. A forward never makes a measure longer.
            if pos + moveDuration <= currentNominal + 1e-6 { pos += moveDuration; updateMax() }
            inForward = false
        case "per-minute" where parent == "metronome":
            // only used if no <sound tempo>; assume quarter beat unit
            if let v = Double(t), v > 0, measureInPart >= 0, measureInPart < measures.count,
               measures[measureInPart].tempo == nil {
                measures[measureInPart].tempo = v
            }
        case "note":
            finishNote()
            note = nil
        default: break
        }
    }

    func updateMax() {
        guard measureInPart >= 0, measureInPart < measures.count else { return }
        if pos > measures[measureInPart].maxPos { measures[measureInPart].maxPos = pos }
    }

    func finishNote() {
        guard let n = note, measureInPart >= 0, measureInPart < measures.count else { return }
        let onset: Double
        if n.isChord {
            onset = lastOnset
        } else {
            onset = pos
            if !n.isGrace {
                lastOnset = pos
                pos += n.duration
                updateMax()
            }
        }
        guard !n.isRest, !n.isCue, let step = n.step, let octave = n.octave else { return }
        let base: [String: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        guard let s = base[step.uppercased()] else { return }
        let pitch = (octave + 1) * 12 + s + Int(n.alter.rounded())
        guard pitch >= 0, pitch < 128 else { return }
        let tieKey = "\(partIndex)-\(pitch)"
        if n.tieStop && !n.isGrace, let idx = openTies[tieKey] {
            notes[idx].duration += n.duration
            if !n.tieStart { openTies[tieKey] = nil }
            return
        }
        if n.tremolo > 0 && !n.isGrace && n.duration > 0 {
            // measured repetition written as tremolo strokes
            var unit = 1.0 / Double(1 << n.tremolo)
            if n.actual > 0 && n.normal > 0 { unit *= Double(n.normal) / Double(n.actual) }
            let count = max(1, min(64, Int((n.duration / unit).rounded())))
            let d = n.duration / Double(count)
            for k in 0..<count {
                notes.append(WrittenNote(measure: measureInPart, onset: onset + Double(k) * d, duration: d,
                                         pitch: pitch, isGrace: false))
            }
            return
        }
        var wn = WrittenNote(measure: measureInPart, onset: onset, duration: n.isGrace ? 0 : n.duration,
                             pitch: pitch, isGrace: n.isGrace)
        wn.trill = n.trill
        notes.append(wn)
        if n.tieStart && !n.isGrace { openTies[tieKey] = notes.count - 1 }
    }

    func finish() -> WrittenScore {
        var out: [WrittenMeasure] = []
        var beats = 4, beatType = 4
        var currentEnding: [Int] = []
        for (i, m) in measures.enumerated() {
            if let b = m.beats, let bt = m.beatType { beats = b; beatType = bt }
            let nominal = Double(beats) * 4.0 / Double(beatType)
            var length = m.maxPos > 1e-6 ? m.maxPos : nominal
            // whole-measure rests or rounding: snap close values to nominal
            if abs(length - nominal) < 1e-3 { length = nominal }
            if length > nominal + 1e-3 && !m.implicit && i > 0 {
                // over-full measure: keep content length (encoding error), never shorter than nominal
                length = max(length, nominal)
            }
            if !m.endingNumbers.isEmpty { currentEnding = m.endingNumbers }
            let endings = currentEnding
            if endingClosed.contains(i) { currentEnding = [] }
            var wm = WrittenMeasure(number: m.number, length: length, nominalLength: nominal,
                                    beats: beats, beatType: beatType)
            wm.forwardRepeat = m.forwardRepeat
            wm.backwardRepeat = m.backwardRepeat
            wm.repeatTimes = m.repeatTimes
            wm.endings = endings
            wm.tempoQPM = m.tempo
            out.append(wm)
        }
        let name = !title.isEmpty ? title : movementTitle
        return WrittenScore(title: name, composer: composer, measures: out, notes: notes)
    }

    var endingClosed: Set<Int> = []
}
