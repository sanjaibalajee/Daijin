import SwiftUI

/// A sideways drag over things that can also be tapped. UIKit's pan ends exactly
/// once, takes the finger away from what it came down on, and leaves up and down
/// to the page.
struct SidewaysPan: UIGestureRecognizerRepresentable {
    /// Where the finger is.
    var moved: (CGPoint) -> Void = { _ in }
    /// How far it went, to the right when positive.
    var ended: (CGFloat) -> Void = { _ in }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed: moved(context.converter.localLocation)
        case .ended: ended(context.converter.localTranslation?.x ?? 0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > 2 * abs(speed.y)
        }
    }
}
