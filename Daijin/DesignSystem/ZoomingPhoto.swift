import SwiftUI
import UIKit

/// Something that can be pinched larger, or tapped twice, and then moved
/// around. A scroll view of its own, so that a finger on a large photo moves
/// the photo, at its edge the pages, and never closes the viewer by mistake.
struct Zooming<Content: View>: UIViewRepresentable {
    @Binding var isZoomed: Bool
    /// Paged away, it goes back to its own size.
    var isInFront: Bool
    @ViewBuilder var content: Content

    func makeUIView(context: Context) -> ZoomView {
        let view = ZoomView(UIHostingController(rootView: AnyView(content)))
        view.onZoom = { zoomed in if isZoomed != zoomed { isZoomed = zoomed } }
        return view
    }

    func updateUIView(_ view: ZoomView, context: Context) {
        view.host.rootView = AnyView(content)
        view.onZoom = { zoomed in if isZoomed != zoomed { isZoomed = zoomed } }
        if !isInFront { view.reset(animated: false) }
    }
}

final class ZoomView: UIScrollView, UIScrollViewDelegate {
    let host: UIHostingController<AnyView>
    var onZoom: (Bool) -> Void = { _ in }
    private var laidOut = CGSize.zero

    /// Closer than this a photo is only grain.
    private static let closest: CGFloat = 4
    private static let tapped: CGFloat = 2.5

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
        addSubview(host.view)
        let twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
        twice.numberOfTapsRequired = 2
        addGestureRecognizer(twice)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Made in code") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Scrolling comes through here as well. Only another size starts over.
        guard bounds.size != laidOut else { return }
        laidOut = bounds.size
        zoomScale = 1
        host.view.frame = CGRect(origin: .zero, size: bounds.size)
        contentSize = bounds.size
    }

    func reset(animated: Bool) {
        guard zoomScale != 1 else { return }
        setZoomScale(1, animated: animated && !UIAccessibility.isReduceMotionEnabled)
    }

    @objc private func tappedTwice(_ tap: UITapGestureRecognizer) {
        guard zoomScale == 1 else { return reset(animated: true) }
        let spot = tap.location(in: host.view)
        let size = CGSize(width: bounds.width / Self.tapped, height: bounds.height / Self.tapped)
        zoom(to: CGRect(x: spot.x - size.width / 2, y: spot.y - size.height / 2, width: size.width, height: size.height), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { host.view }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let isZoomed = zoomScale > 1.01
        isScrollEnabled = isZoomed
        // Not while SwiftUI is still laying this view out.
        DispatchQueue.main.async { [weak self] in self?.onZoom(isZoomed) }
    }
}
