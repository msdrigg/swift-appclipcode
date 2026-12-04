# swift-appclipcode

Generate Apple App Clip Codes in Swift: URL in, SVG out, with output byte-identical to Apple's `AppClipCodeGenerator` 1.3.6.

Code generation depends only on Swift and Foundation, so it runs on iOS, macOS, tvOS, watchOS, visionOS, and Linux. Native rendering to SwiftUI, PNG, PDF, and `CGImage` uses Core Graphics and is available on Apple platforms.

```swift
import AppClipCode

let svg = try AppClipCode.svg(
    url: "https://appclip.example.com/order?p=42",
    preset: 12
)
```

## Platform Support

| Capability | Platforms | Requirements |
|---|---|---|
| URL encoding, SVG export, ring geometry (`arcs`) | iOS 15+, macOS 12+, tvOS 15+, watchOS 8+, visionOS 1+, Linux | Swift 6.0, Foundation |
| SwiftUI view, PNG, PDF, `CGImage`, `AppClipCodeDrawing` | Apple platforms (iOS 15+, macOS 12+, tvOS 15+, watchOS 8+, visionOS 1+) | Core Graphics (and SwiftUI / ImageIO where applicable) |
| Custom color lookup via `ref_colors.bin` | Apple platforms | SQLite3 |

## Installation

Add `swift-appclipcode` to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/msdrigg/swift-appclipcode.git", from: "1.0.0")
]
```

Then add `AppClipCode` to your target's dependencies:

```swift
.product(name: "AppClipCode", package: "swift-appclipcode")
```

## Library Usage

Create an `AppClipCode` from a URL to inspect its encoded representation or generate SVGs with different styles:

```swift
import AppClipCode

let code = try AppClipCode(url: "https://example.com/menu?p=7")

code.url             // Normalized URL, matching Apple's data-payload attribute
code.compressedBits  // URLCompression output (at most 128 bits)
code.payload         // Compressed bits left-padded to 16 bytes
code.arcs            // Ring geometry for custom drawing (Canvas, CGPath, etc.)

// Default preset (0), camera logo, with badge
let defaultSVG = code.svg()

// Custom preset, NFC logo, without badge
let nfcSVG = code.svg(
    colors: AppClipCodeColors.presets[13],
    logo: .nfc,
    badge: .none
)

// Custom colors
let customSVG = code.svg(
    colors: AppClipCodeColors(
        foreground: RGBColor(0x123456),
        background: RGBColor(0xABCDEF),
        third: RGBColor(0x6688AA)
    )
)

// Check whether a URL fits before generating
AppClipCode.canEncode("https://example.com/a/very/long/path") // false if over 128 bits
```

### Colors

`AppClipCodeColors.presets` contains Apple's 18 template color pairs (the same list printed by `AppClipCodeGenerator templates`).

For custom foreground and background colors, Apple's tool looks up the third (alternate arc) color in `ref_colors.bin`. Because that file is an 84 MB SQLite database inside `AppClipCodeGenerator.app`, it is not bundled with this package. You have two options:

- Pass a `third` color directly to `AppClipCodeColors(foreground:background:third:)`.
- Point `AppClipCodeColors(foreground:background:referenceDatabase:)` at your own copy of `ref_colors.bin` (requires SQLite3; Apple platforms only).

### Error Handling

Throwing APIs throw `AppClipCodeError`:

| Case | Meaning |
|---|---|
| `.invalidURL(String)` | Apple's tool would refuse the URL (not `https`, includes a port or user info, uppercase host, or punycode host) |
| `.notEncodable(String)` | Some part of the URL has no encoding |
| `.tooLarge(bits: Int)` | The URL compresses to more than 128 bits |
| `.unsupportedColorPair` | The reference color database has no entry for the requested color pair |

## Rendering and Export

On Apple platforms, `AppClipCode` renders codes natively with Core Graphics. All shapes are built from the same templates as `svg()`, so rendered output matches the SVG.

### SwiftUI, PNG, PDF, and `CGImage`

```swift
import AppClipCode
import SwiftUI

let code = try AppClipCode(url: "https://example.com/menu?p=7")

// SwiftUI view: vector at any size, preserves aspect ratio
AppClipCodeView(code, colors: .presets[12], logo: .camera, badge: .badge)
    .frame(width: 240)

