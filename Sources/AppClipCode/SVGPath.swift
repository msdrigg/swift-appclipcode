#if canImport(CoreGraphics)
import CoreGraphics
import Foundation

/// The subset of SVG used by the App Clip Code templates: path data, `translate`/`scale`/
/// `rotate`/`matrix` transforms and inline `fill` styles.
enum SVG {
    /// Parses SVG path data into `path`, transforming every point by `transform`.
    static func addPath(_ data: String, to path: CGMutablePath, transform t: CGAffineTransform) {
        var scanner = PathScanner(data)
        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastControl: CGPoint?   // reflected by S/s and T/t
        var lastCommand: Character = " "
        var command: Character = " "

        func move(_ p: CGPoint) { path.move(to: p, transform: t); current = p; subpathStart = p }
        func line(_ p: CGPoint) { path.addLine(to: p, transform: t); current = p }
        func cubic(_ c1: CGPoint, _ c2: CGPoint, _ p: CGPoint) {
            path.addCurve(to: p, control1: c1, control2: c2, transform: t)
            current = p
            lastControl = c2
        }
        func quad(_ c: CGPoint, _ p: CGPoint) {
            path.addQuadCurve(to: p, control: c, transform: t)
            current = p
            lastControl = c
        }

        while !scanner.atEnd {
            if let c = scanner.command() {
                command = c
            } else if command == " " {
                return
            }
            let relative = command.isLowercase
            let base = relative ? current : .zero
            func point() -> CGPoint? {
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                return CGPoint(x: base.x + x, y: base.y + y)
            }
            var keepControl = false
            switch command.lowercased().first! {
            case "m":
                guard let p = point() else { return }
                move(p)
                command = relative ? "l" : "L"   // later pairs are implicit line-tos
            case "l":
                guard let p = point() else { return }
                line(p)
            case "h":
                guard let x = scanner.number() else { return }
                line(CGPoint(x: relative ? current.x + x : x, y: current.y))
            case "v":
                guard let y = scanner.number() else { return }
                line(CGPoint(x: current.x, y: relative ? current.y + y : y))
            case "c":
                guard let c1 = point(), let c2 = point(), let p = point() else { return }
                cubic(c1, c2, p)
                keepControl = true
            case "s":
                guard let c2 = point(), let p = point() else { return }
                let c1 = "cCsS".contains(lastCommand) && lastControl != nil
                    ? CGPoint(x: 2 * current.x - lastControl!.x, y: 2 * current.y - lastControl!.y) : current
                cubic(c1, c2, p)
                keepControl = true
            case "q":
                guard let c = point(), let p = point() else { return }
                quad(c, p)
                keepControl = true
            case "t":
                guard let p = point() else { return }
                let c = "qQtT".contains(lastCommand) && lastControl != nil
                    ? CGPoint(x: 2 * current.x - lastControl!.x, y: 2 * current.y - lastControl!.y) : current
                quad(c, p)
                keepControl = true
            case "a":
                guard let rx = scanner.number(), let ry = scanner.number(), let rotation = scanner.number(),
                      let large = scanner.flag(), let sweep = scanner.flag(), let p = point()
                else { return }
                addArc(to: path, from: current, to: p, rx: rx, ry: ry, rotationDegrees: rotation,
                       largeArc: large, sweep: sweep, transform: t)
                current = p
            case "z":
                path.closeSubpath()
                current = subpathStart
            default:
                return
            }
            if !keepControl { lastControl = nil }
            lastCommand = command
            if command == "z" || command == "Z" { command = " " }
        }
    }

    /// SVG endpoint arc (F.6.5 of the SVG spec), drawn as cubic Béziers of at most 90°.
    static func addArc(
        to path: CGMutablePath, from p0: CGPoint, to p1: CGPoint, rx rxIn: CGFloat, ry ryIn: CGFloat,
        rotationDegrees: CGFloat, largeArc: Bool, sweep: Bool, transform t: CGAffineTransform
    ) {
        var rx = abs(rxIn), ry = abs(ryIn)
        guard rx > 0, ry > 0, p0 != p1 else {
            path.addLine(to: p1, transform: t)
            return
        }
        let phi = rotationDegrees * .pi / 180
        let (cosPhi, sinPhi) = (cos(phi), sin(phi))
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { rx *= lambda.squareRoot(); ry *= lambda.squareRoot() }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coef = (max(0, num) / den).squareRoot()
        if largeArc == sweep { coef = -coef }
        let cxp = coef * rx * y1 / ry
        let cyp = -coef * ry * x1 / rx
        let cx = cosPhi * cxp - sinPhi * cyp + (p0.x + p1.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (p0.y + p1.y) / 2

        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let theta1 = angle(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var delta = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }

        let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / CGFloat(segments)
        let k = 4.0 / 3.0 * tan(step / 4)
        func onEllipse(_ a: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * cos(a) * cosPhi - ry * sin(a) * sinPhi,
                    y: cy + rx * cos(a) * sinPhi + ry * sin(a) * cosPhi)
        }
        func derivative(_ a: CGFloat) -> CGPoint {
            CGPoint(x: -rx * sin(a) * cosPhi - ry * cos(a) * sinPhi,
                    y: -rx * sin(a) * sinPhi + ry * cos(a) * cosPhi)
        }
        var a = theta1
        for i in 0..<segments {
            let b = a + step
            let pa = onEllipse(a), da = derivative(a)
            let pb = i == segments - 1 ? p1 : onEllipse(b)
            let db = derivative(b)
            path.addCurve(
                to: pb,
                control1: CGPoint(x: pa.x + k * da.x, y: pa.y + k * da.y),
                control2: CGPoint(x: pb.x - k * db.x, y: pb.y - k * db.y),
                transform: t
            )
            a = b
        }
    }

