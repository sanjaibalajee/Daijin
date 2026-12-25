import DaijinCore
import SwiftUI

/// A visit's photo: upright 3:4 with nothing drawn on it.
struct MomentPhoto: View {
    var moment: Moment
    var place: String
    /// `Radius.photo` where the photo stands alone, `Radius.thumbnail` in a grid.
    var radius = Radius.photo
    @Environment(AppModel.self) private var model
    @State private var image: UIImage?
    @State private var side: CGFloat = 0

    private struct LoadKey: Equatable {
        var name: String
        var side: CGFloat
    }

    var body: some View {
        Color.surfaceRaised
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                if let image = image ?? model.moments.remembered(moment.fileName, side: side) {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { side = $0 }
            .task(id: LoadKey(name: moment.fileName, side: side)) {
                guard side > 0 else { return }
                image = await model.moments.photo(of: moment, side: side)
            }
            .accessibilityElement()
            .accessibilityLabel("Photo, \(place)")
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier(image == nil ? "visit-photo-loading" : "visit-photo")
    }
}

extension Money {
    /// "₹240", rounded to the rupee. For beside a photo; never add these up.
    var wholeRupees: String { Money.inr(paise: (minorUnits + 50) / 100 * 100).formatted() }
}

extension VisitPayment {
    /// What to print beside a visit: whole rupees, and only what the ledger
    /// counts or still awaits. `nil` for a payment that adds nothing.
    var besideAPhoto: String? {
        if spent.confirmed.minorUnits > 0 { return spent.confirmed.wholeRupees }
        return spent.awaiting.minorUnits > 0 ? "\(spent.awaiting.wholeRupees) awaiting" : nil
    }
}
