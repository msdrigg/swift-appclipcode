#if canImport(SwiftUI) && canImport(CoreGraphics)
import SwiftUI

/// Draws an App Clip Code as vectors at any size, keeping its aspect ratio.
///
/// ```swift
/// let code = try AppClipCode(url: "https://example.com/menu?p=7")
///
/// AppClipCodeView(code, colors: .presets[12])
///     .frame(width: 200)
///
/// // Any view in the middle instead of Apple's glyph, clipped to the centre disc:
/// AppClipCodeView(code, colors: .presets[12]) {
///     Image("Logo").resizable().scaledToFill()
/// }
/// ```
///
/// Apple's guidelines only allow the camera and NFC glyphs, and whether iOS still
/// recognises a code with a custom centre is not verified.
public struct AppClipCodeView<Center: View>: View {
    private let drawing: AppClipCodeDrawing
    private let colors: AppClipCodeColors
    private let padding: CGFloat
    private let center: Center?

    /// The code with Apple's camera or NFC glyph.
    public init(
        _ code: AppClipCode,
        colors: AppClipCodeColors = AppClipCodeColors.presets[0],
        logo: AppClipCode.LogoType = .camera,
        badge: AppClipCode.Badge = .badge
    ) where Center == EmptyView {
        self.init(drawing: code.drawing(logo: logo, badge: badge), colors: colors)
    }

    /// Draws a prepared drawing, including one made with `drawing(badge:center:)`.
    public init(drawing: AppClipCodeDrawing, colors: AppClipCodeColors = AppClipCodeColors.presets[0]) where Center == EmptyView {
        self.drawing = drawing
        self.colors = colors
        self.padding = 0
        self.center = nil
    }

    /// The code with your own view in the centre disc.
    ///
    /// - Parameters:
    ///   - disc: the colour role of the disc behind `center`; nil lets the code's background show.
    ///   - padding: margin between the disc edge and `center`, as a fraction of the disc radius (0 to 1).
    ///   - center: laid out in a square inside the disc and clipped to a circle.
    public init(
        _ code: AppClipCode,
        colors: AppClipCodeColors = AppClipCodeColors.presets[0],
        badge: AppClipCode.Badge = .badge,
        disc: AppClipCodeDrawing.Role? = .foreground,
        padding: CGFloat = 0,
        @ViewBuilder center: () -> Center
    ) {
        self.drawing = code.drawing(badge: badge, center: .disc(disc))
        self.colors = colors
        self.padding = min(max(padding, 0), 1)
        self.center = center()
    }

    public var body: some View {
        Canvas { context, size in
            let t = drawing.transform(fitting: CGRect(origin: .zero, size: size))
            for shape in drawing.shapes {
                context.fill(
                    Path(shape.path).applying(t),
                    with: .color(Color(cgColor: shape.role.color(in: colors).cgColor))
                )
            }
        }
        .overlay {
            if let center {
                GeometryReader { proxy in
                    let t = drawing.transform(fitting: CGRect(origin: .zero, size: proxy.size))
                    let disc = drawing.centerDisc.applying(t)
                    let box = disc.insetBy(dx: disc.width / 2 * padding, dy: disc.width / 2 * padding)
                    center
                        .frame(width: box.width, height: box.height)
                        .clipShape(Circle())
                        .position(x: box.midX, y: box.midY)
                }
            }
        }
        .aspectRatio(drawing.aspectRatio, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(Text("App Clip Code"))
        .accessibilityAddTraits(.isImage)
    }
}
#endif
