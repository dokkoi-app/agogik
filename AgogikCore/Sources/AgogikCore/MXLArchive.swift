import Foundation

/// Minimal reader for compressed MusicXML (.mxl = ZIP). Pure Swift, so it behaves identically on every platform.
enum MXLArchive {
    struct Entry { let name: String; let method: Int; let compSize: Int; let size: Int; let localOffset: Int }

    static func rootScore(from data: Data) throws -> Data {
        let bytes = [UInt8](data)
        let entries = try centralDirectory(bytes)
        var rootName: String?
        if let container = entries.first(where: { $0.name == "META-INF/container.xml" }),
           let xml = String(data: try extract(container, bytes), encoding: .utf8),
           let r = xml.range(of: "full-path=\"") {
            let rest = xml[r.upperBound...]
            if let end = rest.firstIndex(of: "\"") { rootName = String(rest[..<end]) }
        }
        let candidate = entries.first(where: { $0.name == rootName }) ??
            entries.first(where: { !$0.name.hasPrefix("META-INF") &&
                ($0.name.hasSuffix(".xml") || $0.name.hasSuffix(".musicxml")) })
        guard let entry = candidate else { throw ScoreError.compressedNotSupported }
        return try extract(entry, bytes)
    }

    static func u16(_ b: [UInt8], _ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
    static func u32(_ b: [UInt8], _ o: Int) -> Int { u16(b, o) | u16(b, o + 2) << 16 }

    static func centralDirectory(_ b: [UInt8]) throws -> [Entry] {
        guard b.count >= 22 else { throw ScoreError.compressedNotSupported }
        var eocd = -1
        var i = b.count - 22
        let stop = max(0, b.count - 65_557)
        while i >= stop {
            if b[i] == 0x50 && b[i + 1] == 0x4b && b[i + 2] == 0x05 && b[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ScoreError.compressedNotSupported }
        let count = u16(b, eocd + 10)
        var p = u32(b, eocd + 16)
        var out: [Entry] = []
        for _ in 0..<count {
            guard p + 46 <= b.count, u32(b, p) == 0x02014b50 else { break }
            let method = u16(b, p + 10)
            let comp = u32(b, p + 20), size = u32(b, p + 24)
            let nlen = u16(b, p + 28), elen = u16(b, p + 30), clen = u16(b, p + 32)
            let local = u32(b, p + 42)
            guard p + 46 + nlen <= b.count else { break }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            out.append(Entry(name: name, method: method, compSize: comp, size: size, localOffset: local))
            p += 46 + nlen + elen + clen
        }
        return out
    }

    static func extract(_ e: Entry, _ b: [UInt8]) throws -> Data {
        let p = e.localOffset
        guard p + 30 <= b.count, u32(b, p) == 0x04034b50 else { throw ScoreError.compressedNotSupported }
        let start = p + 30 + u16(b, p + 26) + u16(b, p + 28)
        guard start + e.compSize <= b.count else { throw ScoreError.compressedNotSupported }
        let slice = Array(b[start..<(start + e.compSize)])
        switch e.method {
        case 0: return Data(slice)
        case 8:
            var inf = Inflater(slice)
            return Data(try inf.run(expected: e.size))
        default: throw ScoreError.compressedNotSupported
        }
    }
}

/// RFC 1951 DEFLATE decoder (after Mark Adler's puff.c).
struct Inflater {
    private let input: [UInt8]
    private var pos = 0
    private var bitBuf = 0
    private var bitCnt = 0
    private var out: [UInt8] = []

    init(_ input: [UInt8]) { self.input = input }

    struct Huffman { var count = [Int](repeating: 0, count: 16); var symbol: [Int] }

    private mutating func bits(_ need: Int) throws -> Int {
        var val = bitBuf
        while bitCnt < need {
            guard pos < input.count else { throw ScoreError.compressedNotSupported }
            val |= Int(input[pos]) << bitCnt
            pos += 1
            bitCnt += 8
        }
        bitBuf = val >> need
        bitCnt -= need
        return val & ((1 << need) - 1)
    }

    private mutating func decode(_ h: Huffman) throws -> Int {
        var code = 0, first = 0, index = 0
        for len in 1...15 {
            code |= try bits(1)
            let count = h.count[len]
            if code - count < first { return h.symbol[index + (code - first)] }
            index += count
            first += count
            first <<= 1
            code <<= 1
        }
        throw ScoreError.compressedNotSupported
    }

    private static func construct(_ lengths: [Int]) -> Huffman {
        var h = Huffman(symbol: [Int](repeating: 0, count: lengths.count))
        for l in lengths { h.count[l] += 1 }
        var offs = [Int](repeating: 0, count: 16)
        for len in 1..<15 { offs[len + 1] = offs[len] + h.count[len] }
        for (sym, l) in lengths.enumerated() where l != 0 {
            h.symbol[offs[l]] = sym
            offs[l] += 1
        }
        h.count[0] = 0
        return h
    }

    private static let lbase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59,
                                67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lext = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let dbase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
                                1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let dext = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

    private mutating func codes(_ lencode: Huffman, _ distcode: Huffman) throws {
        while true {
            var symbol = try decode(lencode)
            if symbol < 256 { out.append(UInt8(symbol)); continue }
            if symbol == 256 { return }
            symbol -= 257
            guard symbol < 29 else { throw ScoreError.compressedNotSupported }
            let len = Inflater.lbase[symbol] + (try bits(Inflater.lext[symbol]))
            let ds = try decode(distcode)
            guard ds < 30 else { throw ScoreError.compressedNotSupported }
            let dist = Inflater.dbase[ds] + (try bits(Inflater.dext[ds]))
            guard dist <= out.count else { throw ScoreError.compressedNotSupported }
            let start = out.count - dist
            for k in 0..<len { out.append(out[start + k]) }
        }
    }

    mutating func run(expected: Int) throws -> [UInt8] {
        out.reserveCapacity(expected)
        var last = 0
        repeat {
            last = try bits(1)
            let type = try bits(2)
            switch type {
            case 0:
                bitBuf = 0; bitCnt = 0
                guard pos + 4 <= input.count else { throw ScoreError.compressedNotSupported }
                let len = Int(input[pos]) | Int(input[pos + 1]) << 8
                pos += 4
                guard pos + len <= input.count else { throw ScoreError.compressedNotSupported }
                out.append(contentsOf: input[pos..<(pos + len)])
                pos += len
            case 1:
                var lengths = [Int](repeating: 8, count: 288)
                for s in 144..<256 { lengths[s] = 9 }
                for s in 256..<280 { lengths[s] = 7 }
                let lc = Inflater.construct(lengths)
                let dc = Inflater.construct([Int](repeating: 5, count: 30))
                try codes(lc, dc)
            case 2:
                let nlen = try bits(5) + 257, ndist = try bits(5) + 1, ncode = try bits(4) + 4
                let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
                var lengths = [Int](repeating: 0, count: 320)
                for i in 0..<ncode { lengths[order[i]] = try bits(3) }
                let lencode = Inflater.construct(Array(lengths[0..<19]))
                var index = 0
                lengths = [Int](repeating: 0, count: nlen + ndist)
                while index < nlen + ndist {
                    var symbol = try decode(lencode)
                    if symbol < 16 { lengths[index] = symbol; index += 1; continue }
                    var len = 0
                    if symbol == 16 {
                        guard index > 0 else { throw ScoreError.compressedNotSupported }
                        len = lengths[index - 1]
                        symbol = 3 + (try bits(2))
                    } else if symbol == 17 {
                        symbol = 3 + (try bits(3))
                    } else {
                        symbol = 11 + (try bits(7))
                    }
                    guard index + symbol <= nlen + ndist else { throw ScoreError.compressedNotSupported }
                    for _ in 0..<symbol { lengths[index] = len; index += 1 }
                }
                let lc = Inflater.construct(Array(lengths[0..<nlen]))
                let dc = Inflater.construct(Array(lengths[nlen..<(nlen + ndist)]))
                try codes(lc, dc)
            default:
                throw ScoreError.compressedNotSupported
            }
        } while last == 0
        return out
    }
}
