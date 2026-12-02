/// Model of `cv3d::appcode::codec::Codec::Impl::Encode`.
enum Codec {
    private struct GaloisField {
        let size: Int
        let base: Int
        var exp: [Int]
        var log: [Int]

        init(primitive: Int, size: Int, base: Int) {
            self.size = size
            self.base = base
            exp = [Int](repeating: 0, count: size)
            log = [Int](repeating: 0, count: size)
            var x = 1
            for i in 0..<size {
                exp[i] = x
                x <<= 1
                if x >= size { x = (x ^ primitive) & (size - 1) }
            }
            for i in 0..<(size - 1) { log[exp[i]] = i }
        }

        func mul(_ a: Int, _ b: Int) -> Int {
            a == 0 || b == 0 ? 0 : exp[(log[a] + log[b]) % (size - 1)]
        }

        /// Systematic Reed-Solomon: `data` followed by `ecCount` parity symbols.
        func rsEncode(_ data: [Int], ecCount: Int) -> [Int] {
            var g = [1]
            for i in 0..<ecCount {
                let root = exp[(i + base) % (size - 1)]
                var next = [Int](repeating: 0, count: g.count + 1)
                for (j, c) in g.enumerated() {
                    next[j] ^= c
                    next[j + 1] ^= mul(c, root)
                }
                g = next
            }
            var rem = data + [Int](repeating: 0, count: ecCount)
            for i in 0..<data.count where rem[i] != 0 {
                let c = rem[i]
                for j in 1..<g.count { rem[i + j] ^= mul(g[j], c) }
            }
            return data + rem[data.count...]
        }
    }

    private static let gf16 = GaloisField(primitive: 0x13, size: 16, base: 0)
    private static let gf256 = GaloisField(primitive: 0x11D, size: 256, base: 1)

    private static func toBits(_ symbols: [Int], width: Int) -> Bits {
        symbols.flatMap { s in (0..<width).map { UInt8((s >> (width - 1 - $0)) & 1) } }
    }

    /// 16-byte compressed payload -> the bit vector drawn on the rings.
    static func encode(payload: [UInt8]) -> Bits {
        let trimmed = Array(payload.drop { $0 == 0 })
        let version: Int, gapsData: Int, gapsEC: Int
        if trimmed.count <= 14 {
            (version, gapsData, gapsEC) = (0, 9, 4)
        } else {
            (version, gapsData, gapsEC) = (1, 11, 2)
        }
        let length = gapsData + 5
        let message = [UInt8](repeating: 0, count: length - trimmed.count) + trimmed
        let scrambled = message.reversed().map { Int($0 ^ 0xA5) }

        var gaps = toBits(gf256.rsEncode(Array(scrambled[..<gapsData]), ecCount: gapsEC), width: 8)
        var inverted = 0
        if gaps.filter({ $0 == 0 }).count <= 51 {
            gaps = gaps.map { 1 - $0 }
            inverted = 1
        }
        let meta = toBits(gf16.rsEncode([version >> 3, (version & 7) << 1 | inverted], ecCount: 2), width: 4)
        let arcs = toBits(gf256.rsEncode(Array(scrambled[(scrambled.count - 5)...]), ecCount: 2), width: 8)

        let pre = meta + gaps + [0, 1, 0, 1, 0, 1, 0, 0]
        var out = Bits(repeating: 0, count: 128)
        for (i, b) in pre.enumerated() { out[Tables.shared.gapsBitsOrder[i]] = b }
        let zeros = pre.filter { $0 == 0 }.count
        return out + [0] + arcs + gaps.prefix(max(0, zeros - 56))
    }
}
