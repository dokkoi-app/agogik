import Foundation

/// A sequence of alignment features: 12-d chroma and 12-d onset chroma per frame, flattened.
struct FeatureSequence {
    var chroma: [Float]
    var onset: [Float]
    var pitch: [Float]          // 88 per frame
    var count: Int { chroma.count / 12 }

    init(chroma: [Float], onset: [Float], pitch: [Float]) {
        self.chroma = chroma
        self.onset = onset
        self.pitch = pitch
    }

    init(chromaFrames: ArraySlice<[Float]>, onsetFrames: ArraySlice<[Float]>, pitchFrames: ArraySlice<[Float]>) {
        chroma = chromaFrames.flatMap { $0 }
        onset = onsetFrames.flatMap { $0 }
        pitch = pitchFrames.flatMap { $0 }
    }

    /// Average chroma (renormalised) and max onset over blocks of `factor` frames.
    func coarsened(_ factor: Int) -> FeatureSequence {
        guard factor > 1 else { return self }
        let n = count
        let m = (n + factor - 1) / factor
        var c = [Float](repeating: 0, count: m * 12)
        var o = [Float](repeating: 0, count: m * 12)
        var p = [Float](repeating: 0, count: m * 88)
        for i in 0..<n {
            let b = i / factor
            for k in 0..<12 {
                c[b * 12 + k] += chroma[i * 12 + k]
                o[b * 12 + k] = max(o[b * 12 + k], onset[i * 12 + k])
            }
            for k in 0..<88 { p[b * 88 + k] += pitch[i * 88 + k] }
        }
        for b in 0..<m {
            var s: Float = 0
            for k in 0..<12 { s += c[b * 12 + k] * c[b * 12 + k] }
            let r = s > 1e-12 ? 1 / sqrt(s) : 0
            for k in 0..<12 { c[b * 12 + k] *= r }
            var sp: Float = 0
            for k in 0..<88 { sp += p[b * 88 + k] * p[b * 88 + k] }
            let rp = sp > 1e-12 ? 1 / sqrt(sp) : 0
            for k in 0..<88 { p[b * 88 + k] *= rp }
        }
        return FeatureSequence(chroma: c, onset: o, pitch: p)
    }

    /// Rotate chroma bins by `shift` semitones (for transposed recordings).
    func rotated(_ shift: Int) -> FeatureSequence {
        guard shift % 12 != 0 else { return self }
        var c = chroma, o = onset
        var p = [Float](repeating: 0, count: pitch.count)
        for i in 0..<count {
            for k in 0..<12 {
                let src = ((k - shift) % 12 + 12) % 12
                c[i * 12 + k] = chroma[i * 12 + src]
                o[i * 12 + k] = onset[i * 12 + src]
            }
            for k in 0..<88 where k - shift >= 0 && k - shift < 88 { p[i * 88 + k] = pitch[i * 88 + k - shift] }
        }
        return FeatureSequence(chroma: c, onset: o, pitch: p)
    }
}

enum DTW {
    nonisolated(unsafe) static var onsetWeight: Float = 1.0
    nonisolated(unsafe) static var pitchWeight: Float = 0.5
    /// Cost multiplier for horizontal and vertical steps (1 = classic DTW); > 1 discourages stalls.
    nonisolated(unsafe) static var stallWeight: Float = 1.0

    @inline(__always)
    static func cost(_ a: UnsafePointer<Float>, _ ao: UnsafePointer<Float>, _ ap: UnsafePointer<Float>,
                     _ b: UnsafePointer<Float>, _ bo: UnsafePointer<Float>, _ bp: UnsafePointer<Float>) -> Float {
        var dot: Float = 0, d2: Float = 0
        for k in 0..<12 {
            dot += a[k] * b[k]
            let d = ao[k] - bo[k]
            d2 += d * d
        }
        var c = (1 - dot) + onsetWeight * sqrt(d2)
        if pitchWeight > 0 {
            var pd: Float = 0
            for k in 0..<88 { pd += ap[k] * bp[k] }
            c += pitchWeight * (1 - pd)
        }
        return c
    }

    struct Path {
        var cells: [(Int, Int)]   // (scoreFrame, audioFrame), increasing
        var totalCost: Float
        var meanCost: Float { cells.isEmpty ? 0 : totalCost / Float(cells.count) }

        /// Longest run of steps along one axis only (frames): a stall in the score or a jump through it.
        var longestStall: Int {
            var best = 0, runH = 0, runV = 0
            for k in 1..<max(1, cells.count) {
                let di = cells[k].0 - cells[k - 1].0, dj = cells[k].1 - cells[k - 1].1
                if di == 0 && dj > 0 { runH += 1 } else { runH = 0 }
                if dj == 0 && di > 0 { runV += 1 } else { runV = 0 }
                best = max(best, runH, runV)
            }
            return best
        }