// Export formats
let png = code.pngData(width: 1024, colors: .presets[12])   // Transparent outside the code
let pdf = code.pdfData(colors: .presets[12])                // One-page vector PDF
let image = code.cgImage(width: 512, colors: .presets[12])
let svg = code.svg(colors: .presets[12])                    // Byte-identical to Apple's tool
```

### Custom Center Content

Apple's tool only offers its camera and NFC glyphs. This package can also put your own icon, image or view in the centre disc. The rings are unchanged.

```swift
// SwiftUI: any view, laid out in the disc and clipped to a circle
AppClipCodeView(code, colors: .presets[12], padding: 0.15) {
    Image("Logo").resizable().scaledToFill()
}

// PNG, PDF and CGImage take a CGImage
let png = code.pngData(width: 1024, colors: .presets[12], center: .image(logo, padding: 0.15))
let pdf = code.pdfData(colors: .presets[12], center: .image(logo, contentMode: .fit))

// SVG embeds the encoded file (PNG, JPEG or SVG) as a data: URL
let svg = code.svg(colors: .presets[12], centerImage: pngData, mimeType: "image/png", padding: 0.15)
```

Options:
- `padding`: the margin between the disc edge and your content, as a fraction of the disc radius (0 to 1)
- `contentMode`: `.fill` crops the image to the circle; `.fit` fits it inside the circle's bounding square
- `disc`: the colour behind your content. It is the code's foreground by default, like Apple's glyphs; pass `nil` to let the background show through.

For your own renderer, `code.drawing(badge:center:)` returns the shapes with the glyph removed. `AppClipCodeDrawing.centerDisc` gives the disc's frame, and `centerRadius` (106.72) its radius in viewBox units. Every shape is tagged with a `part` (`.background`, `.arc`, `.logo` or `.badge`).

> **Note:** Apple's App Clip Code guidelines only permit the camera and NFC glyphs. Whether the iOS camera still recognises a code with a custom centre has not been tested, so test with a device before printing.

### Custom Drawing with `AppClipCodeDrawing`

For custom Core Graphics or SwiftUI rendering, `code.drawing(logo:badge:)` returns an `AppClipCodeDrawing`:

- `viewBox`: `800 x 800` (`0, 0, 800, 800`), or `900 x 1100` (`-50, -50, 900, 1100`) with the badge.
- `shapes`: Back-to-front filled `CGPath`s, each tagged with a color `role` (`.foreground`, `.background`, `.third`, or `.badgeText`). Arcs are already stroked into filled outlines.
- `draw(in:rect:colors:)`: Draws into a top-left-origin `CGContext`, such as `UIGraphicsImageRenderer` or a flipped `NSView`.
- `transform(fitting:)`: Returns the aspect-fit `CGAffineTransform` used by `draw(in:rect:colors:)`.

### Drawing Rings Directly with `arcs`

If you want to render only the data rings yourself, `code.arcs` exposes each arc's `ring`, `radius`, `startDegrees`, `endDegrees`, and `usesThirdColor` flag:

- Coordinates are in the SVG's `800 x 800` space with center `(400, 400)` and `y` pointing down.
- Angles are in degrees clockwise from `+x`, with each ring's rotation already applied.
- Stroke each arc with `AppClipCode.strokeWidth` (`23.5`) and round line caps.

## Command-Line Tool

The package includes an `appclipcode` executable whose arguments mirror Apple's `AppClipCodeGenerator`:

```sh
# Generate an SVG from a preset
swift run appclipcode generate --url https://example.com --index 0 --output code.svg

# Export PNG or PDF (Apple platforms only; --width defaults to 800, or 900 with badge)
swift run appclipcode generate --url https://example.com --index 12 --width 1024 --output code.png

# Your own icon in the centre (PNG/PDF need a bitmap; SVG embeds PNG, JPEG or SVG files)
swift run appclipcode generate --url https://example.com --index 12 --center-image logo.png --center-padding 0.15 --output code.png

# Custom colors, NFC logo, no badge
swift run appclipcode generate -u https://example.com -f 123456 -b ABCDEF --third 6688AA -t nfc -l none -o code.svg

# Inspect the normalized URL and compressed bit count
swift run appclipcode bits 'https://appclip.apple.com/id?p=com.example.clip'

