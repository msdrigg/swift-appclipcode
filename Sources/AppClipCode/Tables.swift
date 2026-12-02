import Foundation

typealias Bits = [UInt8]

extension Array where Element == UInt8 {
    /// `value` as `width` bits, most significant first.
    init(value: UInt64, width: Int) {
        self = (0..<width).map { UInt8((value >> UInt64(width - 1 - $0)) & 1) }
    }
}

/// Lookup tables extracted from Apple's AppClipCodeGenerator / URLCompression.framework.
struct Tables: Sendable {
    let host: ContextCoder
    let spq: ContextCoder
    let cpq: ContextCoder
    /// Huffman codes for the 20 most common TLDs (host format 0), keyed by ".tld".
    let tldHuffman: [String: Bits]
    /// Fixed 8-bit TLD list (host format 1).
    let tldFixed: [String: Int]
    /// Path wordbook (8-bit index).
    let knownWords: [String: Int]
    /// `kGapsBitsOrderLUT`: output position of each of the 128 pre-permutation bits.
    let gapsBitsOrder: [Int]
    /// SVG skeletons keyed by `cam_none`, `cam_badge`, `nfc_none`, `nfc_badge`.
    let svgTemplates: [String: String]
    /// `kIsTextColorWhite`, indexed by RGB444.
    let textIsWhite: [UInt8]

    static let shared: Tables = {
        do { return try Tables() } catch { fatalError("AppClipCode: failed to load bundled tables: \(error)") }
    }()

    private init() throws {
        func resource(_ name: String) throws -> Data {
            guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Resources")
                ?? Bundle.module.url(forResource: name, withExtension: nil)
            else { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: name]) }
            return try Data(contentsOf: url)
        }
        func json<T: Decodable>(_ name: String, as: T.Type) throws -> T {
            try JSONDecoder().decode(T.self, from: resource(name))
        }

        host = try ContextCoder(frequencies: resource("h.data"), alphabet: "-.0123456789abcdefghijklmnopqrstuvwxyz|")
        spq = try ContextCoder(
            frequencies: resource("spq.data"),
            alphabet: String("&+-./0123456789=?ABCDEFGHIJKLMNOPQRSTUVWXYZ_abcdefghijklmnopqrstuvwxyz|".sorted())
        )
        cpq = try ContextCoder(
            frequencies: resource("cpq.data"),
            alphabet: String("#%&+,-./0123456789:;=?ABCDEFGHIJKLMNOPQRSTUVWXYZ_abcdefghijklmnopqrstuvwxyz".sorted())
        )

        struct Raw: Decodable {
            let tld_huffman: [[Entry]]
            let tld_fixed: [String]
            let known_words: [String]
            enum Entry: Decodable {
                case string(String), int(Int)
                init(from decoder: Decoder) throws {
                    let c = try decoder.singleValueContainer()
                    if let s = try? c.decode(String.self) { self = .string(s) } else { self = .int(try c.decode(Int.self)) }
                }
            }
        }
        let raw = try json("tables.json", as: Raw.self)
        var names: [String] = []
        var freqs: [Int] = []
        for pair in raw.tld_huffman.prefix(20) {
            guard pair.count == 2, case let .string(name) = pair[0], case let .int(freq) = pair[1] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            names.append(name)
            freqs.append(freq)
        }
        let codes = huffmanCodes(frequencies: freqs)
        tldHuffman = Dictionary(uniqueKeysWithValues: zip(names, codes))
        tldFixed = Dictionary(raw.tld_fixed.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        knownWords = Dictionary(raw.known_words.prefix(256).enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })

        gapsBitsOrder = try json("gaps_bits_order_lut.json", as: [Int].self)
        svgTemplates = try json("svg_templates.json", as: [String: String].self)
        textIsWhite = try json("textwhite.json", as: [UInt8].self)
        guard gapsBitsOrder.count == 128, textIsWhite.count == 4096 else { throw CocoaError(.fileReadCorruptFile) }
    }
}
