import AppClipCode
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

let usage = """
    usage:
      appclipcode generate --url URL (--index 0-17 | --foreground HEX --background HEX (--third HEX | --reference-colors PATH))
                           [--type cam|nfc] [--logo none|badge] [--width PIXELS] --output FILE.svg|.png|.pdf
                           (.png and .pdf need Core Graphics; --width defaults to 800, or 900 with the badge)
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
    while i < args.count {
        let key = aliases[args[i]] ?? args[i]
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
        let data: Data?
        switch outputURL.pathExtension.lowercased() {
        case "png":
            #if canImport(CoreGraphics)
            data = code.pngData(width: width ?? (badge == .badge ? 900 : 800), colors: colors, logo: logo, badge: badge)
            #else
            fail("PNG output needs Core Graphics")
            #endif
        case "pdf":
            #if canImport(CoreGraphics)
            data = code.pdfData(width: width.map { CGFloat($0) }, colors: colors, logo: logo, badge: badge)
            #else
            fail("PDF output needs Core Graphics")
            #endif
        default:
            data = Data(code.svg(colors: colors, logo: logo, badge: badge).utf8)
        }
        guard let data else { fail("rendering failed") }
        try data.write(to: outputURL)
        print("App Clip Code successfully generated.")
    } catch { fail("\(error)") }

default:
    fail(usage)
}
