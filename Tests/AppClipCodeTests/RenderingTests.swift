#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import AppClipCode

private func pixels(_ image: CGImage) -> [UInt8] {
    let (w, h) = (image.width, image.height)
    var buffer = [UInt8](repeating: 0, count: w * h * 4)
    let context = CGContext(
        data: &buffer, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return buffer
}

private func pixel(_ buffer: [UInt8], width: Int, x: Int, y: Int) -> [UInt8] {
    Array(buffer[(y * width + x) * 4 ..< (y * width + x) * 4 + 4])
}

private struct RenderCase: CustomTestStringConvertible, Sendable {
    let file, url: String
    let preset: Int
    let logo: AppClipCode.LogoType
    let badge: AppClipCode.Badge
    var testDescription: String { "\(file) \(logo.rawValue) \(badge.rawValue)" }
}

/// One Apple golden per template, rasterized by Inkscape at 300 px wide.
private let renderCases = [
    RenderCase(file: "000", url: "https://example.com", preset: 0, logo: .camera, badge: .none),
    RenderCase(file: "001", url: "https://appclip.apple.com/id?p=com.example.clip", preset: 1, logo: .camera, badge: .badge),
    RenderCase(file: "006", url: "https://6.pm/D?qw=K", preset: 6, logo: .nfc, badge: .none),
    RenderCase(file: "003", url: "https://a.co", preset: 3, logo: .nfc, badge: .badge),
]

/// The native renderer matches an independent SVG rasterizer of Apple's own SVG,
/// up to antialiasing.
@Test(arguments: renderCases)
private func rendersLikeAppleSVG(_ c: RenderCase) throws {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/rendered/\(c.file)", withExtension: "png"))
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let reference = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let image = try #require(try AppClipCode(url: c.url).cgImage(
        width: reference.width, colors: AppClipCodeColors.presets[c.preset], logo: c.logo, badge: c.badge
    ))
    #expect(image.width == reference.width && image.height == reference.height)
    let (a, b) = (pixels(reference), pixels(image))
    var off = 0
    for p in 0 ..< a.count / 4 {
        let worst = (0 ..< 4).map { abs(Int(a[p * 4 + $0]) - Int(b[p * 4 + $0])) }.max()!
        if worst > 64 { off += 1 }
    }
    #expect(Double(off) / Double(a.count / 4) < 0.002, "\(off) pixels differ")
}

@Test func drawingStructure() throws {
    let code = try AppClipCode(url: "https://example.com")
    let plain = code.drawing(logo: .camera, badge: .none)
    #expect(plain.viewBox == CGRect(x: 0, y: 0, width: 800, height: 800))
    // Background circle, one outline per arc, three camera logo paths.
    #expect(plain.shapes.count == 1 + code.arcs.count + 3)
    #expect(plain.shapes.first?.role == .background)

    let badged = code.drawing(logo: .nfc, badge: .badge)
    #expect(badged.viewBox == CGRect(x: -50, y: -50, width: 900, height: 1100))
    #expect(badged.shapes.contains { $0.role == .badgeText })
    #expect(badged.pixelHeight(forWidth: 900) == 1100)
}

@Test func exports() throws {
    let code = try AppClipCode(url: "https://example.com")
    let colors = AppClipCodeColors.presets[12]
    let image = try #require(code.cgImage(width: 400, colors: colors, badge: .none))
    let buffer = pixels(image)
    #expect(pixel(buffer, width: 400, x: 0, y: 0) == [0, 0, 0, 0])          // outside the disc
    #expect(pixel(buffer, width: 400, x: 200, y: 1) == [0x00, 0x7A, 0xFF, 0xFF])   // background just inside the top edge

    let png = try #require(code.pngData(width: 120, colors: colors))
    #expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
    let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect(decoded.width == 120 && decoded.height == Int((120.0 * 1100 / 900).rounded()))

    let pdf = try #require(code.pdfData(colors: colors))
    #expect(pdf.starts(with: Array("%PDF".utf8)))
}

@Test func pathParser() {
    let path = CGMutablePath()
    // Relative commands, implicit line-tos after m, packed numbers, an arc and close.
    SVG.addPath("m10,10 10,0v10h-10z M0,0a5,5,0,1,0,10,0Z", to: path, transform: .identity)
    let box = path.boundingBoxOfPath
    #expect(abs(box.minX - 0) < 0.01 && abs(box.maxX - 20) < 0.01)
    #expect(abs(box.minY - 0) < 0.01 && abs(box.maxY - 20) < 0.01)
    var scanner = PathScanner("1.5-2.5.5e1,-.25")
    #expect([scanner.number(), scanner.number(), scanner.number(), scanner.number()] == [1.5, -2.5, 5, -0.25])
}
#endif

#if canImport(SwiftUI)
import SwiftUI

@available(macOS 13, iOS 16, tvOS 16, watchOS 9, visionOS 1, *)
@Test @MainActor func viewBuilds() throws {
    let code = try AppClipCode(url: "https://example.com")
    let renderer = ImageRenderer(content: AppClipCodeView(code, colors: .presets[12], badge: .none).frame(width: 100))
    let image = try #require(renderer.cgImage)
    #expect(image.width == 100 && image.height == 100)
}
#endif
