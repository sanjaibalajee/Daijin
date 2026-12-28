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

    /// The last try found nothing: a friend's photo that didn't get here.
    @State private var isMissing = false

    private struct LoadKey: Equatable {
        var name: String
        var side: CGFloat
        /// Counts up with every round of news from friends, while there is no picture.
        var attempt: Int
    }

    /// What is in memory already is there from the first frame.
    private var shown: UIImage? { image ?? model.moments.remembered(moment.fileName, side: side) }

    var body: some View {
        Color.surfaceRaised
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                if let shown {
                    Image(uiImage: shown).resizable().scaledToFill().fades()
                }
            }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { side = $0 }
            .task(id: LoadKey(name: moment.fileName, side: side, attempt: isMissing ? model.social.revision : 0)) {
                guard side > 0 else { return }
                let isKnown = shown != nil
                let loaded = await model.moments.photo(of: moment, side: side)
                guard !Task.isCancelled else { return }
                // Read from the file, it comes in softly. Known already, it was there from the first frame.
                withAnimation(isKnown ? nil : Motion.fade) { image = loaded }
                isMissing = loaded == nil
            }
            .accessibilityElement()
            .accessibilityLabel("Photo, \(place)")
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier(shown == nil ? "visit-photo-loading" : "visit-photo")
    }
}

extension Money {
    /// "₹240", rounded to the rupee. For beside a photo; never add these up.
    var wholeRupees: String { Money.inr(paise: (minorUnits + 50) / 100 * 100).formatted() }
}

extension SpendingTotal {
    /// What to print beside a photo: whole rupees, and only what the ledger
    /// counts, or will once it is confirmed. `nil` for what adds nothing.
    var besideAPhoto: String? {
        if confirmed.minorUnits > 0 { return confirmed.wholeRupees }
        return awaiting.minorUnits > 0 ? "\(awaiting.wholeRupees) not counted yet" : nil
    }

    /// The same when heard, with a pause before the words.
    var spokenBesideAPhoto: String? {
        if confirmed.minorUnits > 0 { return confirmed.wholeRupees }
        return awaiting.minorUnits > 0 ? "\(awaiting.wholeRupees), not counted yet" : nil
    }
}

extension VisitPayment {
    var besideAPhoto: String? { spent.besideAPhoto }

    /// For VoiceOver, where the check beside the amount is a word.
    var spoken: String { ["paid", spent.spokenBesideAPhoto].compactMap(\.self).joined(separator: " ") }
}