        /// Selection score: mean cost plus a penalty for stalls longer than 4 s (50 frames per second).
        var selectionScore: Float {
            meanCost + 0.01 * Float(max(0, longestStall - 200))
        }
    }

    /// Row ranges for banded DTW: for row i the allowed columns are lo[i]...hi[i].
    struct Band { var lo: [Int]; var hi: [Int] }

    /// DTW of score (rows) against audio (columns) within a band. Path starts at (0, 0).
    /// If `openEnd`, the path may end in any row at the last column; the end row minimising the
    /// length-normalised cost is chosen (rows below `minEndRow` are not allowed).
    static func align(_ s: FeatureSequence, _ a: FeatureSequence, band: Band?, openEnd: Bool, minEndRow: Int = 0,
                      startSlack: Int = 0, endSlack: Int = 0) -> Path {
        let n = s.count, m = a.count
        guard n > 0, m > 0 else { return Path(cells: [], totalCost: .infinity) }
        var lo = band?.lo ?? [Int](repeating: 0, count: n)
        var hi = band?.hi ?? [Int](repeating: m - 1, count: n)
        lo[0] = 0
        for i in 0..<n { lo[i] = max(0, min(lo[i], m - 1)); hi[i] = max(lo[i], min(hi[i], m - 1)) }
        var off = [Int](repeating: 0, count: n + 1)
        for i in 0..<n { off[i + 1] = off[i] + (hi[i] - lo[i] + 1) }
        let total = off[n]
        var D = [Float](repeating: .infinity, count: total)
        var L = [Int32](repeating: 0, count: total)      // path length for normalisation
        var dir = [UInt8](repeating: 0, count: total)    // 1 diag, 2 up, 3 left
        s.chroma.withUnsafeBufferPointer { sc in
        s.onset.withUnsafeBufferPointer { so in
        s.pitch.withUnsafeBufferPointer { spp in
        a.chroma.withUnsafeBufferPointer { ac in
        a.onset.withUnsafeBufferPointer { ao in
        a.pitch.withUnsafeBufferPointer { app in
        D.withUnsafeMutableBufferPointer { dp in
        L.withUnsafeMutableBufferPointer { lp in
        dir.withUnsafeMutableBufferPointer { rp in
            for i in 0..<n {
                let sp = sc.baseAddress! + i * 12, sop = so.baseAddress! + i * 12, spitch = spp.baseAddress! + i * 88
                for j in lo[i]...hi[i] {
                    let c = cost(sp, sop, spitch, ac.baseAddress! + j * 12, ao.baseAddress! + j * 12, app.baseAddress! + j * 88)
                    let idx = off[i] + j - lo[i]
                    if i == 0 && j <= startSlack { dp[idx] = c; lp[idx] = 1; continue }
                    var best = Float.infinity, bl: Int32 = 0, bd: UInt8 = 0
                    let cs = c * stallWeight
                    if i > 0 && j > 0 && j - 1 >= lo[i - 1] && j - 1 <= hi[i - 1] {
                        let k = off[i - 1] + j - 1 - lo[i - 1]
                        if dp[k] + c < best { best = dp[k] + c; bl = lp[k]; bd = 1 }
                    }
                    if i > 0 && j >= lo[i - 1] && j <= hi[i - 1] {
                        let k = off[i - 1] + j - lo[i - 1]
                        if dp[k] + cs < best { best = dp[k] + cs; bl = lp[k]; bd = 2 }
                    }
                    if j > lo[i] {
                        let k = idx - 1
                        if dp[k] + cs < best { best = dp[k] + cs; bl = lp[k]; bd = 3 }
                    }
                    if best.isFinite {
                        dp[idx] = best
                        lp[idx] = bl + 1
                        rp[idx] = bd
                    }
                }
            }
        }}}}}}}}}
        // choose end
        var endRow = n - 1
        if openEnd {
            var bestScore = Float.infinity
            for i in max(0, min(minEndRow, n - 1))..<n where hi[i] == m - 1 {
                let idx = off[i] + (m - 1) - lo[i]
                guard D[idx].isFinite else { continue }
                let sc = D[idx] / Float(L[idx])
                if sc < bestScore { bestScore = sc; endRow = i }
            }
        }
        var i = endRow, j = m - 1
        if !openEnd && endSlack > 0 {
            var bestScore = Float.infinity
            for jj in max(lo[n - 1], m - 1 - endSlack)...hi[n - 1] {
                let idx = off[n - 1] + jj - lo[n - 1]
                guard D[idx].isFinite else { continue }
                let sc = D[idx] / Float(L[idx])
                if sc < bestScore { bestScore = sc; j = jj }
            }
        }
        guard j >= lo[i] && j <= hi[i], D[off[i] + j - lo[i]].isFinite else {
            return Path(cells: [], totalCost: .infinity)
        }
        let totalCost = D[off[i] + j - lo[i]]
        var cells: [(Int, Int)] = []
        cells.reserveCapacity(n + m)
        while true {
            cells.append((i, j))
            let d = dir[off[i] + j - lo[i]]
            if d == 0 { break }
            switch d {
            case 1: i -= 1; j -= 1
            case 2: i -= 1
            case 3: j -= 1
            default: break
            }
        }
        cells.reverse()
        return Path(cells: cells, totalCost: totalCost)
    }

