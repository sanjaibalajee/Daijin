import SwiftUI

extension View {
    /// Liquid Glass on iOS 26 and later, a standard material before that.
    @ViewBuilder
    func floatingSurface(in shape: some InsettableShape = .capsule) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay { shape.strokeBorder(.separator) }
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
    }

    /// The one main action on a screen.
    @ViewBuilder
    func prominentAction(_ color: Color = .primary, ink: Color = .ground) -> some View {
        if #available(iOS 26, *) {
            buttonStyle(.glassProminent).tint(color).foregroundStyle(ink)
        } else {
            buttonStyle(.borderedProminent).tint(color).foregroundStyle(ink)
        }
    }

    /// Pins the main action below scrolling content, which never shows behind it.
    ///
    /// - Parameter floats: Over a map or a photo, where a slab in the page's color
    ///   would cover content. The action then stands on its own glass.
    func bottomAction(floats: Bool = false, @ViewBuilder _ action: () -> some View) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            action()
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.small)
                .frame(maxWidth: .infinity)
                .background(floats ? Color.clear : Color.ground)
        }
    }

    /// Lets the tab bar shrink while reading, where the system supports it.
    @ViewBuilder
    func minimizesTabBar() -> some View {
        if #available(iOS 26, *) {
            tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}

/// Dims and settles slightly while pressed.
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.5 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(Motion.gentle(Motion.quick, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}
