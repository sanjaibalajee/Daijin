import DaijinCore
import SwiftUI

/// "Amma and me": up to three photos of the two, since when and how often, to
/// send to them. They need no app for it. It is made on this iPhone, only the
/// user sends it, and what is "Only me" stays off it.
struct CompanyShareView: View {
    var page: CompanionPage
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale
    @State private var shape = VisitPictureCard.Shape.post
    @State private var photos: [UIImage] = []
    @State private var made: [VisitPictureCard.Shape: VisitPictureCard.Made] = [:]
    @State private var last: VisitPictureCard.Made?
    @State private var failure: String?
    @State private var folder = VisitPictureCard.folder(UUID())

    /// The photos that may be on it: the newest, the oldest, and one between.
    static func moments(of page: CompanionPage) -> [Moment] {
        let all = page.rows.filter { $0.visit.audience == .friends }.compactMap(\.visit.moment)
        guard all.count > PhotoSpread.most else { return all }
        return [all[0], all[all.count / 2], all[all.count - 1]]
    }

    private var words: TripPicture {
        TripPicture(
            of: page.companion.name, visits: page.rows.count, places: page.places.count, since: page.rows.last?.visit.shownStart ?? app.clock, calendar: app.calendar
        )
    }

    var body: some View {
        PictureSharePage(title: words.title, spoken: words.words, name: "company", shape: $shape, made: made[shape], last: last, failure: failure) {}
            .task(id: shape) { await draw() }
            .onDisappear { try? FileManager.default.removeItem(at: folder) }
    }

    private func draw() async {
        let shape = shape
        guard made[shape] == nil else { return last = made[shape] }
        if photos.isEmpty {
            var found: [UIImage] = []
            for moment in Self.moments(of: page) {
                if let photo = await app.moments.photo(of: moment, side: 900 / displayScale) { found.append(photo) }
            }
            // Closed meanwhile: a file written now would have nobody to remove it.
            guard !Task.isCancelled else { return }
            photos = found
        }
        guard !photos.isEmpty, let picture = TripPictureCard.render(words, photos: photos, map: nil, shape: shape, into: folder) else {
            failure = "The picture couldn’t be made"
            return
        }
        withAnimation(Motion.fade) {
            made[shape] = picture
            last = picture
        }
    }
}
