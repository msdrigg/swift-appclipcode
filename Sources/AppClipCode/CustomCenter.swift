#if canImport(CoreGraphics)
import CoreGraphics
import Foundation

/// What to put in the middle of the code in place of Apple's camera or NFC glyph.
///
/// ```swift
/// let png = code.pngData(width: 1024, colors: .presets[12], center: .image(logo, padding: 0.18))
/// ```
///
/// The rings are unchanged. Apple's App Clip Code guidelines only allow the camera and
/// NFC glyphs, and whether iOS still recognises a code with a custom centre is not verified.
public struct AppClipCodeCenter: @unchecked Sendable {
    public enum ContentMode: Sendable, Hashable {
        /// Scale to fill the circle, cropping the overflow.
        case fill
        /// Scale to fit inside the circle's bounding square.
        case fit
    }

    /// An image placed in the centre disc.
    public struct Image: @unchecked Sendable {
        public var image: CGImage
        public var contentMode: ContentMode
        /// Margin between the disc edge and the image, as a fraction of the disc radius (0 to 1).
        public var padding: CGFloat
        /// Clip the image to a circle. Turn it off for a transparent icon that should keep its shape.
        public var clipsToCircle: Bool

        /// The square the image is laid out in, inset from `disc` by `padding`.
        public func frame(in disc: CGRect) -> CGRect {
            let inset = disc.width / 2 * min(max(padding, 0), 1)
            return disc.insetBy(dx: inset, dy: inset)
        }

        /// Draws into a top-left-origin context, in the same space as `disc`.
        func draw(in context: CGContext, disc: CGRect) {
            let box = frame(in: disc)
            guard box.width > 0 else { return }
            let (w, h) = (CGFloat(image.width), CGFloat(image.height))
            let scale = contentMode == .fill ? max(box.width / w, box.height / h) : min(box.width / w, box.height / h)
            let size = CGSize(width: w * scale, height: h * scale)
            let rect = CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height)
            context.saveGState()
            if clipsToCircle || contentMode == .fill {
                context.addEllipse(in: box)
                context.clip()
            }
            // CGContext.draw puts the image's top at maxY; flip so it appears upright.
            context.translateBy(x: 0, y: rect.minY + rect.maxY)
            context.scaleBy(x: 1, y: -1)
            context.interpolationQuality = .high
            context.draw(image, in: rect)
            context.restoreGState()
        }
    }

    /// The colour filling the centre disc, or nil to let the code's background show through.
    public var discRole: AppClipCodeDrawing.Role?
    public var image: Image?

    public init(discRole: AppClipCodeDrawing.Role? = .foreground, image: Image? = nil) {
        self.discRole = discRole
        self.image = image
    }

    /// An image on a disc of the code's foreground colour, like Apple's glyphs.
    public static func image(
        _ image: CGImage, contentMode: ContentMode = .fill, padding: CGFloat = 0,
        clipsToCircle: Bool = true, disc: AppClipCodeDrawing.Role? = .foreground
    ) -> AppClipCodeCenter {
        AppClipCodeCenter(discRole: disc, image: Image(image: image, contentMode: contentMode, padding: padding, clipsToCircle: clipsToCircle))
    }

    /// Only the disc, for drawing your own content on top (`AppClipCodeView` does this).
    public static func disc(_ role: AppClipCodeDrawing.Role? = .foreground) -> AppClipCodeCenter {
        AppClipCodeCenter(discRole: role)
    }
}

extension AppClipCode {
    #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
    /// PNG data with a custom centre, `width` pixels wide.
    public func pngData(
        width: Int, colors: AppClipCodeColors = AppClipCodeColors.presets[0],
        badge: Badge = .badge, center: AppClipCodeCenter
    ) -> Data? {
        drawing(badge: badge, center: center).pngData(width: width, colors: colors)
    }
    #endif

    /// A one-page PDF with a custom centre. The rings stay vector; an image centre is embedded as a bitmap.
    public func pdfData(
        width: CGFloat? = nil, colors: AppClipCodeColors = AppClipCodeColors.presets[0],
        badge: Badge = .badge, center: AppClipCodeCenter
    ) -> Data? {
        drawing(badge: badge, center: center).pdfData(width: width, colors: colors)
    }

    /// A bitmap with a custom centre, `width` pixels wide.
    public func cgImage(
        width: Int, colors: AppClipCodeColors = AppClipCodeColors.presets[0],
        badge: Badge = .badge, center: AppClipCodeCenter
    ) -> CGImage? {
        drawing(badge: badge, center: center).cgImage(width: width, colors: colors)
    }
}
#endif
