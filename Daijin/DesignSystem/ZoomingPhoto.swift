import SwiftUI
import UIKit

/// Something that can be pinched larger, or tapped twice, and then moved
/// around. A scroll view of its own, so that a finger on a large photo moves
/// the photo, at its edge the pages, and never closes the viewer by mistake.
///
/// At its own size it has weight: held off its middle and dragged, it hangs back
/// a little around the finger, whatever else the drag does.
struct Zooming<Content: View>: UIViewRepresentable {
    @Binding var isZoomed: Bool
    /// Paged away, it goes back to its own size.
    var isInFront: Bool
    /// It swung, was let go of, and lies straight again.
    var settled: () -> Void = {}
    @ViewBuilder var content: Content

    func makeUIView(context: Context) -> ZoomView {
        let view = ZoomView(UIHostingController(rootView: AnyView(content)))
        view.onZoom = { zoomed in if isZoomed != zoomed { isZoomed = zoomed } }
        view.onSettle = settled
        view.isInFront = isInFront
        return view
    }

    func updateUIView(_ view: ZoomView, context: Context) {
        view.host.rootView = AnyView(content)
        view.onZoom = { zoomed in if isZoomed != zoomed { isZoomed = zoomed } }
        view.onSettle = settled
        view.isInFront = isInFront
        if !isInFront { view.reset(animated: false) }
    }
}

final class ZoomView: UIScrollView, UIScrollViewDelegate {
    let host: UIHostingController<AnyView>
    var onZoom: (Bool) -> Void = { _ in }
    var onSettle: () -> Void = {}
    var isInFront = true
    /// What the pinch makes larger. The photo lies in it, and only the photo
    /// tilts, so neither ever undoes the other.
    private let sheet = UIView()
    /// Where the photo was taken hold of, from its middle, and in the window.
    private var hold: (onPhoto: CGPoint, inWindow: CGPoint)?
    private var angle: CGFloat = 0
    private var laidOut = CGSize.zero

    /// Closer than this a photo is only grain.
    private static let closest: CGFloat = 4
    private static let tapped: CGFloat = 2.5
    /// The most it tilts, a little over three degrees.
    private static let most: CGFloat = 0.058
    /// How far a drag has to go, times how far off the middle, to get most of the way there.
    private static let weight: CGFloat = 14_000
    /// A tilt too small to feel come to rest.
    private static let felt: CGFloat = 0.014

    init(_ host: UIHostingController<AnyView>) {
        self.host = host
        super.init(frame: .zero)
        delegate = self
        maximumZoomScale = Self.closest
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .clear
        // Larger, the photo may use the whole screen.
        clipsToBounds = false
        // At its own size there is nothing to move: a swipe is the pages'.
        isScrollEnabled = false
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        addSubview(sheet)
        sheet.addSubview(host.view)
        let twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
        twice.numberOfTapsRequired = 2
        addGestureRecognizer(twice)
        let drag = OnlookingPan(target: self, action: #selector(dragged))
        drag.maximumNumberOfTouches = 1
        drag.cancelsTouchesInView = false
        drag.delegate = drag
        addGestureRecognizer(drag)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Made in code") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Scrolling comes through here as well. Only another size starts over.
        guard bounds.size != laidOut else { return }
        laidOut = bounds.size
        zoomScale = 1
        sheet.frame = CGRect(origin: .zero, size: bounds.size)
        host.view.transform = .identity
        host.view.frame = sheet.bounds
        contentSize = bounds.size
        #if DEBUG
        // `-photoTilt 1` holds the photo as a finger low on its right side would, having gone down.
        if UserDefaults.standard.bool(forKey: "photoTilt") { tilt(around: CGPoint(x: 110, y: 120), by: CGPoint(x: 0, y: 160)) }
        #endif
    }

    func reset(animated: Bool) {
        guard zoomScale != 1 else { return }
        setZoomScale(1, animated: animated && !UIAccessibility.isReduceMotionEnabled)
    }

    @objc private func tappedTwice(_ tap: UITapGestureRecognizer) {
        guard zoomScale == 1 else { return reset(animated: true) }
        let spot = tap.location(in: sheet)
        let size = CGSize(width: bounds.width / Self.tapped, height: bounds.height / Self.tapped)
        zoom(to: CGRect(x: spot.x - size.width / 2, y: spot.y - size.height / 2, width: size.width, height: size.height), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { sheet }

    /// At its own size, two fingers coming together close the viewer: that is
    /// the system's pinch, and this one leaves it alone.
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer === pinchGestureRecognizer, zoomScale <= 1, let scale = pinchGestureRecognizer?.scale, scale < 1 { return false }
        return super.gestureRecognizerShouldBegin(recognizer)
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { settle() }

    // MARK: - Weight

    @objc private func dragged(_ drag: UIPanGestureRecognizer) {
        // In the window, as the pages or the closing viewer may be moving along with the finger.
        let spot = drag.location(in: nil)
        switch drag.state {
        case .began:
            guard zoomScale == 1, !isZooming, !UIAccessibility.isReduceMotionEnabled else { return }
            let place = drag.location(in: sheet)
            hold = (CGPoint(x: place.x - sheet.bounds.midX, y: place.y - sheet.bounds.midY), spot)
        case .changed:
            guard let hold else { return }
            tilt(around: hold.onPhoto, by: CGPoint(x: spot.x - hold.inWindow.x, y: spot.y - hold.inWindow.y))
        default:
            settle()
        }
    }

    /// The middle hangs back behind the finger, which turns the photo around it.
    ///
    /// - Parameter held: From the photo's middle.
    private func tilt(around held: CGPoint, by drag: CGPoint) {
        angle = Self.most * tanh((held.x * drag.y - held.y * drag.x) / Self.weight)
        host.view.transform = CGAffineTransform(translationX: held.x, y: held.y).rotated(by: angle).translatedBy(x: -held.x, y: -held.y)
    }

    private func settle() {
        hold = nil
        guard angle != 0 else { return }
        let swung = abs(angle) > Self.felt
        angle = 0
        Motion.animate(Motion.arrive) { [host] in
            host.view.transform = .identity
        } completion: { [weak self] in
            // Not of a photo that was paged or put away, nor of one already held again.
            guard swung, let self, window != nil, isInFront, hold == nil else { return }
            onSettle()
        }
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let isZoomed = zoomScale > 1.01
        isScrollEnabled = isZoomed
        // Not while SwiftUI is still laying this view out.
        DispatchQueue.main.async { [weak self] in self?.onZoom(isZoomed) }
    }
}

/// A pan that only watches: whatever pages, zooms or closes goes on as if it weren't there.
private final class OnlookingPan: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    func gestureRecognizer(_ one: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
