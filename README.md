# swift-appclipcode

Generate App Clip Codes in Swift: URL in, SVG out. The output is byte-identical to Apple's `AppClipCodeGenerator` 1.3.6.

Generating codes needs only Swift and Foundation, so it runs on iOS, macOS, tvOS, watchOS, visionOS and Linux. Rendering to SwiftUI, PNG and PDF uses Core Graphics, so it is available on Apple platforms only.

```swift
import AppClipCode

let svg = try AppClipCode.svg(url: "https://appclip.example.com/order?p=42", preset: 12)
```

## Install

```swift
.package(url: "https://github.com/msdrigg/swift-appclipcode.git", from: "1.0.0")
// target dependency:
.product(name: "AppClipCode", package: "swift-appclipcode")
```

## Library

```swift
let code = try AppClipCode(url: "https://example.com/menu?p=7")

code.url             // normalized URL, as Apple's tool would store it in data-payload
code.compressedBits  // URLCompression output (≤ 128 bits)
code.payload         // the same bits left-padded to 16 bytes
code.arcs            // ring geometry, for drawing natively (Canvas, CGPath, ...)

code.svg()                                                  // preset 0, camera logo, badge
code.svg(colors: AppClipCodeColors.presets[13], logo: .nfc, badge: .none)
code.svg(colors: AppClipCodeColors(foreground: RGBColor(0x123456),
                                   background: RGBColor(0xABCDEF),
                                   third: RGBColor(0x6688AA)))

AppClipCode.canEncode("https://example.com/a/very/long/path")   // false if over 128 bits
```

Errors are `AppClipCodeError`:

| Case | Meaning |
|---|---|
| `.invalidURL` | Apple's tool would refuse the URL: not `https`, port, user info, uppercase or punycode host |
| `.notEncodable` | Some part of the URL has no encoding |
| `.tooLarge(bits:)` | The URL compresses to more than 128 bits |
| `.unsupportedColorPair` | The colour database has no entry for that pair |

### Colours

`AppClipCodeColors.presets` holds Apple's 18 template pairs, the same list `AppClipCodeGenerator templates` prints.

For custom foreground and background colours, Apple looks up the third (alternate arc) colour in `ref_colors.bin`. That is an 84 MB SQLite file inside `AppClipCodeGenerator.app`, so it is not bundled here. You can either:
- pass a third colour yourself, or
- point `AppClipCodeColors(foreground:background:referenceDatabase:)` at your copy of the file (needs SQLite3, so Apple platforms only).

## Rendering and export

On Apple platforms the package draws codes natively with Core Graphics. Shapes come from the same templates as `svg()`, so they match it.

```swift
import AppClipCode
import SwiftUI

let code = try AppClipCode(url: "https://example.com/menu?p=7")

// SwiftUI: vector, any size, keeps its aspect ratio
AppClipCodeView(code, colors: .presets[12], logo: .camera, badge: .badge)
    .frame(width: 240)

// Export
let png = code.pngData(width: 1024, colors: .presets[12])   // transparent outside the code
let pdf = code.pdfData(colors: .presets[12])                // one-page vector PDF
let image = code.cgImage(width: 512, colors: .presets[12])
let svg = code.svg(colors: .presets[12])                    // byte-identical to Apple's tool
```

For custom drawing, `code.drawing(logo:badge:)` returns an `AppClipCodeDrawing`:
- `viewBox`: 800×800, or 900×1100 with the badge
- `shapes`: back-to-front filled `CGPath`s, each with a colour `role` (foreground, background, third or badge text). The arcs are already stroked into outlines.
- `draw(in:rect:colors:)`: draws into a top-left-origin `CGContext`, such as `UIGraphicsImageRenderer` or a flipped `NSView`
- `transform(fitting:)`: the aspect-fit transform it uses

If you'd rather draw the rings yourself, `arcs` gives each arc's ring, radius, start and end angle, and colour role. The coordinates are in the SVG's 800×800 space: centre (400, 400), y pointing down, angles clockwise from +x with the ring rotation already applied. Draw each arc with `AppClipCode.strokeWidth` (23.5) and round caps.

## CLI

The arguments mirror Apple's tool:

