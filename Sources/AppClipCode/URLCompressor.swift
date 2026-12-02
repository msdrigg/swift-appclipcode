import Foundation

private let slash = UInt8(ascii: "/"), question = UInt8(ascii: "?"), hash = UInt8(ascii: "#")
private let amp = UInt8(ascii: "&"), equals = UInt8(ascii: "="), pipe = UInt8(ascii: "|")
private let digits = Array("0123456789".utf8)
private let fixed6Alphabet: [Int] = {
    var t = [Int](repeating: -1, count: 256)
    for (i, c) in ".0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz|".utf8.enumerated() { t[Int(c)] = i }
    return t
}()

// MARK: - Normalization (what NSURL URLWithString + absoluteString does in Apple's generator)

enum URLNormalizer {
    private static let alwaysEscaped = Set(" \"<>[\\]^`{|}".utf8)
    private static let hostSymbols = Set("-.0123456789abcdefghijklmnopqrstuvwxyz".utf8)

    static func normalize(_ url: String) throws(AppClipCodeError) -> String {
        let bytes = Array(url.utf8)
        guard bytes.starts(with: Array("https://".utf8)) else {
            throw .invalidURL("URL scheme is incorrect: must be https")
        }
        let rest = bytes[8...]
        let split = rest.firstIndex { $0 == slash || $0 == question || $0 == hash } ?? rest.endIndex
        let authority = Array(rest[..<split])
        var tail = Array(rest[split...])

        guard !authority.isEmpty else { throw .invalidURL("missing host") }
        if authority.contains(UInt8(ascii: "@")) { throw .invalidURL("user info is not supported") }
        if authority.contains(UInt8(ascii: ":")) { throw .invalidURL("a port is not supported") }
        let labels = String(decoding: authority, as: UTF8.self).lowercased().split(separator: ".", omittingEmptySubsequences: false)
        if labels.contains(where: { $0.hasPrefix("xn--") }) { throw .invalidURL("punycode hosts are not supported") }
        if !authority.allSatisfy(hostSymbols.contains) { throw .invalidURL("host must be lowercase [a-z0-9.-]") }

        var fragment: [UInt8]?
        if let i = tail.firstIndex(of: hash) {
            fragment = Array(tail[(i + 1)...])
            tail = Array(tail[..<i])
        }
        var query: [UInt8]?
        if let i = tail.firstIndex(of: question) {
            query = Array(tail[(i + 1)...])
            tail = Array(tail[..<i])
        }
        var out = Array("https://".utf8) + authority + escape(tail)
        if let query { out += [question] + escape(query) }
        if let fragment { out += [hash] + escape(fragment, alsoEscaping: hash) }
        return String(decoding: out, as: UTF8.self)
    }

    private static func isHex(_ c: UInt8) -> Bool {
        (0x30...0x39).contains(c) || (0x41...0x46).contains(c) || (0x61...0x66).contains(c)
    }

    private static func escape(_ part: [UInt8], alsoEscaping extra: UInt8? = nil) -> [UInt8] {
        let hex = Array("0123456789ABCDEF".utf8)
        var out: [UInt8] = []
        for (i, c) in part.enumerated() {
            let validPercent = c == UInt8(ascii: "%") && i + 2 < part.count && isHex(part[i + 1]) && isHex(part[i + 2])
            if c >= 0x80 || c < 0x20 || c == 0x7F || alwaysEscaped.contains(c) || c == extra
                || (c == UInt8(ascii: "%") && !validPercent)
            {
                out += [UInt8(ascii: "%"), hex[Int(c >> 4)], hex[Int(c & 15)]]
            } else {
                out.append(c)
            }
        }
        return out
    }
}

// MARK: - Compression (URLCompression.framework, UCAppClipCodeURLEncoder)

struct URLCompressor {
    let t = Tables.shared

    private func leb128(_ s: [UInt8]) -> Bits? {
        guard !s.isEmpty, s.allSatisfy(digits.contains), s.count == 1 || s[0] != UInt8(ascii: "0"),
              var n = UInt64(String(decoding: s, as: UTF8.self))
        else { return nil }
        var out: Bits = []
        repeat {
            var byte = n & 0x7F
            n >>= 7
            if n != 0 { byte |= 0x80 }
            out += Bits(value: byte, width: 8)
        } while n != 0
        return out
    }

