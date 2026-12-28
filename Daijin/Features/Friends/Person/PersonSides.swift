import SwiftUI

/// "Journal  Cities  Together": plain words, the one in front in black. They
/// stay under the bar while their page scrolls.
struct PersonSides: View {
    var sides: [PersonSide]
    var side: PersonSide
    /// The height of the bar above, which is filled along once the words stand under it.
    var top: CGFloat
    var isPinned: Bool
    var pick: (PersonSide) -> Void

    var body: some View {
        ScrollViewReader { reader in
            // Larger words than fit move aside for the one picked.
            ScrollView(.horizontal) {
                HStack(spacing: Space.large) {
                    ForEach(sides) { one in
                        let isOn = one == side
                        Button { pick(one) } label: {
                            Text(one.rawValue)
                                .type(.title)
                                .foregroundStyle(isOn ? Color.primary : Color.secondaryInk)
                                .frame(minWidth: Row.target, minHeight: Row.height, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? [.isSelected, .isHeader] : [])
                        .accessibilityIdentifier("person-side-\(one)")
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .contentMargins(.horizontal, Space.page, for: .scrollContent)
            .onChange(of: side) { _, side in withAnimation(Motion.gentle(Motion.move)) { reader.scrollTo(side) } }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background {
            // Only then: over the map it would cover what it has just left.
            if isPinned { Color.ground.padding(.top, -top) }
        }
    }
}

/// A swipe from one page to the next. What scrolls sideways by itself, such as
/// a town's photos, and the swipe back from the screen's edge come first.
struct PageSwipe: UIGestureRecognizerRepresentable {
    var canGoBack: Bool
    var canGoOn: Bool
    /// -1 for the page before, 1 for the one after.
    var turn: (Int) -> Void

    /// How far a slow finger has to go, and how fast a short flick has to be.
    private static let far: CGFloat = 60
    private static let fast: CGFloat = 500

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        update(context.coordinator)
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { update(context.coordinator) }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard pan.state == .ended else { return }
        let way = pan.translation(in: pan.view).x, speed = pan.velocity(in: pan.view).x
        guard abs(way) > Self.far || abs(speed) > Self.fast && way * speed > 0 else { return }
        turn(way < 0 ? 1 : -1)
    }

    private func update(_ coordinator: Coordinator) {
        coordinator.canGoBack = canGoBack
        coordinator.canGoOn = canGoOn
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var canGoBack = false
        var canGoOn = false

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            guard abs(speed.x) > 2 * abs(speed.y) else { return false }
            // On the first page a swipe to the right is the way back out.
            return speed.x > 0 ? canGoBack : canGoOn
        }

        /// A swipe anywhere on the page leads out of it, on iOS 26. Not from the second
        /// page on: there it is the way to the one before.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard #available(iOS 26, *), let view = recognizer.view else { return false }
            let navigation = sequence(first: view as UIResponder, next: \.next).lazy.compactMap { $0 as? UINavigationController }.first
            return navigation.map { $0.interactiveContentPopGestureRecognizer === other } ?? false
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            if other is UIScreenEdgePanGestureRecognizer { return true }
            guard let scroll = other.view as? UIScrollView, other === scroll.panGestureRecognizer else { return false }
            return scroll.contentSize.width > scroll.bounds.width + 1
        }
    }
}

extension View {
    /// Rows of a page that itself runs from edge to edge.
    func inPage() -> some View {
        padding(.horizontal, Space.page)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}
