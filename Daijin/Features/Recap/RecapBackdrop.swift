import DaijinCore
import SwiftUI

/// What a page of a recap stands in: the colors of its photo, far out of focus and
/// dimmed so that white words read on them, or soft light in the page's own color
/// where it has none.
struct RecapBackdrop: View {
    var photo: Moment?
    var tint: Tint
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let strength = contrast == .increased ? 0.12 : 0.3
        Color.black.overlay {
            if let photo {
                GeometryReader { screen in
                    // Small, and made large: out of focus nobody sees the difference.
                    MomentPhoto(moment: photo, place: "", radius: 0)
                        .frame(width: 72, height: 96)
                        .blur(radius: 7, opaque: true)
                        .saturation(1.5)
                        .scaleEffect(max(screen.size.width / 72, screen.size.height / 96) * 1.2)
                        .position(x: screen.size.width / 2, y: screen.size.height / 2)
                }
                .opacity(strength)
            } else {
                let color = tint.color
                MeshGradient(
                    width: 3, height: 3,
                    points: [[0, 0], [0.6, 0], [1, 0], [0, 0.4], [0.35, 0.55], [1, 0.6], [0, 1], [0.5, 1], [1, 1]],
                    colors: [color, color.opacity(0.7), .black, color.opacity(0.4), color.opacity(0.8), color.opacity(0.2), .black, color.opacity(0.3), color.opacity(0.7)]
                )
                .opacity(strength * 1.2)
            }
        }
        .clipped()
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
