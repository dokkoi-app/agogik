import Foundation

public enum AudioIOError: Error, LocalizedError, Sendable {
    case unsupported(String)
    public var errorDescription: String? {
        if case .unsupported(let s) = self { return "Unsupported audio: \(s)" }
        return nil
    }
}

/// PCM WAV reading (16/24/32-bit integer and 32-bit float), mixed to mono.
public enum WAV {
    public static func read(_ url: URL) throws -> (samples: [Float], sampleRate: Double) {
        let d = [UInt8](try Data(contentsOf: url))
        func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        guard d.count > 12, d[0] == 0x52, d[1] == 0x49, d[2] == 0x46, d[3] == 0x46 else { throw AudioIOError.unsupported("not RIFF") }
        var p = 12
        var fmt = 0, channels = 1, rate = 0, bits = 16
        var dataStart = -1, dataLen = 0
        while p + 8 <= d.count {
            let id = String(bytes: d[p..<(p + 4)], encoding: .ascii) ?? ""
            let len = u32(p + 4)
            if id == "fmt " {
                fmt = u16(p + 8); channels = u16(p + 10); rate = u32(p + 12); bits = u16(p + 22)
                if fmt == 0xFFFE && len >= 26 { fmt = u16(p + 32) }
            } else if id == "data" {
                dataStart = p + 8; dataLen = min(len, d.count - p - 8)
                break
            }
            p += 8 + len + (len & 1)
        }
        guard dataStart >= 0, channels > 0, rate > 0 else { throw AudioIOError.unsupported("no data") }
        let bps = bits / 8
        let frames = dataLen / (bps * channels)
        var out = [Float](repeating: 0, count: frames)
        for f in 0..<frames {
            var s: Float = 0
            for ch in 0..<channels {
                let o = dataStart + (f * channels + ch) * bps
                var v: Float = 0
                switch (fmt, bits) {
                case (1, 16): v = Float(Int16(bitPattern: UInt16(u16(o)))) / 32768
                case (1, 24):
                    var x = Int(d[o]) | Int(d[o + 1]) << 8 | Int(d[o + 2]) << 16
                    if x & 0x800000 != 0 { x -= 0x1000000 }
                    v = Float(x) / 8_388_608
                case (1, 32): v = Float(Int32(bitPattern: UInt32(u32(o)))) / 2_147_483_648
                case (3, 32): v = Float(bitPattern: UInt32(u32(o)))
                default: throw AudioIOError.unsupported("format \(fmt) / \(bits) bit")
                }
                s += v
            }
            out[f] = s / Float(channels)
        }
        return (out, Double(rate))
    }
}

/// Band-limited resampling with a Kaiser-windowed sinc kernel (tabulated).
public enum Resampler {
    public static func resample(_ x: [Float], from inRate: Double, to outRate: Double) -> [Float] {
        if abs(inRate - outRate) < 1e-6 { return x }
        let ratio = outRate / inRate
        let cutoff = min(1.0, ratio) * 0.95
        let halfTaps = 16.0
        let width = halfTaps / min(1.0, ratio)
        let n = Int((Double(x.count) * ratio).rounded(.down))
        // kernel table over |t| in [0, width]
        let res = 256.0
        let size = Int(width * res) + 2
        let beta = 8.0
        func bessel0(_ v: Double) -> Double {
            var sum = 1.0, term = 1.0, k = 1.0
            while term > 1e-10 * sum { term *= (v / (2 * k)) * (v / (2 * k)); sum += term; k += 1 }
            return sum
        }
        let i0b = bessel0(beta)
        var table = [Float](repeating: 0, count: size)
        for i in 0..<size {
            let t = Double(i) / res
            let s = t == 0 ? 1.0 : sin(Double.pi * cutoff * t) / (Double.pi * cutoff * t)
            let r = t / width
            let w = r >= 1 ? 0 : bessel0(beta * sqrt(1 - r * r)) / i0b
            table[i] = Float(s * w)
        }
        var out = [Float](repeating: 0, count: n)
        x.withUnsafeBufferPointer { xp in
            table.withUnsafeBufferPointer { tp in
                for i in 0..<n {
                    let center = Double(i) / ratio
                    let lo = max(0, Int(ceil(center - width))), hi = min(x.count - 1, Int(floor(center + width)))
                    var acc: Float = 0, norm: Float = 0
                    if lo <= hi {
                        for j in lo...hi {
                            let pos = abs(Double(j) - center) * res
                            let k0 = Int(pos)
                            guard k0 + 1 < size else { continue }
                            let fr = Float(pos - Double(k0))
                            let k = tp[k0] + (tp[k0 + 1] - tp[k0]) * fr
                            acc += xp[j] * k
                            norm += k
                        }
                    }
                    out[i] = norm > 0 ? acc / norm : 0
                }
            }
        }
        return out
    }
}
