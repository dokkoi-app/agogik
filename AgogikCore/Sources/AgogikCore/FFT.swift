import Foundation

/// Radix-2 complex FFT used to compute power spectra of real frames.
/// Pure Swift so the shipped engine and the evaluated engine are the same code on every platform.
final class PowerSpectrum {
    let n: Int
    let window: [Float]
    private let cosT: [Float]
    private let sinT: [Float]
    private let rev: [Int]
    private var re: [Float]
    private var im: [Float]

    init(size n: Int) {
        precondition(n > 1 && (n & (n - 1)) == 0, "FFT size must be a power of two")
        self.n = n
        window = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n))) }
        cosT = (0..<(n / 2)).map { Float(cos(-2 * Double.pi * Double($0) / Double(n))) }
        sinT = (0..<(n / 2)).map { Float(sin(-2 * Double.pi * Double($0) / Double(n))) }
        var r = [Int](repeating: 0, count: n)
        var bitsN = 0
        while (1 << bitsN) < n { bitsN += 1 }
        for i in 0..<n {
            var x = i, y = 0
            for _ in 0..<bitsN { y = (y << 1) | (x & 1); x >>= 1 }
            r[i] = y
        }
        rev = r
        re = [Float](repeating: 0, count: n)
        im = [Float](repeating: 0, count: n)
    }

    /// Power spectrum |X_k|^2, k = 0...n/2, of `samples[start..<start+n]` (zero padded outside), Hann windowed.
    func power(_ samples: UnsafeBufferPointer<Float>, start: Int, into out: UnsafeMutableBufferPointer<Float>) {
        let count = samples.count
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                window.withUnsafeBufferPointer { wp in
                    for i in 0..<n {
                        let s = start + i
                        let v: Float = (s >= 0 && s < count) ? samples[s] : 0
                        let j = rev[i]
                        rp[j] = v * wp[i]
                        ip[j] = 0
                    }
                }
                cosT.withUnsafeBufferPointer { cp in
                    sinT.withUnsafeBufferPointer { sp in
                        var size = 2
                        while size <= n {
                            let half = size / 2
                            let step = n / size
                            var base = 0
                            while base < n {
                                var t = 0
                                for k in 0..<half {
                                    let wr = cp[t], wi = sp[t]
                                    let a = base + k, b = a + half
                                    let xr = rp[b] * wr - ip[b] * wi
                                    let xi = rp[b] * wi + ip[b] * wr
                                    rp[b] = rp[a] - xr
                                    ip[b] = ip[a] - xi
                                    rp[a] += xr
                                    ip[a] += xi
                                    t += step
                                }
                                base += size
                            }
                            size <<= 1
                        }
                    }
                }
                for k in 0...(n / 2) { out[k] = rp[k] * rp[k] + ip[k] * ip[k] }
            }
        }
    }
}
