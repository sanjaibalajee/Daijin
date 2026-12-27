import DaijinCore
import SwiftUI

/// Visits deleted in the last thirty days, last deleted first. Each can come back
/// with its photo, or go for good right away.
struct RecentlyDeletedView: View {
    @Environment(AppModel.self) private var app
    @State private var rows: [JournalRow]?
    @State private var hasFailed = false
    @State private var asked: Ask?

    /// What is about to go for good.
    private struct Ask: Identifiable {
        var ids: [Visit.ID]
        var id: [Visit.ID] { ids }
        var title: String { ids.count == 1 ? "Delete this visit for good?" : "Delete all \(ids.count) for good?" }
    }

    var body: some View {
        Page {
            ForEach(rows ?? []) { row in
                DeletedRow(row: row, daysLeft: daysLeft(row.visit)) { restore(row) }
                    .swipeActions {
                        Button("Delete", role: .destructive) { asked = Ask(ids: [row.id]) }.tint(.red)
                    }
                    .contextMenu {
                        Button("Restore", systemImage: "arrow.uturn.backward") { restore(row) }
                        Button("Delete for good", systemImage: "trash", role: .destructive) { asked = Ask(ids: [row.id]) }
                    }
                    .accessibilityAction(named: "Delete for good") { asked = Ask(ids: [row.id]) }
            }
        }
        .overlay {
            if rows?.isEmpty == true { CatNote("Nothing deleted", .emptyBox).accessibilityIdentifier("deleted-empty") }
        }
        .showsFailure($hasFailed, isBlank: rows == nil) { await load() }
        .navigationTitle("Recently deleted")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let rows, !rows.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Delete all") { asked = Ask(ids: rows.map(\.id)) }.accessibilityIdentifier("deleted-all")
                }
            }
        }
        .alert(asked?.title ?? "", isPresented: Binding { asked != nil } set: { if !$0 { asked = nil } }, presenting: asked) { ask in
            Button("Delete for good", role: .destructive) { Task { await app.deleteForGood(ask.ids) } }
        } message: { ask in
            Text(ask.ids.count == 1 ? "The visit and its photo can’t come back." : "The visits and their photos can’t come back.")
        }
        .task(id: app.journalRevision) { await load() }
    }

    /// At least one: what has none left is no longer on the page.
    private func daysLeft(_ visit: Visit) -> Int {
        guard let deleted = visit.deletedAt else { return 1 }
        return max(1, Int((deleted.addingTimeInterval(JournalStore.keptAfterDelete).timeIntervalSince(app.clock) / 86_400).rounded(.up)))
    }

    private func restore(_ row: JournalRow) { Task { await app.restoreVisit(row.id) } }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            let found = try await journal.recentlyDeletedVisits(now: app.clock)
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            withAnimation(rows == nil ? nil : Motion.gentle(Motion.move)) { rows = found }
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("What you deleted", isBlank: rows == nil)
        }
    }
}

/// A deleted visit: its photo, when it was, how long it is kept, and the way back.
private struct DeletedRow: View {
    var row: JournalRow
    var daysLeft: Int
    var restore: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let line = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small))
            : AnyLayout(HStackLayout(spacing: Space.medium))
        line {
            HStack(spacing: Space.medium) {
                if let moment = row.visit.moment {
                    MomentPhoto(moment: moment, place: row.placeName, radius: Radius.small).frame(width: 48)
                } else {
                    IconSlot(row.place?.category.symbol ?? "mappin", tint: row.place?.category.tint ?? .stone).frame(width: 48)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.placeName).fontWeight(.semibold)
                    Text(app.visitTime(row.visit)).type(.sub)
                    Text(daysLeft == 1 ? "1 day left" : "\(daysLeft) days left").type(.sub).monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            .accessibilityElement(children: .combine)
            Button("Restore", action: restore)
                .buttonStyle(.quietCapsule(.leaf))
                .accessibilityLabel("Restore \(row.placeName)")
                .accessibilityIdentifier("deleted-restore")
        }
        .padding(.vertical, Space.small)
        // Named, so a test and VoiceOver find the row and its button apart.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("deleted-visit")
    }
}
