import DaijinCore
import SwiftUI

/// Upright photos, three to a row, and nothing else. A tap opens the photo.
struct PhotoGrid<Actions: View>: View {
    var photos: [ViewedPhoto]
    @Binding var viewing: PhotoViewing?
    var namespace: Namespace.ID
    /// What a long press on a photo offers.
    @ViewBuilder var actions: (ViewedPhoto) -> Actions

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.half), count: 3), spacing: Space.half) {
            ForEach(photos) { photo in
                Button {
                    viewing = PhotoViewing(photos: photos, first: photo.id)
                } label: {
                    MomentPhoto(moment: photo.moment, place: photo.place, radius: Radius.thumbnail)
                }
                .buttonStyle(.plain)
                .photoSource(photo.id, in: namespace)
                .contextMenu { actions(photo) }
                .accessibilityLabel("Photo, \(photo.place), \(photo.time.formatted(.dateTime.day().month(.wide)))")
                .accessibilityHint("Opens the photo")
                .accessibilityIdentifier("journal-grid-photo")
                .fades()
            }
        }
    }
}

extension [JournalRow] {
    /// The photos among these visits as the viewer pages through them.
    ///
    /// - Parameter payments: Only where the user shows amounts beside visits.
    func viewed(_ payments: [Visit.ID: VisitPayment] = [:]) -> [ViewedPhoto] {
        compactMap { row in
            row.visit.moment.map {
                ViewedPhoto(
                    id: row.id, moment: $0, place: row.placeName, time: row.visit.shownStart, note: row.visit.note,
                    area: row.place?.neighbourhood, amount: payments[row.id]?.besideAPhoto
                )
            }
        }
    }
}

/// "9 visits", "1 place".
enum Counted {
    static func visits(_ count: Int) -> String { count == 1 ? "1 visit" : "\(count) visits" }
    static func places(_ count: Int) -> String { count == 1 ? "1 place" : "\(count) places" }
}