    /// Multiscale DTW: full DTW on a coarse level, then banded refinement at full resolution.
    static func multiscale(_ s: FeatureSequence, _ a: FeatureSequence, openEnd: Bool, minEndFraction: Double = 0.1,
                           slack: Int = 0, endSlack: Int? = nil) -> Path {
        let endSlackFrames = endSlack ?? slack
        let maxDim = max(s.count, a.count)
        let factor = max(1, Int(ceil(Double(maxDim) / 1000.0)))
        if factor == 1 {
            return align(s, a, band: nil, openEnd: openEnd, minEndRow: Int(Double(s.count) * minEndFraction),
                         startSlack: slack, endSlack: openEnd ? 0 : endSlackFrames)
        }
        let cs = s.coarsened(factor), ca = a.coarsened(factor)
        let coarse = align(cs, ca, band: nil, openEnd: openEnd, minEndRow: Int(Double(cs.count) * minEndFraction),
                           startSlack: slack / factor, endSlack: openEnd ? 0 : endSlackFrames / factor)
        guard !coarse.cells.isEmpty else { return coarse }
        let lastCoarseRow = coarse.cells.last!.0
        let n = openEnd ? min(s.count, (lastCoarseRow + 1) * factor) : s.count
        let m = a.count
        // column span per coarse row
        var cMin = [Int](repeating: Int.max, count: cs.count), cMax = [Int](repeating: -1, count: cs.count)
        for (ci, cj) in coarse.cells {
            cMin[ci] = min(cMin[ci], cj); cMax[ci] = max(cMax[ci], cj)
        }
        let r = factor + 4
        var lo = [Int](repeating: 0, count: n), hi = [Int](repeating: 0, count: n)
        for i in 0..<n {
            let c0 = max(0, (i - r) / factor), c1 = min(cs.count - 1, (i + r) / factor)
            var l = Int.max, h = -1
            for c in c0...c1 where cMax[c] >= 0 {
                l = min(l, cMin[c] * factor - r)
                h = max(h, (cMax[c] + 1) * factor - 1 + r)
            }
            if h < 0 { l = 0; h = m - 1 }
            lo[i] = max(0, l); hi[i] = min(m - 1, h)
        }
        // monotone, connected band
        for i in 1..<n {
            lo[i] = max(lo[i], lo[i - 1])
            hi[i] = max(hi[i], hi[i - 1])
            if lo[i] > hi[i - 1] + 1 { lo[i] = hi[i - 1] + 1 }
            if lo[i] > hi[i] { hi[i] = lo[i] }
        }
        if !openEnd { hi[n - 1] = m - 1; lo[n - 1] = min(lo[n - 1], max(0, m - 1 - endSlackFrames)) }
        hi[0] = max(hi[0], min(m - 1, slack))
        let sub = FeatureSequence(chroma: Array(s.chroma[0..<(n * 12)]), onset: Array(s.onset[0..<(n * 12)]),
                                  pitch: Array(s.pitch[0..<(n * 88)]))
        // keep the band monotone after widening the ends
        for i in stride(from: n - 2, through: 0, by: -1) { lo[i] = min(lo[i], lo[i + 1]) }
        for i in 1..<n { hi[i] = max(hi[i], hi[i - 1]) }
        let fine = align(sub, a, band: Band(lo: lo, hi: hi), openEnd: openEnd,
                         minEndRow: openEnd ? max(0, lastCoarseRow * factor - 2 * factor) : 0,
                         startSlack: slack, endSlack: openEnd ? 0 : endSlackFrames)
        if fine.cells.isEmpty { return coarse.upsampled(factor) }
        return fine
    }
}

extension DTW.Path {
    func upsampled(_ f: Int) -> DTW.Path {
        DTW.Path(cells: cells.map { ($0.0 * f, $0.1 * f) }, totalCost: totalCost)
    }
}