    private func fixed6(_ s: [UInt8]) -> Bits? {
        var out: Bits = []
        for c in s {
            let i = fixed6Alphabet[Int(c)]
            if i < 0 { return nil }
            out += Bits(value: UInt64(i), width: 6)
        }
        return out
    }

    /// First shortest candidate wins.
    private func shortest(_ candidates: [Bits?]) -> Bits? {
        var best: Bits?
        for case let c? in candidates where best == nil || c.count < best!.count { best = c }
        return best
    }

    private func word(_ s: [UInt8]) -> Int? { t.knownWords[String(decoding: s, as: UTF8.self)] }

    // MARK: Host

    private func encodeHost(_ host: [UInt8], more: Bool) -> Bits? {
        let suffix: [UInt8] = more ? [pipe] : []
        // (bits, prefix length). Selection compares lengths without the format prefix; ties keep the first.
        var candidates: [(Bits, Int)] = []
        if let whole = t.host.encode(host + suffix) { candidates.append(([1, 1] + whole, 2)) }
        if let dot = host.lastIndex(of: UInt8(ascii: ".")), let domain = t.host.encode(host[..<dot] + suffix) {
            let tld = String(decoding: host[dot...], as: UTF8.self)
            if let code = t.tldHuffman[tld] { candidates.append(([0] + code + domain, 1)) }
            if let i = t.tldFixed[tld] { candidates.append(([1, 0] + Bits(value: UInt64(i), width: 8) + domain, 2)) }
        }
        var best: (Bits, Int)?
        for c in candidates where best == nil || c.0.count - c.1 < best!.0.count - best!.1 { best = c }
        return best?.0
    }

    // MARK: Template mode

    private func templateBits(path: [UInt8], query: [UInt8], fragment: [UInt8]) -> Bits? {
        guard fragment.isEmpty else { return nil }
        let components = path.split(separator: slash)
        guard components.count <= 1 else { return nil }
        if path.count >= 2 && path.last == slash { return nil }
        if query.last == amp { return nil }
        let params = query.split(separator: amp)
        var out: Bits = []
        if let first = components.first {
            guard let w = word(Array(first)) else { return nil }
            out += [0] + Bits(value: UInt64(w), width: 8)
        }
        if !params.isEmpty {
            out.append(1)
            for (n, param) in params.enumerated() {
                guard let eq = param.firstIndex(of: equals) else { return nil }
                let key = String(decoding: param[..<eq], as: UTF8.self)
                guard key == (n == 0 ? "p" : "p\(n)") else { return nil }
                let value = Array(param[(eq + 1)...])
                let terminator: [UInt8] = n == params.count - 1 ? [] : [pipe]
                let candidate = shortest([
                    leb128(value).map { [0, 1] + $0 },
                    t.spq.encode(value + terminator, start: [equals]).map { [0, 0] + $0 },
                    fixed6(value + terminator).map { [1, 0] + $0 },
                ])
                guard let candidate else { return nil }
                out += candidate
            }
        }
        if components.isEmpty && params.isEmpty { return nil }
        return out
    }

    // MARK: Non-template mode

    private func combinedBits(path: [UInt8], query: [UInt8], fragment: [UInt8]) -> Bits? {
        var s = path
        if !query.isEmpty { s += [question] + query }
        if !fragment.isEmpty { s += [hash] + fragment }
        if s.first == slash && (s.count == 1 || s[1] != hash) { s.removeFirst() }
        if s.isEmpty { return nil }
        return t.cpq.encode(s)
    }

