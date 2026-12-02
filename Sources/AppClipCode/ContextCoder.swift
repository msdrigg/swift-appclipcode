import Foundation

/// Huffman codes matching URLCompression's builder: repeatedly merge the two smallest
/// subtrees ordered by (frequency, symbol index of the subtree's leftmost leaf); the first
/// one taken becomes the `0` branch.
func huffmanCodes(frequencies: [Int]) -> [Bits] {
    let n = frequencies.count
    if n == 1 { return [[0]] }
    var children: [(Int, Int)] = []
    var active: [(freq: Int, key: Int, node: Int)] = frequencies.enumerated().map { ($1, $0, $0) }

    func popMin() -> (freq: Int, key: Int, node: Int) {
        var best = 0
        for i in 1..<active.count {
            let a = active[i], b = active[best]
            if a.freq < b.freq || (a.freq == b.freq && a.key < b.key) { best = i }
        }
        return active.remove(at: best)
    }
    while active.count > 1 {
        let a = popMin(), b = popMin()
        children.append((a.node, b.node))
        active.append((a.freq + b.freq, a.key, n + children.count - 1))
    }

    var codes = [Bits](repeating: [], count: n)
    var stack: [(node: Int, prefix: Bits)] = [(active[0].node, [])]
    while let (node, prefix) = stack.popLast() {
        if node < n {
            codes[node] = prefix
        } else {
            let (zero, one) = children[node - n]
            stack.append((zero, prefix + [0]))
            stack.append((one, prefix + [1]))
        }
    }
    return codes
}

/// Order-2 context Huffman coder over one of URLCompression's frequency tries
/// (`h.data`, `spq.data`, `cpq.data`). The trie has `1 + k + k²` nodes of `k` big-endian
/// u16 frequencies; node 0 is the empty context.
final class ContextCoder: @unchecked Sendable {
    private let k: Int
    private let index: [Int]
    private let frequencies: [UInt16]
    private var cache: [Int: [Bits]] = [:]
    private let lock = NSLock()

    init(frequencies data: Data, alphabet: String) throws {
        let symbols = Array(alphabet.utf8)
        k = symbols.count
        var index = [Int](repeating: -1, count: 256)
        for (i, c) in symbols.enumerated() { index[Int(c)] = i }
        self.index = index
        guard data.count == (1 + k + k * k) * k * 2 else { throw CocoaError(.fileReadCorruptFile) }
        let bytes = [UInt8](data)
        frequencies = (0..<bytes.count / 2).map { (i: Int) -> UInt16 in
            UInt16(bytes[2 * i]) << 8 | UInt16(bytes[2 * i + 1])
        }
    }

    private func codes(node: Int) -> [Bits] {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[node] { return cached }
        let freqs = (0..<k).map { Int(frequencies[node * k + $0]) }
        let result = huffmanCodes(frequencies: freqs)
        cache[node] = result
        return result
    }

    /// Encodes `text`, seeding the context with `start`. Returns nil if any symbol is outside
    /// the alphabet.
    func encode(_ text: some Sequence<UInt8>, start: [UInt8] = []) -> Bits? {
        var context = start.map { index[Int($0)] }
        if context.contains(-1) { return nil }
        var out: Bits = []
        for ch in text {
            let symbol = index[Int(ch)]
            if symbol < 0 { return nil }
            var node = 0
            for c in context.suffix(2) { node = k * node + 1 + c }
            out += codes(node: node)[symbol]
            context.append(symbol)
        }
        return out
    }
}