```sh
swift run appclipcode generate --url https://example.com --index 0 --output code.svg
swift run appclipcode generate --url https://example.com --index 12 --width 1024 --output code.png   # or code.pdf
swift run appclipcode generate -u https://example.com -f 123456 -b ABCDEF --third 6688AA -t nfc -l none -o code.svg
swift run appclipcode bits 'https://appclip.apple.com/id?p=com.example.clip'
swift run appclipcode templates
```

## Fitting more in 128 bits

The encoder tries every representation and keeps the shortest. These URL shapes are cheapest:
- **Hosts:** a host under one of the 20 most common TLDs, or under the 114-entry fixed TLD list, costs fewer bits. A leading `appclip.` subdomain costs nothing.
- **Template URLs:** at most one path word from Apple's 156-word wordbook (such as `menu`, `order`, `id`), and query keys named exactly `p`, `p1`, `p2` and so on.
- **Values:**
  - Plain decimal numbers without leading zeros are LEB128 encoded, about 8 bits per 7 bits of value.
  - Short `[.0-9A-Za-z]` tokens cost 6 bits per character.
  - Anything else goes through a context-Huffman model trained on real URLs.
- Use `appclipcode bits URL` to see exactly how many bits a URL needs.

## Validation

`swift test` checks:
- **65 SVGs written by Apple's `AppClipCodeGenerator` 1.3.6:** byte-for-byte equality, across all 18 presets, camera and NFC, with and without badge.
- **7,539 fuzzed and real-world URLs** from a reference implementation that matches `URLCompression.framework` bit-for-bit and Apple's CLI byte-for-byte:
  - the same accept/reject decision for every URL
  - for the 3,414 accepted URLs, the same normalized URL and compressed bits, and the same SVG SHA-256
- **Native rendering against an independent rasterizer:** one Apple SVG per template is rasterized with Inkscape, and the Core Graphics render must match it up to antialiasing. A one-off check over all 65 Apple SVGs at full size found no pixel off by more than 64/255. The mean difference was under 0.08/255 per channel.

## Known differences and limits

- **Non-ASCII input:** Apple's CLI decodes argv as MacRoman, so `café` becomes `caf%E2%88%9A%C2%A9`. This package percent-encodes UTF-8 (`caf%C3%A9`), which is what you want. It only differs from Apple's CLI for raw non-ASCII input.
- **Custom-colour third colour:** reconstructed from disassembly but never compared with Apple output, because Apple's CLI asserted on every custom pair on the test machine. The 18 presets are fully verified.
- **No decoder or scanner.** This package only generates codes.

## How it works

1. **Normalize** the URL the way `NSURL` does. Path, query and fragment characters outside the URL syntax are percent-encoded. The host must be `[a-z0-9.-]`, with no port or user info.
2. **Compress** with URLCompression's scheme:
   - The host is encoded in one of three formats: a common-TLD Huffman code, an 8-bit fixed TLD index, or the whole host.
   - The path and query use either template mode or non-template mode. Non-template mode is either combined or segmented, with segmented items picked from LEB128, 6-bit fixed, wordbook, or order-2 context Huffman.
   - The frequency tries `h.data`, `spq.data` and `cpq.data` come from Apple's framework.
3. **Codec:**
   - Left-pad to 16 bytes, then pick version 0 or 1 from the significant byte count.
   - Reverse the bytes and XOR each with `0xA5`.
   - Reed-Solomon over GF(256) for gaps and arcs, and over GF(16) for metadata.
   - Optionally invert the gaps, then permute through `kGapsBitsOrderLUT`.
4. **Draw** 128 bits on five rings of 17, 23, 26, 29 and 33 slots. Each `0` slot starts an arc that runs over the following `1` slots. One colour bit per arc chooses foreground or third colour.

`Sources/AppClipCode/Resources/` holds the tables, LUTs and the static SVG logo and badge artwork. They were extracted from Apple's `AppClipCodeGenerator` and `URLCompression.framework`.

## License

The Swift code is MIT licensed (see `LICENSE`). The data and artwork in `Sources/AppClipCode/Resources/`, and the Apple-generated SVGs in `Tests/AppClipCodeTests/Fixtures/apple/`, come from Apple's tools and are not covered by that license.

This project is not affiliated with or endorsed by Apple. App Clip is a trademark of Apple Inc.
