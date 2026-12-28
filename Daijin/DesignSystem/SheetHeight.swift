import SwiftUI
import UIKit

extension View {
    /// Sees to it that the sheet this is in stands at the height its state says.
    ///
    /// On iOS 27.1 `presentationDetents(_:selection:)` sometimes keeps a new
    /// selection to itself: the state changes and the sheet stays where it is. It
    /// comes and goes with how much else the sheet can present, so it is asked
    /// for a second time here, and only where the sheet didn't follow.
    ///
    /// - Parameters:
    ///   - own: How tall the one height is that is not the system's.
    ///   - heights: All of them. One that is new, as after a first visit, can be
    ///     kept back in the same way, and then the sheet can't be pulled up.
    func holdsSheet(at detent: PresentationDetent, own: CGFloat, of heights: Set<PresentationDetent>) -> some View {
        background(SheetHeight(detent: detent, own: own, heights: heights).allowsHitTesting(false).accessibilityHidden(true))
    }
}

private struct SheetHeight: UIViewRepresentable {
    var detent: PresentationDetent
    var own: CGFloat
    var heights: Set<PresentationDetent>

    final class Coordinator {
        var asked: PresentationDetent?
        var own: CGFloat?
        var heights: Set<PresentationDetent>?
        /// The lowest height the sheet had before, until the new one is in its place.
        var before: UISheetPresentationController.Detent.Identifier?
        var asking: Task<Void, Never>?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIView { UIView() }
    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.asking?.cancel() }

    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator, detent = detent, own = own, heights = heights
        guard coordinator.asked != detent || coordinator.own != own || coordinator.heights != heights else { return }
        // The height it opens with needs nobody's help.
        let isFirst = coordinator.asked == nil
        if coordinator.own != own, coordinator.before == nil { coordinator.before = view.sheet?.ownHeight }
        coordinator.asked = detent
        coordinator.own = own
        coordinator.heights = heights
        coordinator.asking?.cancel()
        guard !isFirst else { return }
        coordinator.asking = Task { @MainActor [weak view] in
            // SwiftUI goes first.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, let sheet = view?.sheet else { return }
            let wanted: UISheetPresentationController.Detent.Identifier? = switch detent {
            case .medium: .medium
            case .large: .large
            default: sheet.ownHeight
            }
            // Another header, another lowest height, and the sheet still has the old one.
            if let before = coordinator.before, sheet.ownHeight == before {
                sheet.animateChanges {
                    sheet.detents = sheet.detents.map { $0.identifier == before ? .custom(identifier: before) { _ in own } : $0 }
                }
            }
            coordinator.before = nil
            for (height, detent) in [(PresentationDetent.medium, UISheetPresentationController.Detent.medium()), (.large, .large())]
            where heights.contains(height) && !sheet.detents.contains(where: { $0.identifier == detent.identifier }) {
                sheet.animateChanges { sheet.detents.append(detent) }
            }
            guard let wanted, sheet.selectedDetentIdentifier != wanted, sheet.detents.contains(where: { $0.identifier == wanted }) else { return }
            sheet.animateChanges { sheet.selectedDetentIdentifier = wanted }
        }
    }
}

private extension UISheetPresentationController {
    /// The height that is not one of the system's. A sheet here has one at most.
    var ownHeight: Detent.Identifier? { detents.map(\.identifier).first { $0 != .medium && $0 != .large } }
}

private extension UIView {
    /// The sheet this view stands in.
    var sheet: UISheetPresentationController? {
        sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first?.sheetPresentationController
    }
}
