import SwiftUI

/// A photo drawn down by a finger to put its viewer away: it follows, and the
/// black behind it fades. Of its own, as the system's swipe loses to the scroll
/// views the photo lies in.
@Observable
final class PhotoPull {
    /// How far the photo is from its place.
    private(set) var offset = CGSize.zero
    private(set) var scale: CGFloat = 1
    /// How much of the black and the words is gone, from 0 to 1.
    private(set) var fade: CGFloat = 0
    /// Under Reduce Motion the photo stays where it is, and fades with the rest.
    private(set) var photoFade: CGFloat = 0
    /// Let go of to close. No finger holds it any more.
    private var isLeaving = false

    /// Drawn down this far, all of the black is gone.
    private static let whole: CGFloat = 320
    /// Let go beyond this it closes, unless it was on its way back.
    private static let far: CGFloat = 110
    /// A flick closes from a shorter way, in points a second.
    private static let fast: CGFloat = 800
    private static let least: CGFloat = 24

    func follow(_ drag: CGPoint, reduceMotion: Bool) {
        guard !isLeaving else { return }
        let gone = min(1, max(0, drag.y) / Self.whole)
        fade = gone
        guard !reduceMotion else { return photoFade = gone * 0.6 }
        // Up there is nowhere to go, so it gives way less.
        offset = CGSize(width: drag.x, height: drag.y > 0 ? drag.y : drag.y / 4)
        scale = 1 - gone * 0.25
    }

    static func closes(after drag: CGPoint, speed: CGPoint) -> Bool {
        drag.y > far && speed.y > -200 || drag.y > least && speed.y > fast
    }

    /// Not far enough: everything is where it was.
    func springBack() {
        guard !isLeaving else { return }
        withAnimation(Motion.gentle(Motion.arrive)) {
            offset = .zero
            scale = 1
            fade = 0
            photoFade = 0
        }
    }

    /// Closing: the photo fades from where it was let go, a little smaller, and
    /// then `gone` puts the viewer away. The system's zoom would start from the
    /// whole page and pull the photo back up first.
    func letGo(reduceMotion: Bool, gone: @escaping () -> Void) {
        guard !isLeaving else { return }
        isLeaving = true
        withAnimation(Motion.gentle(Motion.quick, reduceMotion: reduceMotion)) {
            if !reduceMotion { scale *= 0.85 }
            fade = 1
            photoFade = 1
        } completion: {
            gone()
        }
    }
}

extension View {
    /// The photo itself. Reads the pull here, so a page isn't made anew at every step of the finger.
    func followsPull(_ pull: PhotoPull, isInFront: Bool) -> some View { modifier(FollowsPull(pull: pull, isInFront: isInFront)) }

    /// What stands around the photo, gone well before the black is.
    func fadesWithPull(_ pull: PhotoPull) -> some View { modifier(FadesWithPull(pull: pull)) }
}

private struct FollowsPull: ViewModifier {
    var pull: PhotoPull
    var isInFront: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(isInFront ? pull.scale : 1)
            .offset(isInFront ? pull.offset : .zero)
            .opacity(isInFront ? 1 - pull.photoFade : 1)
    }
}

private struct FadesWithPull: ViewModifier {
    var pull: PhotoPull

    func body(content: Content) -> some View { content.opacity(1 - min(1, pull.fade * 3)) }
}

/// The viewer's black. What is under the viewer shows through as it fades.
struct PullGround: View {
    var pull: PhotoPull

    var body: some View { Color.black.opacity(1 - pull.fade).ignoresSafeArea() }
}

/// A finger that goes down, and nothing else: sideways belongs to the pages, and
/// two fingers to the zoom.
struct DownwardPan: UIGestureRecognizerRepresentable {
    /// Off while the photo is larger: then a finger moves the photo.
    var isOn: Bool
    var moved: (CGPoint) -> Void
    /// How far it went, and how fast it was. `nil` when something took the finger away.
    var ended: (_ last: (drag: CGPoint, speed: CGPoint)?) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.isOn = isOn
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { context.coordinator.isOn = isOn }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let drag = context.converter.localTranslation ?? .zero
        switch pan.state {
        case .began, .changed: moved(drag)
        case .ended: ended((drag, context.converter.localVelocity ?? .zero))
        case .cancelled, .failed: ended(nil)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isOn = true

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard isOn, let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            return speed.y > abs(speed.x)
        }

        /// The pages and the system's own way of closing wait until this one has
        /// said no, which it does as soon as the finger goes another way. The
        /// photo's own pans, for its tilt and for moving it when larger, don't.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && !(other.view is ZoomView)
        }
    }
}
