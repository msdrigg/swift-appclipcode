#if canImport(SwiftUI) && canImport(CoreGraphics)
import SwiftUI

/// Draws an App Clip Code as vectors at any size, keeping its aspect ratio.
///
/// ```swift
/// AppClipCodeView(try AppClipCode(url: "https://example.com/menu?p=7"), colors: .presets[12])
///     .frame(width: 200)
/// ```
public struct AppClipCodeView: View {
    private let drawing: AppClipCodeDrawing
    private let colors: AppClipCodeColors

    public init(
        _ code: AppClipCode,
        colors: AppClipCodeColors = AppClipCodeColors.presets[0],
        logo: AppClipCode.LogoType = .camera,
        badge: AppClipCode.Badge = .badge
    ) {
        self.init(drawing: code.drawing(logo: logo, badge: badge), colors: colors)
    }

    public init(drawing: AppClipCodeDrawing, colors: AppClipCodeColors = AppClipCodeColors.presets[0]) {
        self.drawing = drawing
        self.colors = colors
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
        .aspectRatio(drawing.aspectRatio, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(Text("App Clip Code"))
        .accessibilityAddTraits(.isImage)
    }
}
#endif
