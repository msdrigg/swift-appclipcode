import AppClipCode
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif

let usage = """
    usage:
      appclipcode generate --url URL (--index 0-17 | --foreground HEX --background HEX (--third HEX | --reference-colors PATH))
                           [--type cam|nfc] [--logo none|badge] [--width PIXELS] --output FILE.svg|.png|.pdf
                           [--center-image FILE [--center-padding 0-1] [--center-fit]]
                           (.png and .pdf need Core Graphics; --width defaults to 800, or 900 with the badge.
                            --center-image replaces the camera/NFC glyph with a PNG, JPEG or SVG; not Apple-sanctioned)
      appclipcode bits URL
      appclipcode templates
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail(usage) }
args.removeFirst()

switch command {
case "templates":
    for (i, c) in AppClipCodeColors.presets.enumerated() {
        print("Index: \(i) Foreground: \(c.foreground.hex.dropFirst().uppercased()) Background: \(c.background.hex.dropFirst().uppercased()) Third: \(c.third.hex.dropFirst().uppercased())")
    }

case "bits":
    guard let url = args.first else { fail(usage) }
    do {
        let code = try AppClipCode(url: url)
        print(code.url)
        print("\(code.compressedBits.count) bits: " + code.compressedBits.map { $0 ? "1" : "0" }.joined())
    } catch { fail("\(error)") }

case "generate":
    var options: [String: String] = [:]
    let aliases = ["-u": "--url", "-i": "--index", "-f": "--foreground", "-b": "--background",
                   "-t": "--type", "-l": "--logo", "-o": "--output", "-w": "--width"]
    var i = 0
    let flags: Set<String> = ["--center-fit"]
    while i < args.count {
        let key = aliases[args[i]] ?? args[i]
        if flags.contains(key) {
            options[key] = "1"
            i += 1
            continue
        }
        guard key.hasPrefix("--"), i + 1 < args.count else { fail(usage) }
        options[key] = args[i + 1]
        i += 2
    }
    guard let url = options["--url"], let output = options["--output"] else { fail(usage) }
    guard let logo = AppClipCode.LogoType(rawValue: options["--type"] ?? "cam") else { fail("--type must be cam or nfc") }
    guard let badge = AppClipCode.Badge(rawValue: options["--logo"] ?? "badge") else { fail("--logo must be none or badge") }

    let colors: AppClipCodeColors
    if let index = options["--index"] {
        guard let n = Int(index), AppClipCodeColors.presets.indices.contains(n) else { fail("index must be 0-17") }
        colors = AppClipCodeColors.presets[n]
    } else if let fg = options["--foreground"].flatMap(RGBColor.init(hex:)),
              let bg = options["--background"].flatMap(RGBColor.init(hex:))
    {
        if let third = options["--third"].flatMap(RGBColor.init(hex:)) {
            colors = AppClipCodeColors(foreground: fg, background: bg, third: third)
        } else if let path = options["--reference-colors"] {
            #if canImport(SQLite3)
            do { colors = try AppClipCodeColors(foreground: fg, background: bg, referenceDatabase: URL(fileURLWithPath: path)) }
            catch { fail("\(error)") }
            #else
            fail("--reference-colors needs SQLite3")
            #endif
        } else {
            fail("custom colours need --third or --reference-colors")
        }
    } else {
        fail("give --index, or --foreground and --background")
    }

    do {
        let code = try AppClipCode(url: url)
        let outputURL = URL(fileURLWithPath: output)
        let width = options["--width"].flatMap(Int.init)
        let centerFile = options["--center-image"].map { URL(fileURLWithPath: $0) }
        let centerData = try centerFile.map { try Data(contentsOf: $0) }
        let padding = options["--center-padding"].flatMap(Double.init) ?? 0
        let fit = options["--center-fit"] != nil
        let data: Data?
        switch outputURL.pathExtension.lowercased() {
        case "png", "pdf":
            #if canImport(CoreGraphics) && canImport(ImageIO)
            var center: AppClipCodeCenter?
            if let centerData {
                guard let source = CGImageSourceCreateWithData(centerData as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
                else { fail("could not read --center-image as a bitmap (PNG, JPEG, ...)") }
                center = .image(image, contentMode: fit ? .fit : .fill, padding: padding)
            }
            if outputURL.pathExtension.lowercased() == "png" {
                let w = width ?? (badge == .badge ? 900 : 800)
                data = center.map { code.pngData(width: w, colors: colors, badge: badge, center: $0) }
                    ?? code.pngData(width: w, colors: colors, logo: logo, badge: badge)
            } else {
                let w = width.map { CGFloat($0) }
                data = center.map { code.pdfData(width: w, colors: colors, badge: badge, center: $0) }
                    ?? code.pdfData(width: w, colors: colors, logo: logo, badge: badge)
            }
            #else
            fail("PNG and PDF output need Core Graphics")
            #endif
        default:
            if let centerData, let centerFile {
                let mime = switch centerFile.pathExtension.lowercased() {
                case "jpg", "jpeg": "image/jpeg"
                case "svg": "image/svg+xml"
                case "gif": "image/gif"
                case "webp": "image/webp"
                default: "image/png"
                }
                data = Data(code.svg(colors: colors, badge: badge, centerImage: centerData, mimeType: mime,
                                     fill: !fit, padding: padding).utf8)
            } else {
                data = Data(code.svg(colors: colors, logo: logo, badge: badge).utf8)
            }
        }
        guard let data else { fail("rendering failed") }
        try data.write(to: outputURL)
        print("App Clip Code successfully generated.")
    } catch { fail("\(error)") }

default:
    fail(usage)
}