    /// Parses an SVG `transform` attribute.
    static func transform(_ text: String) -> CGAffineTransform {
        var result = CGAffineTransform.identity
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "("), let close = rest.firstIndex(of: ")") {
            let name = rest[..<open].trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ",")))
            var scanner = PathScanner(String(rest[rest.index(after: open)..<close]))
            var v: [CGFloat] = []
            while let n = scanner.number() { v.append(n) }
            let m: CGAffineTransform
            switch (name, v.count) {
            case ("translate", 1): m = CGAffineTransform(translationX: v[0], y: 0)
            case ("translate", 2): m = CGAffineTransform(translationX: v[0], y: v[1])
            case ("scale", 1): m = CGAffineTransform(scaleX: v[0], y: v[0])
            case ("scale", 2): m = CGAffineTransform(scaleX: v[0], y: v[1])
            case ("rotate", 1): m = CGAffineTransform(rotationAngle: v[0] * .pi / 180)
            case ("rotate", 3):
                m = CGAffineTransform(translationX: -v[1], y: -v[2])
                    .concatenating(CGAffineTransform(rotationAngle: v[0] * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: v[1], y: v[2]))
            case ("matrix", 6): m = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
            default: m = .identity
            }
            // "A B" applies B first, then A.
            result = m.concatenating(result)
            rest = rest[rest.index(after: close)...]
        }
        return result
    }
}

/// Tokenizes SVG number lists: `1.5-2`, `.5.5`, `1e-3` and comma or space separators.
struct PathScanner {
    private let chars: [UInt8]
    private var i = 0

    init(_ text: String) { chars = Array(text.utf8) }

    private mutating func skipSeparators() {
        while i < chars.count, chars[i] == 0x20 || chars[i] == 0x2C || chars[i] == 0x0A || chars[i] == 0x0D || chars[i] == 0x09 {
            i += 1
        }
    }

    var atEnd: Bool {
        mutating get { skipSeparators(); return i >= chars.count }
    }

    mutating func command() -> Character? {
        skipSeparators()
        guard i < chars.count else { return nil }
        let c = chars[i]
        let isLetter = (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)
        guard isLetter, c != 0x65, c != 0x45 else { return nil }   // not an exponent 'e'
        i += 1
        return Character(UnicodeScalar(c))
    }

    /// Arc flags may be packed without separators (`a1 1 0 01 2 2`).
    mutating func flag() -> Bool? {
        skipSeparators()
        guard i < chars.count, chars[i] == 0x30 || chars[i] == 0x31 else { return nil }
        defer { i += 1 }
        return chars[i] == 0x31
    }

    mutating func number() -> CGFloat? {
        skipSeparators()
        let start = i
        if i < chars.count, chars[i] == 0x2B || chars[i] == 0x2D { i += 1 }
        var digits = false, dot = false
        while i < chars.count {
            let c = chars[i]
            if c >= 0x30 && c <= 0x39 { digits = true; i += 1 }
            else if c == 0x2E && !dot { dot = true; i += 1 }
            else { break }
        }
        if digits, i < chars.count, chars[i] == 0x65 || chars[i] == 0x45 {
            var j = i + 1
            if j < chars.count, chars[j] == 0x2B || chars[j] == 0x2D { j += 1 }
            if j < chars.count, chars[j] >= 0x30 && chars[j] <= 0x39 {
                i = j
                while i < chars.count, chars[i] >= 0x30 && chars[i] <= 0x39 { i += 1 }
            }
        }
        guard digits, let value = Double(String(decoding: chars[start..<i], as: UTF8.self)) else {
            i = start
            return nil
        }
        return CGFloat(value)
    }
}
#endif
