#if canImport(CoreGraphics)
import CoreGraphics
import Foundation
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// A vector App Clip Code: filled shapes in the SVG's coordinate space, ready to
/// draw with Core Graphics or SwiftUI, or to export as PNG or PDF.
///
/// It is built from the same templates as `svg()`. Coordinates are in the SVG `viewBox`,
/// with the origin at the top left and y pointing down. The arcs are stroked into
/// filled outlines, so every shape is a plain fill.
public struct AppClipCodeDrawing: @unchecked Sendable {
    /// Which colour of an `AppClipCodeColors` a shape takes.
    public enum Role: Sendable, Hashable {
        case foreground, background, third, badgeText

        public func color(in colors: AppClipCodeColors) -> RGBColor {
            switch self {
            case .foreground: colors.foreground
            case .background: colors.background
            case .third: colors.third
            case .badgeText: colors.badgeText
            }
        }
    }

    public struct Shape: @unchecked Sendable {
        public var role: Role
        /// A filled path in `viewBox` coordinates (nonzero winding).
        public var path: CGPath
    }

    /// The SVG viewBox: 0 0 800 800, or -50 -50 900 1100 with the badge.
    public let viewBox: CGRect
    /// Back to front.
    public let shapes: [Shape]

    /// Width divided by height.
    public var aspectRatio: CGFloat { viewBox.width / viewBox.height }