# List Apple's 18 preset color templates
swift run appclipcode templates
```

## Fitting More in 128 Bits

The URL encoder tries every supported representation and keeps the shortest one. If a URL exceeds 128 bits, these patterns encode most compactly:

- **Hosts:** A host under one of the 20 most common TLDs, or in the 114-entry fixed TLD list, costs fewer bits. A leading `appclip.` subdomain costs nothing.
- **Template URLs:** Use at most one path word from Apple's 156-word wordbook (such as `menu`, `order`, or `id`) and query keys named `p`, `p1`, `p2`, and so on.
- **Values:**
  - Plain decimal integers without leading zeros are LEB128-encoded (about 8 bits per 7 bits of value).
  - Short `[.0-9A-Za-z]` tokens cost 6 bits per character.
  - Other text uses a context-Huffman model trained on real URLs.

Run `swift run appclipcode bits <URL>` to see the exact bit count for a given URL.

## Validation

Running `swift test` verifies:

- **65 Apple-generated SVGs:** Byte-for-byte equality against output from Apple's `AppClipCodeGenerator` 1.3.6 across all 18 presets, camera and NFC logos, and with and without the badge.
- **7,539 fuzzed and real-world URLs:** Checked against a reference implementation that matches `URLCompression.framework` bit-for-bit and Apple's CLI byte-for-byte:
  - Identical accept/reject decisions across all 7,539 URLs.
  - Identical normalized URLs, compressed bit sequences, and SVG SHA-256 digests for all 3,414 accepted URLs.
- **Native rendering vs. an independent rasterizer:** One Apple SVG per template is rasterized with Inkscape, and the Core Graphics renderer must match it up to antialiasing. A one-off check across all 65 Apple SVGs at full size found no pixel differing by more than 64/255, with a mean per-channel difference under 0.08/255.

## Known Differences and Limits

- **Non-ASCII input:** Apple's CLI decodes `argv` as MacRoman, turning `café` into `caf%E2%88%9A%C2%A9`. This package percent-encodes UTF-8 (`caf%C3%A9`), which is the expected behavior on modern systems. Output differs from Apple's CLI only for raw non-ASCII input.
- **Custom-color third color lookup:** The `ref_colors.bin` lookup was reconstructed from disassembly and has not been compared against Apple's CLI output, because Apple's CLI asserted on every custom color pair on the test machine. All 18 presets are fully verified.
- **Generation only:** This package does not include a decoder or scanner.

## How It Works

1. **Normalize** the URL the way `NSURL` does: percent-encode path, query, and fragment characters outside the URL syntax, and require a lowercase `[a-z0-9.-]` host with no port or user info.
2. **Compress** using URLCompression's scheme:
   - Encode the host in one of three formats: a common-TLD Huffman code, an 8-bit fixed TLD index, or the full host.
   - Encode the path and query in either template mode or non-template mode. Non-template mode uses either combined or segmented encoding, selecting each segment from LEB128, 6-bit fixed encoding, the wordbook, or order-2 context Huffman.
   - The frequency tries (`h.data`, `spq.data`, and `cpq.data`) come from Apple's framework.
3. **Encode (codec):**
   - Left-pad the compressed bits to 16 bytes and choose version `0` or `1` from the significant byte count.
   - Reverse the bytes and XOR each byte with `0xA5`.
   - Apply Reed-Solomon error correction over GF(256) for gaps and arcs, and over GF(16) for metadata.
   - Optionally invert the gaps, then permute through `kGapsBitsOrderLUT`.
4. **Draw** 128 bits across five concentric rings of 17, 23, 26, 29, and 33 slots. Each `0` slot starts an arc spanning the following `1` slots, and one color bit per arc selects either the foreground or third color.

`Sources/AppClipCode/Resources/` contains the lookup tables, LUTs, and static SVG logo and badge artwork extracted from Apple's `AppClipCodeGenerator` and `URLCompression.framework`.

## License

The Swift source code is licensed under the MIT License (see [LICENSE](LICENSE)).

The data and artwork in `Sources/AppClipCode/Resources/`, as well as the Apple-generated SVGs in `Tests/AppClipCodeTests/Fixtures/apple/`, originate from Apple's tools and are not covered by the MIT License.

This project is not affiliated with or endorsed by Apple. App Clip is a trademark of Apple Inc.
