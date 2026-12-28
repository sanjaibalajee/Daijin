#if DEBUG
import DaijinCore
import Foundation

/// A pretend server for the user's own ledger, so tests and screenshots can
/// walk through signing in. Nothing touches the network, and release builds
/// leave it out.
///
/// `DAIJIN_FAKE_FRIENDS=1` is the server alone. `visits` also puts four visits
/// with a photo into the journal: two at cafés, one of them hours ago, one at a
/// brewery, and one at a café that is "Only me". `refused` is the same, with a word at the first one
/// that the server takes from nobody.
enum SocialRehearsal {
    static func backend(for app: AppModel?) async -> ScriptedSocial? {
        guard let name = ProcessInfo.processInfo.environment["DAIJIN_FAKE_FRIENDS"], !name.isEmpty, let app else { return nil }
        if ["visits", "refused"].contains(name) { try? await addVisits(to: app, isRefused: name == "refused") }
        return ScriptedSocial(now: .now, catalogue: app.catalogue, delay: .milliseconds(30))
    }

    private static func addVisits(to app: AppModel, isRefused: Bool) async throws {
        guard let journal = app.personalJournal, try await journal.visits().isEmpty else { return }
        let cafes = app.catalogue.places(in: .chennai).filter { $0.category == .cafe && !$0.isChain }
        let breweries = app.catalogue.places(in: .bengaluru).filter { $0.category == .brewery }
        let picks: [(place: SeedPlace?, picture: String, note: String, daysAgo: Double, isOnlyMe: Bool)] = [
            (cafes.first, "cappuccino", isRefused ? "Bastard cappuccino" : "Cappuccino", 0.2, false),
            (cafes.dropFirst().first, "croissant", "Croissant", 2, false),
            (breweries.first, "craft-beer", "Wheat beer", 3, false),
            (cafes.dropFirst(2).first, "cake", "Secret cake", 4, true),
        ]
        try app.moments.prepare()
        for (index, pick) in picks.enumerated() {
            guard let place = pick.place, let source = app.moments.url(named: "\(Moment.samplePrefix)\(pick.picture).jpg") else { continue }
            let name = "rehearsal-\(index).jpg", file = app.moments.directory.appending(path: name)
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.copyItem(at: source, to: file)
            let kept = try await journal.upsertPlace(place.place(now: .now))
            let startedAt = Date.now - pick.daysAgo * 86_400
            let visit = try await journal.addVisit(
                at: kept.id, startedAt: startedAt, note: pick.note, origin: .photo,
                moment: Moment(
                    fileName: name, thumbName: name, pixelWidth: 1_536, pixelHeight: 2_048, byteCount: 0, sha256: "", takenAt: startedAt
                )
            )
            if pick.isOnlyMe { try await journal.setAudience(.onlyMe, for: visit.id) }
        }
        app.journalChanged()
    }
}
#endif
