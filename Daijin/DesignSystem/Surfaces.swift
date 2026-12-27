import SwiftUI

extension View {
    /// Liquid Glass on iOS 26 and later, a standard material before that.
    ///
    /// - Parameters:
    ///   - isInteractive: For a control: the glass answers the finger.
    ///   - tint: Colored glass, for what stands out for a reason: a payment that
    ///     waits for its photo, today's pick. Most glass has none.
    @ViewBuilder
    func floatingSurface(in shape: some InsettableShape = .capsule, isInteractive: Bool = false, tint: Tint? = nil) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.tint(tint?.color.opacity(0.32)).interactive(isInteractive), in: shape)
        } else {
            background(tint?.soft ?? .clear, in: shape)
                .background(.regularMaterial, in: shape)
                .overlay { shape.strokeBorder(.separator) }
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
    }

    /// Names a piece of glass inside a `GlassGroup`, so that one flows out of the
    /// other when it comes or goes. Before iOS 26 it does nothing.
    @ViewBuilder
    func flows(_ id: some Hashable & Sendable, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26, *) { glassEffectID(id, in: namespace) } else { self }
    }

    /// The one main action on a screen.
    func prominentAction(_ color: Color = .persimmon, ink: Color = .onAccent) -> some View {
        modifier(ProminentAction(color: color, ink: ink))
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

    /// The same, only where the page asks something. A form has its Save at the top.
    @ViewBuilder
    func asks(_ isQuestion: Bool, @ViewBuilder _ action: () -> some View) -> some View {
        if isQuestion { bottomAction(action) } else { self }
    }

    /// A sheet that leaves the map showing above it. Where there is glass the
    /// system draws the sheet on it; before that it stands on the page's colour.
    @ViewBuilder
    func groundedSheet() -> some View {
        if #available(iOS 26, *) {
            self
        } else {
            presentationBackground(Color.ground)
        }
    }

    /// For a `Map` on a page with tabs: it gives its tab a bar of its own, and with it
    /// red counts. This hands the bar back.
    func leavesTabBarAlone() -> some View { toolbarBackgroundVisibility(.automatic, for: .tabBar) }

    /// Lets the tab bar shrink while reading, where the system supports it. A page
    /// with nothing to scroll passes `false`, or the bar would stay as it was left.
    @ViewBuilder
    func minimizesTabBar(_ minimizes: Bool = true) -> some View {
        if #available(iOS 26, *) {
            tabBarMinimizeBehavior(minimizes ? .onScrollDown : .never)
        } else {
            self
        }
    }
}

private struct ProminentAction: ViewModifier {
    var color: Color
    var ink: Color
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        // The system turns the button gray while it can't be tapped, and dark ink on
        // that gray couldn't be read.
        let ink = isEnabled ? ink : Color.secondaryInk
        if #available(iOS 26, *) {
            content.buttonStyle(.glassProminent).tint(color).foregroundStyle(ink)
        } else {
            content.buttonStyle(.borderedProminent).tint(color).foregroundStyle(ink)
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

/// Lets neighbouring glass controls share one sheet of glass, where there is glass.
struct GlassGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: Space.small) { content }
        } else {
            content
        }
    }
}
