import AppKit
import SwiftUI

struct LauncherIconView: View {
    let image: NSImage
    let size: CGFloat
    var cornerRadius: CGFloat = 0

    /// Matches the rounded-square treatment applied to web icons.
    static func webCornerRadius(for size: CGFloat) -> CGFloat {
        size * 0.18
    }

    @ViewBuilder
    var body: some View {
        if cornerRadius > 0 {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: cornerRadius,
                        style: .continuous
                    )
                )
        } else {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        }
    }
}