    /// The transform from `viewBox` coordinates into `rect`: aspect fit and centred,
    /// in a top-left-origin space such as UIKit, SwiftUI or a flipped `NSView`.
    public func transform(fitting rect: CGRect) -> CGAffineTransform {
        let scale = min(rect.width / viewBox.width, rect.height / viewBox.height)
        let x = rect.midX - viewBox.midX * scale
        let y = rect.midY - viewBox.midY * scale
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y)
    }

    /// Draws into a context whose origin is at the top left (UIKit's `UIGraphicsImageRenderer`,
    /// a flipped `NSView`). For a bottom-left context such as a bare `CGContext` bitmap, flip first
    /// or use `cgImage(width:colors:)`.
    public func draw(in context: CGContext, rect: CGRect, colors: AppClipCodeColors) {
        let t = transform(fitting: rect)
        context.saveGState()
        context.concatenate(t)
        for shape in shapes {
            context.addPath(shape.path)
            context.setFillColor(shape.role.color(in: colors).cgColor)
            context.fillPath(using: .winding)
        }
        context.restoreGState()
    }

    /// The pixel height for a given pixel width, keeping the aspect ratio.
    public func pixelHeight(forWidth width: Int) -> Int {
        Int((CGFloat(width) / aspectRatio).rounded())
    }

    /// A transparent-background sRGB bitmap `width` pixels wide.
    public func cgImage(width: Int, colors: AppClipCodeColors) -> CGImage? {
        let height = pixelHeight(forWidth: width)
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(in: context, rect: CGRect(x: 0, y: 0, width: width, height: height), colors: colors)
        return context.makeImage()
    }

    #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
    /// PNG data, `width` pixels wide, with a transparent background outside the code.
    public func pngData(width: Int, colors: AppClipCodeColors) -> Data? {
        guard let image = cgImage(width: width, colors: colors) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
    #endif

    /// A one-page vector PDF, `width` points wide (the viewBox width by default).
    public func pdfData(width: CGFloat? = nil, colors: AppClipCodeColors) -> Data? {
        let w = width ?? viewBox.width
        var box = CGRect(x: 0, y: 0, width: w, height: w / aspectRatio)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { return nil }
        context.beginPDFPage(nil)
        context.translateBy(x: 0, y: box.height)
        context.scaleBy(x: 1, y: -1)
        draw(in: context, rect: box, colors: colors)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}

extension RGBColor {
    /// The colour in sRGB.
    public var cgColor: CGColor {
        CGColor(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension AppClipCode {
    /// The code as vector shapes, for drawing natively or exporting to PNG or PDF.
    public func drawing(logo: LogoType = .camera, badge: Badge = .badge) -> AppClipCodeDrawing {
        let template = Tables.shared.svgTemplates["\(logo.rawValue)_\(badge.rawValue)"]!
        let markers: (CGAffineTransform) -> [AppClipCodeDrawing.Shape] = { t in
            arcs.map { arc in
                let arcPath = CGMutablePath()
                let center = CGPoint(x: Self.viewBoxSize / 2, y: Self.viewBoxSize / 2)
                let start = arc.startDegrees * .pi / 180
                // Angles grow clockwise on screen because y points down.
                arcPath.addRelativeArc(
                    center: center, radius: arc.radius, startAngle: start,
                    delta: (arc.endDegrees - arc.startDegrees) * .pi / 180
                )
                let outline = arcPath.copy(
                    strokingWithWidth: Self.strokeWidth, lineCap: .round, lineJoin: .miter,
                    miterLimit: 10, transform: t
                )
                return AppClipCodeDrawing.Shape(role: arc.usesThirdColor ? .third : .foreground, path: outline)
            }
        }
        return TemplateInterpreter.interpret(template, markers: markers)
    }

    /// PNG data, `width` pixels wide, with a transparent background outside the code.
    #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
    public func pngData(
        width: Int, colors: AppClipCodeColors = AppClipCodeColors.presets[0],
        logo: LogoType = .camera, badge: Badge = .badge
    ) -> Data? {
        drawing(logo: logo, badge: badge).pngData(width: width, colors: colors)
    }
    #endif

    /// A one-page vector PDF, `width` points wide (800, or 900 with the badge, by default).
    public func pdfData(
        width: CGFloat? = nil, colors: AppClipCodeColors = AppClipCodeColors.presets[0],
        logo: LogoType = .camera, badge: Badge = .badge
    ) -> Data? {
        drawing(logo: logo, badge: badge).pdfData(width: width, colors: colors)
    }

    /// A transparent-background sRGB bitmap `width` pixels wide.
    public func cgImage(
        width: Int, colors: AppClipCodeColors = AppClipCodeColors.presets[0],
        logo: LogoType = .camera, badge: Badge = .badge
    ) -> CGImage? {
        drawing(logo: logo, badge: badge).cgImage(width: width, colors: colors)
    }
}

/// Walks a template's `<svg>`, `<g>`, `<circle>` and `<path>` elements, keeping the
/// transform and fill inherited from enclosing groups.
private final class TemplateInterpreter: NSObject, XMLParserDelegate {
    private struct Context {
        var transform: CGAffineTransform
        var fill: AppClipCodeDrawing.Role?
    }

    private var stack = [Context(transform: .identity, fill: nil)]
    private var viewBox = CGRect(x: 0, y: 0, width: 800, height: 800)
    private var shapes: [AppClipCodeDrawing.Shape] = []
    private let markers: (CGAffineTransform) -> [AppClipCodeDrawing.Shape]

    private init(markers: @escaping (CGAffineTransform) -> [AppClipCodeDrawing.Shape]) {
        self.markers = markers
    }

    static func interpret(
        _ template: String, markers: @escaping (CGAffineTransform) -> [AppClipCodeDrawing.Shape]
    ) -> AppClipCodeDrawing {
        let interpreter = TemplateInterpreter(markers: markers)
        let parser = XMLParser(data: Data(template.utf8))
        parser.delegate = interpreter
        let ok = parser.parse()
        precondition(ok, "App Clip Code template did not parse: \(String(describing: parser.parserError))")
        return AppClipCodeDrawing(viewBox: interpreter.viewBox, shapes: interpreter.shapes)
    }

    private static func role(fromStyle style: String?) -> AppClipCodeDrawing.Role? {
        guard let style, let range = style.range(of: "fill:") else { return nil }
        let value = style[range.upperBound...].prefix { $0 != ";" }
        switch value {
        case "{FG}": return .foreground
        case "{BG}": return .background
        case "{THIRD}": return .third
        case "{TEXT}": return .badgeText
        default: return nil
        }
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String] = [:]
    ) {
        let parent = stack.last!
        var context = parent
        if let t = attributes["transform"] {
            context.transform = SVG.transform(t).concatenating(parent.transform)
        }
        if let role = Self.role(fromStyle: attributes["style"]) {
            context.fill = role
        }
        stack.append(context)

        switch name {
        case "svg":
            var scanner = PathScanner(attributes["viewBox"] ?? "")
            if let x = scanner.number(), let y = scanner.number(), let w = scanner.number(), let h = scanner.number() {
                viewBox = CGRect(x: x, y: y, width: w, height: h)
            }
        case "g" where attributes["id"] == "Markers":
            shapes += markers(context.transform)
        case "circle":
            guard let role = context.fill,
                  let cx = Double(attributes["cx"] ?? ""), let cy = Double(attributes["cy"] ?? ""),
                  let r = Double(attributes["r"] ?? "")
            else { return }
            let path = CGMutablePath()
            path.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r), transform: context.transform)
            shapes.append(.init(role: role, path: path))
        case "path":
            guard let role = context.fill, let d = attributes["d"] else { return }
            let path = CGMutablePath()
            SVG.addPath(d, to: path, transform: context.transform)
            shapes.append(.init(role: role, path: path))
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        stack.removeLast()
    }
}
#endif