    private func segmentedBits(path: [UInt8], query: [UInt8], fragment: [UInt8]) -> Bits? {
        guard fragment.isEmpty else { return nil }
        // nil marks a literal slash item.
        var items: [[UInt8]?] = []
        if !path.isEmpty {
            let trimmed = path.first == slash ? Array(path.dropFirst()) : path
            let components = trimmed.split(separator: slash).map(Array.init)
            items = components
            if (components.isEmpty || path.last == slash) && !(components.isEmpty && !query.isEmpty) {
                items.append(nil)
            }
        }
        let params = query.isEmpty ? [] : query.split(separator: amp, omittingEmptySubsequences: false).map(Array.init)

        var out: Bits = []
        var i = 0
        while i < items.count {
            guard let item = items[i] else {
                out += [1, 0]
                i += 1
                continue
            }
            let nextIsSlash = i + 1 < items.count && items[i + 1] == nil
            let more = i < items.count - 1 || !params.isEmpty
            let terminator: [UInt8] = more ? [pipe] : []
            var candidates: [(bits: Bits, folded: Bool)] = []
            if let l = leb128(item) { candidates.append(([0, 1] + l, false)) }
            if let s = t.spq.encode(item + terminator) { candidates.append(([0, 0] + s, false)) }
            if nextIsSlash && i + 2 == items.count && params.isEmpty, let s = t.spq.encode(item + [slash]) {
                candidates.insert(([0, 0] + s, true), at: 0)
            }
            if let f = fixed6(item + terminator) { candidates.append(([1, 0] + f, false)) }
            if let w = word(item) { candidates.append(([1, 1] + Bits(value: UInt64(w), width: 8), false)) }
            func cost(_ c: (bits: Bits, folded: Bool)) -> Int { c.bits.count + (c.folded || !nextIsSlash ? 0 : 2) }
            guard var best = candidates.first else { return nil }
            for c in candidates.dropFirst() where cost(c) < cost(best) { best = c }
            out += [0] + best.bits
            i += best.folded ? 2 : 1
        }

        if !params.isEmpty {
            out += [1, 1]
            for (n, param) in params.enumerated() {
                guard let eq = param.firstIndex(of: equals) else { return nil }
                let key = Array(param[..<eq]), value = Array(param[(eq + 1)...])
                let terminator: [UInt8] = n == params.count - 1 ? [] : [pipe]
                guard let keyBits = t.spq.encode(key + [pipe], start: [question]) else { return nil }
                var candidates: [Bits?] = []
                if let l = leb128(value) {
                    candidates.append(t.spq.encode(key + terminator, start: [question]).map { [0, 1] + l + $0 })
                }
                candidates.append(t.spq.encode(value + terminator, start: [equals]).map { [0, 0] + keyBits + $0 })
                candidates.append(fixed6(value + terminator).map { [1, 0] + keyBits + $0 })
                guard let best = shortest(candidates) else { return nil }
                out += best
            }
        }
        return out
    }

    // MARK: Entry point

    /// Compresses a normalized URL to URLCompression's raw bit string.
    func compress(_ url: String) throws(AppClipCodeError) -> Bits {
        let bytes = Array(url.utf8)
        let rest = Array(bytes[8...])
        let split = rest.firstIndex { $0 == slash || $0 == question || $0 == hash } ?? rest.count
        var host = Array(rest[..<split])
        var remainder = Array(rest[split...])
        var fragment: [UInt8] = []
        if let i = remainder.firstIndex(of: hash) {
            fragment = Array(remainder[(i + 1)...])
            remainder = Array(remainder[..<i])
        }
        var query: [UInt8] = []
        if let i = remainder.firstIndex(of: question) {
            query = Array(remainder[(i + 1)...])
            remainder = Array(remainder[..<i])
        }
        let path = remainder

        var subdomain: UInt8 = 0
        if host.starts(with: Array("appclip.".utf8)) {
            host.removeFirst(8)
            subdomain = 1
        }
        let more = !(path.isEmpty && query.isEmpty && fragment.isEmpty)
        guard let hostBits = encodeHost(host, more: more) else { throw .notEncodable("host cannot be encoded") }
        if !more { return [1, 0, subdomain] + hostBits }

        let template = templateBits(path: path, query: query, fragment: fragment)
        let combined = combinedBits(path: path, query: query, fragment: fragment)
        let segmented = segmentedBits(path: path, query: query, fragment: fragment)
        var nonTemplate: Bits?
        if let combined, segmented == nil || combined.count <= segmented!.count {
            nonTemplate = [0] + combined
        } else if let segmented {
            nonTemplate = [1] + segmented
        }
        if let template, nonTemplate == nil || template.count < nonTemplate!.count {
            return [1, 1, subdomain] + hostBits + template
        }
        guard let nonTemplate else { throw .notEncodable("path, query or fragment cannot be encoded") }
        return [1, 0, subdomain] + hostBits + nonTemplate
    }
}
