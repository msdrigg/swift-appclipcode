import Foundation

public enum AppClipCodeError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Apple's generator would refuse the URL before compressing it.
    case invalidURL(String)
    /// URLCompression has no encoding for some part of the URL.
    case notEncodable(String)
    /// The compressed URL needs more than the 128 bits an App Clip Code holds.
    case tooLarge(bits: Int)
    /// The reference colour database has no entry for this foreground/background pair.
    case unsupportedColorPair

    public var description: String {
        switch self {
        case let .invalidURL(m): "Invalid URL: \(m)"
        case let .notEncodable(m): "URL cannot be encoded: \(m)"
        case let .tooLarge(bits): "Compressed URL too large: \(bits) bits > 128"
        case .unsupportedColorPair: "Colour pair not supported (no reference entry)"
        }
    }
}

/// A 24-bit sRGB colour, `0xRRGGBB`.
public struct RGBColor: Hashable, Sendable, CustomStringConvertible {
    public var rgb: UInt32
    public init(_ rgb: UInt32) { self.rgb = rgb & 0xFFFFFF }
    public init?(hex: String) {
        let s = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(v)
    }
    public var hex: String { String(format: "#%06x", rgb) }
    public var description: String { hex }

    var rgb444: Int {
        let q = { (c: UInt32) in Int((c + 8) / 17) }
        return q(rgb >> 16 & 0xFF) << 8 | q(rgb >> 8 & 0xFF) << 4 | q(rgb & 0xFF)
    }
}

/// Foreground (arcs and logo), background, and third (alternate arc) colours.
public struct AppClipCodeColors: Hashable, Sendable {
    public var foreground: RGBColor
    public var background: RGBColor
    public var third: RGBColor

    public init(foreground: RGBColor, background: RGBColor, third: RGBColor) {
        self.foreground = foreground
        self.background = background
        self.third = third
    }

    /// Apple's 18 template colour pairs (`AppClipCodeGenerator templates`).
    public static let presets: [AppClipCodeColors] = [
        (0xFFFFFF, 0x000000, 0x888888), (0x000000, 0xFFFFFF, 0x888888), (0xFFFFFF, 0x777777, 0xAAAAAA),
        (0x777777, 0xFFFFFF, 0xAAAAAA), (0xFFFFFF, 0xFF3B30, 0xFF9999), (0xFF3B30, 0xFFFFFF, 0xFF9999),
        (0xFFFFFF, 0xEE7733, 0xEEBB88), (0xEE7733, 0xFFFFFF, 0xEEBB88), (0xFFFFFF, 0x33AA22, 0x99DD99),
        (0x33AA22, 0xFFFFFF, 0x99DD99), (0xFFFFFF, 0x00A6A1, 0x88DDCC), (0x00A6A1, 0xFFFFFF, 0x88DDCC),
        (0xFFFFFF, 0x007AFF, 0x77BBFF), (0x007AFF, 0xFFFFFF, 0x77BBFF), (0xFFFFFF, 0x5856D6, 0xBBBBEE),
        (0x5856D6, 0xFFFFFF, 0xBBBBEE), (0xFFFFFF, 0xCC73E1, 0xEEBBEE), (0xCC73E1, 0xFFFFFF, 0xEEBBEE),
    ].map { AppClipCodeColors(foreground: RGBColor($0.0), background: RGBColor($0.1), third: RGBColor($0.2)) }

    /// Badge text colour Apple picks for this background (`kIsTextColorWhite`).
    public var badgeText: RGBColor {
        Tables.shared.textIsWhite[background.rgb444] & 1 != 0 ? RGBColor(0xFFFFFF) : RGBColor(0x000000)
    }
}

/// An App Clip Code for one URL: the normalized URL, its compressed payload and the ring geometry.
public struct AppClipCode: Sendable {
    /// Centre glyph: camera (scan with the camera) or NFC (tap).
    public enum LogoType: String, Sendable, CaseIterable { case camera = "cam", nfc }
    /// Whether to draw the "App Clip" badge below the logo.
    public enum Badge: String, Sendable, CaseIterable { case none, badge }

    /// One arc on a ring, in the SVG's 800×800 coordinate space (centre 400,400, y down).
    public struct Arc: Hashable, Sendable {
        /// 0 (innermost) to 4.
        public var ring: Int
        public var radius: Double
        /// Angles in degrees, clockwise from +x, with the ring's rotation applied.
        public var startDegrees: Double
        public var endDegrees: Double
        /// Drawn in `third` instead of `foreground`.
        public var usesThirdColor: Bool
    }

