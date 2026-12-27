import DaijinCore
import SwiftUI

/// Photos that were kept without a place, from any month. Each opens its
/// visit, where the place can be chosen, and then leaves this page.
struct LostPhotosView: View {
    @Environment(AppModel.self) private var app
    @State private var rows: [JournalRow]?
    @State private var viewing: PhotoViewing?
    @Namespace private var photos

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.large) {
                ForEach(rows ?? []) { row in
                    VisitCell(row: row, payment: nil, namespace: photos) { open(row) }.fades()
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.small)
            .padding(.bottom, Space.extraLarge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .followsPhotoViewer(viewing)
        .clearsBar()
        .background(Color.ground)
        .overlay {
            if rows?.isEmpty == true {
                CatNote("Every photo has its place", .stretch).accessibilityIdentifier("lost-empty")
            }
        }
        .navigationTitle("Without a place")
        .navigationBarTitleDisplayMode(.inline)
        .photoViewer($viewing, in: photos)
        .task(id: app.journalRevision) { await load() }
    }

    private func open(_ row: JournalRow) {
        let shown = (rows ?? []).compactMap { row in
            row.visit.moment.map { ViewedPhoto(id: row.id, moment: $0, place: row.placeName, time: row.visit.startedAt, note: row.visit.note) }
        }
        viewing = PhotoViewing(photos: shown, first: row.id)
    }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            let found = try await journal.unplacedVisits().filter { $0.moment != nil }.map { JournalRow(visit: $0, place: nil) }
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            withAnimation(rows == nil ? nil : Motion.gentle(Motion.move)) { rows = found }
        } catch is CancellationError {
            return
        } catch {
            app.problem = "The photos couldn’t be loaded. Unlock your iPhone and try again."
        }
    }
}
