import Foundation

/// The instrument of a recording. It changes what the engine expects to hear: a piano note starts with a hammer
/// strike and dies away; a violin note may start softly under the bow and keeps sounding while the bow moves.
public enum Instrument: String, Codable, CaseIterable, Sendable, Identifiable {
    case piano
    case violin

    public var id: String { rawValue }

    /// Notes keep their level until they end (bowed or blown), instead of decaying (struck or plucked).
    var sustains: Bool { self == .violin }

    /// Relative strength of the partials in the expected chroma and pitch profile of a written note.
    var harmonics: [(offset: Int, weight: Float)] {
        switch self {
        case .piano: return [(0, 1), (12, 0.55), (19, 0.35), (24, 0.25), (28, 0.18), (31, 0.12)]
        // a bowed string is rich in upper partials
        case .violin: return [(0, 1), (12, 0.8), (19, 0.6), (24, 0.5), (28, 0.35), (31, 0.3)]
        }
    }

    /// Partials watched when refining an onset time.
    var partials: [(offset: Int, weight: Float)] {
        switch self {
        case .piano: return OnsetRefiner.partials
        case .violin: return [(0, 1), (12, 0.9), (19, 0.7), (24, 0.5)]
        }
    }

    /// Systematic offset (s) added to refined onset times of this instrument.
    var onsetBias: Double {
        switch self {
        case .piano: return Aligner.refineBias
        case .violin: return Aligner.violinRefineBias
        }
    }

    /// How clearly an onset must stand out (peak over median energy rise) before its time is refined.
    var minOnsetStrength: Double {
        switch self {
        case .piano: return 3
        case .violin: return Aligner.violinMinOnsetStrength
        }
    }
}