    public static let viewBoxSize = 800.0
    public static let strokeWidth = 23.5
    static let rings: [(slots: Int, rotation: Int, radius: Double, halfGap: Double)] = [
        (17, -78, 177.2016, 7.5), (23, -85, 224.1012, 5.6), (26, -70, 271.0008, 5.0),
        (29, -63, 317.9004, 4.2), (33, -70, 364.8, 3.5),
    ]

    /// The URL as Apple's generator normalizes it (also the SVG's `data-payload`).
    public let url: String
    /// URLCompression output, MSB first.
    public let compressedBits: [Bool]
    /// The compressed URL left-padded to 16 bytes.
    public let payload: [UInt8]
    /// Codec output: 128 ring bits, then the per-arc colour bits.
    let codeBits: Bits

    public init(url: String) throws(AppClipCodeError) {
        let normalized = try URLNormalizer.normalize(url)
        let bits = try URLCompressor().compress(normalized)
        guard bits.count <= 128 else { throw .tooLarge(bits: bits.count) }
        var payload = [UInt8](repeating: 0, count: 16)
        for (i, b) in bits.enumerated() where b == 1 {
            let position = 128 - bits.count + i
            payload[position / 8] |= 0x80 >> UInt8(position % 8)
        }
        self.url = normalized
        self.compressedBits = bits.map { $0 == 1 }
        self.payload = payload
        self.codeBits = Codec.encode(payload: payload)
    }

    /// Whether `url` fits in an App Clip Code.
    public static func canEncode(_ url: String) -> Bool {
        (try? AppClipCode(url: url)) != nil
    }

    /// The arcs, ring by ring. A `0` bit starts an arc that runs over the following `1` slots.
    public var arcs: [Arc] {
        var arcs: [Arc] = []
        var offset = 0
        var colorIndex = 128
        for (ringIndex, ring) in Self.rings.enumerated() {
            let n = ring.slots
            let bits = Array(codeBits[offset..<(offset + n)])
            offset += n
            for i in 0..<n where bits[i] == 0 {
                var k = 1
                while bits[(i + k) % n] == 1 && k < n { k += 1 }
                let third = colorIndex < codeBits.count && codeBits[colorIndex] == 1
                colorIndex += 1
                arcs.append(Arc(
                    ring: ringIndex,
                    radius: ring.radius,
                    startDegrees: Double(i) * 360.0 / Double(n) + ring.halfGap + Double(ring.rotation),
                    endDegrees: Double(i + k) * 360.0 / Double(n) - ring.halfGap + Double(ring.rotation),
                    usesThirdColor: third
                ))
            }
        }
        return arcs
    }

    private func markers(colors: AppClipCodeColors) -> String {
        let degToRad = Double.pi / 180.0
        var lines: [String] = []
        var offset = 0
        var colorIndex = 128
        for (ringIndex, ring) in Self.rings.enumerated() {
            let (n, r, h) = (ring.slots, ring.radius, ring.halfGap)
            let bits = Array(codeBits[offset..<(offset + n)])
            offset += n
            lines.append("        <g name=\"ring-\(ringIndex + 1)\" transform=\"rotate(\(ring.rotation) 400 400)\">")
            for i in 0..<n where bits[i] == 0 {
                var k = 1
                while bits[(i + k) % n] == 1 && k < n { k += 1 }
                let a0 = (Double(i) * 360.0 / Double(n) + h) * degToRad
                let a1 = (Double(i + k) * 360.0 / Double(n) - h) * degToRad
                let span = Double(k) * 360.0 / Double(n) - 2 * h
                let c = colorIndex < codeBits.count ? Int(codeBits[colorIndex]) : 0
                colorIndex += 1
                let color = c == 1 ? colors.third : colors.foreground
                lines.append(String(
                    format: "            <path d=\"M %f %f A %f %f 0 %d 0 %f %f\" data-color=\"%d\" style=\"fill:none;stroke:\(color.hex);stroke-linecap:round;stroke-miterlimit:10;stroke-width:23.500000px\"/>",
                    400 + r * cos(a1), 400 + r * sin(a1), r, r, span > 180 ? 1 : 0,
                    400 + r * cos(a0), 400 + r * sin(a0), c
                ))
            }
            lines.append("        </g>")
        }
        return lines.joined(separator: "\n")
    }

