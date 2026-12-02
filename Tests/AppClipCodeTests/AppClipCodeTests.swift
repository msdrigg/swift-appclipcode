import Foundation
import Testing
@testable import AppClipCode
#if canImport(CryptoKit)
import CryptoKit
#endif

private func fixture(_ path: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/\(path)", withExtension: nil))
    return try Data(contentsOf: url)
}

private struct GoldenCase: Decodable, CustomTestStringConvertible {
    let file, url, type, logo: String
    let preset: Int
    var testDescription: String { "\(file) \(url)" }
}

private struct Vector: Decodable {
    let url: String
    let normalized: String?
    let bits: String?
    let preset: Int?
    let type: String?
    let logo: String?
    let svgSHA256: String?
    let error: Bool?
}

private let goldenCases: [GoldenCase] = (try? JSONDecoder().decode(
    [GoldenCase].self, from: fixture("apple/manifest.json"))) ?? []

/// SVGs written by Apple's AppClipCodeGenerator 1.3.6.
@Test(arguments: goldenCases)
private func matchesAppleGenerator(_ c: GoldenCase) throws {
    let expected = String(decoding: try fixture("apple/\(c.file)"), as: UTF8.self)
    let svg = try AppClipCode(url: c.url).svg(
        colors: AppClipCodeColors.presets[c.preset],
        logo: AppClipCode.LogoType(rawValue: c.type)!,
        badge: AppClipCode.Badge(rawValue: c.logo)!
    )
    #expect(svg == expected)
}

@Test func goldenFixturesLoaded() { #expect(goldenCases.count >= 60) }

/// Thousands of fuzzed URLs; expectations come from the reference implementation, which
/// matches URLCompression.framework bit-for-bit and Apple's CLI byte-for-byte.
@Test func fuzzVectors() throws {
    let vectors = try JSONDecoder().decode([Vector].self, from: fixture("vectors.json"))
    #expect(vectors.count > 7000)
    var failures: [String] = []
    for v in vectors {
        let code = try? AppClipCode(url: v.url)
        if v.error == true {
            if code != nil { failures.append("accepted \(v.url)") }
            continue
        }
        guard let code else { failures.append("rejected \(v.url)"); continue }
        if code.url != v.normalized { failures.append("normalized \(v.url): \(code.url)") }
        if code.compressedBits.map({ $0 ? "1" : "0" }).joined() != v.bits { failures.append("bits \(v.url)") }
        #if canImport(CryptoKit)
        let svg = code.svg(
            colors: AppClipCodeColors.presets[v.preset!],
            logo: AppClipCode.LogoType(rawValue: v.type!)!,
            badge: AppClipCode.Badge(rawValue: v.logo!)!
        )
        let digest = SHA256.hash(data: Data(svg.utf8)).map { String(format: "%02x", $0) }.joined()
        if digest != v.svgSHA256 { failures.append("svg \(v.url)") }
        #endif
    }
    #expect(failures.isEmpty, "\(failures.count) failures, first: \(failures.prefix(10))")
}

@Test func rejections() {
    func error(_ url: String) -> AppClipCodeError? {
        do { _ = try AppClipCode(url: url); return nil } catch { return error }
    }
    #expect(error("http://example.com") == .invalidURL("URL scheme is incorrect: must be https"))
    #expect(error("HTTPS://example.com") == .invalidURL("URL scheme is incorrect: must be https"))
    #expect(error("https://Example.com") == .invalidURL("host must be lowercase [a-z0-9.-]"))
    #expect(error("https://example.com:8443") == .invalidURL("a port is not supported"))
    #expect(error("https://xn--caf-dma.com") == .invalidURL("punycode hosts are not supported"))
    if case .tooLarge = error("https://example.com/" + String(repeating: "x", count: 60)) {} else {
        Issue.record("expected tooLarge")
    }
}

@Test func normalization() throws {
    #expect(try AppClipCode(url: "https://example.com/a b").url == "https://example.com/a%20b")
    #expect(try AppClipCode(url: "https://example.com/café").url == "https://example.com/caf%C3%A9")
    #expect(try AppClipCode(url: "https://example.com/%zz").url == "https://example.com/%25zz")
}

@Test func geometry() throws {
    let code = try AppClipCode(url: "https://example.com")
    let arcs = code.arcs
    #expect(Set(arcs.map(\.ring)) == [0, 1, 2, 3, 4])
    #expect(arcs.allSatisfy { $0.endDegrees > $0.startDegrees })
    let svg = code.svg()
    #expect(svg.components(separatedBy: "<path d=\"M ").count - 1 == arcs.count)
    #expect(code.payload.count == 16)
}

@Test func presetsMatchAppleTemplates() {
    #expect(AppClipCodeColors.presets.count == 18)
    #expect(AppClipCodeColors.presets[12].background.hex == "#007aff")
    #expect(AppClipCodeColors.presets[0].badgeText.hex == "#ffffff")
    #expect(AppClipCodeColors.presets[1].badgeText.hex == "#000000")
}