    /// The SVG, byte-identical to `AppClipCodeGenerator generate`.
    public func svg(
        colors: AppClipCodeColors = AppClipCodeColors.presets[0],
        logo: LogoType = .camera,
        badge: Badge = .badge
    ) -> String {
        let template = Tables.shared.svgTemplates["\(logo.rawValue)_\(badge.rawValue)"]!
        let payload = url.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        return template
            .replacingOccurrences(of: "{MARKERS}", with: markers(colors: colors))
            .replacingOccurrences(of: "{FG}", with: colors.foreground.hex)
            .replacingOccurrences(of: "{BG}", with: colors.background.hex)
            .replacingOccurrences(of: "{THIRD}", with: colors.third.hex)
            .replacingOccurrences(of: "{TEXT}", with: colors.badgeText.hex)
            .replacingOccurrences(of: "{PAYLOAD}", with: payload)
    }

    /// Convenience: `AppClipCode(url:).svg(...)` with a template colour index (0-17).
    public static func svg(
        url: String, preset: Int = 0, logo: LogoType = .camera, badge: Badge = .badge
    ) throws(AppClipCodeError) -> String {
        precondition(AppClipCodeColors.presets.indices.contains(preset), "preset must be 0-17")
        return try AppClipCode(url: url).svg(colors: AppClipCodeColors.presets[preset], logo: logo, badge: badge)
    }
}

extension AppClipCode {
    /// The SVG with Apple's centre glyph replaced by an embedded image (PNG, JPEG, or another
    /// SVG), clipped to the centre disc. The rest of the document matches `svg()`.
    ///
    /// - Parameters:
    ///   - centerImage: the encoded image file, embedded as a `data:` URL.
    ///   - mimeType: its type, such as `image/png`, `image/jpeg` or `image/svg+xml`.
    ///   - fill: scale the image to fill the circle (cropping), or fit it inside the circle's bounding square.
    ///   - padding: margin between the disc edge and the image, as a fraction of the disc radius (0 to 1).
    ///   - discColor: the colour of the disc behind the image; the code's foreground when nil.
    ///   - showsDisc: draw the disc at all. Turn it off to let the code's background show around the image.
    ///
    /// Apple's guidelines only allow the camera and NFC glyphs, and whether iOS still
    /// recognises a code with a custom centre is not verified.
    public func svg(
        colors: AppClipCodeColors = AppClipCodeColors.presets[0],
        badge: Badge = .badge,
        centerImage: Data,
        mimeType: String = "image/png",
        fill: Bool = true,
        padding: Double = 0,
        discColor: RGBColor? = nil,
        showsDisc: Bool = true
    ) -> String {
        let base = svg(colors: colors, logo: .camera, badge: badge)
        guard let logoStart = base.range(of: "    <g id=\"Logo\""),
              let logoEnd = base.range(of: "    </g>\n", range: logoStart.upperBound..<base.endIndex)
        else { return base }
        // The rings' group carries the badge layout's offset; the disc shares their centre.
        var transform = ""
        if let markers = base.range(of: "<g id=\"Markers\" transform=\"") {
            let rest = base[markers.upperBound...]
            transform = " transform=\"\(rest.prefix { $0 != "\"" })\""
        }
        let r = 106.72
        let inner = r * (1 - min(max(padding, 0), 1))
        let disc = showsDisc ? (discColor ?? colors.foreground) : nil
        var lines = ["    <g id=\"Center\"\(transform)>"]
        if let disc {
            lines.append(String(format: "        <circle cx=\"400\" cy=\"400\" r=\"%.2f\" style=\"fill:\(disc.hex)\"/>", r))
        }
        lines.append(String(format: "        <clipPath id=\"center-clip\"><circle cx=\"400\" cy=\"400\" r=\"%.4f\"/></clipPath>", inner))
        lines.append(String(
            format: "        <image x=\"%.4f\" y=\"%.4f\" width=\"%.4f\" height=\"%.4f\" preserveAspectRatio=\"xMidYMid %@\" clip-path=\"url(#center-clip)\" href=\"data:%@;base64,%@\"/>",
            400 - inner, 400 - inner, 2 * inner, 2 * inner, fill ? "slice" : "meet", mimeType, centerImage.base64EncodedString()
        ))
        lines.append("    </g>\n")
        return base.replacingCharacters(in: logoStart.lowerBound..<logoEnd.upperBound, with: lines.joined(separator: "\n"))
    }
}
