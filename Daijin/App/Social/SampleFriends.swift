import DaijinCore
import Foundation

/// The pretend friends of the sample ledger, on `ScriptedSocial`. No name, place
/// or picture in here is anyone's, and no connection is ever opened.
///
/// The sample person's own visits are on the pretend server too, so "What
/// friends see" has something in it and a friend can leave a paw. The core's
/// outbox refuses the sample journal, as it should; they are put there directly.
enum SampleFriends {
    static let credential = AppleCredential.scripted("sample-person")

    static func draft(now: Date) -> ProfileDraft {
        ProfileDraft(handle: "nila", displayName: "Nila", about: "Coffee first, map second", adultConfirmedAt: now, consentAt: now)
    }

    /// The server starts a little earlier than the sample's own time, long
    /// enough for what was shared then to be past its two hours.
    private static let head: TimeInterval = 2.5 * 3600
    /// The newest visit got to the server this long ago, so it still waits.
    private static let newestAge: TimeInterval = 40 * 60

    static func server(now: Date, catalogue: SeedCatalogue) -> ScriptedSocial {
        ScriptedSocial(now: now - head, catalogue: catalogue)
    }

    /// Shares what the sample person would have shared, and has friends react.
    static func settleIn(on server: ScriptedSocial, as me: SocialProfile.ID, journal: JournalStore, now: Date) async {
        let shares = await shares(of: journal, as: me, since: nil)
        for share in shares.dropFirst() { try? await server.push(.visit(share)) }
        await server.setNow(now - newestAge)
        if let newest = shares.first { try? await server.push(.visit(newest)) }
        await server.setNow(now)
        let reactions: [(String, Int, Reaction.Kind)] = [("asha", 1, .paw), ("kabir", 1, .paw), ("meera_eats", 2, .paw), ("asha", 4, .paw), ("kabir", 2, .want)]
        for (handle, index, kind) in reactions where shares.indices.contains(index) {
            let friend = server.phone(handle)
            _ = try? await friend.signIn(with: .scripted(handle))
            try? await friend.push(.reaction(ReactionChange(visitID: shares[index].id, kind: kind)))
        }
        // Asha would go to the cake studio on the sample person's own list.
        try? await phone("asha", on: server).push(.reaction(ReactionChange(visitID: visit(12), kind: .want)))
        // Asha is on the sample person's list of close friends.
        try? await server.setCloseFriend(ScriptedSocial.userID(for: "scripted.asha"), true)
        await gather(on: server, as: me, shares: shares.map(\.id), journal: journal, now: now)
    }

    /// Brings the pretend server in line with the sample journal after a
    /// change there. Returns whether anything was different.
    static func follow(_ journal: JournalStore, on server: ScriptedSocial, as me: SocialProfile.ID, since: Date?) async -> Bool {
        let wanted = await shares(of: journal, as: me, since: since)
        let there = Dictionary(await server.rows(of: me).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var hasChanged = false
        for share in wanted where there[share.id]?.note ?? "" != share.note || there[share.id]?.audience != share.audience {
            try? await server.push(.visit(share))
            hasChanged = true
        }
        let kept = Set(wanted.map(\.id))
        for row in there.values where !kept.contains(row.id) {
            try? await server.push(.visit(VisitUpload(
                id: row.id, place: PlaceReference(provider: .manual, providerPlaceID: nil), visitedAt: row.visitedAt, photoPath: "", thumbPath: "",
                isDeleted: true
            )))
            hasChanged = true
        }
        return hasChanged
    }

    /// The sample journal's visits that friends may see, newest first: by the
    /// same rule as real ones, but for the photo, which is a sample's.
    private static func shares(of journal: JournalStore, as me: SocialProfile.ID, since: Date?) async -> [VisitUpload] {
        guard journal.kind == .demo, let visits = try? await journal.visits(), let places = try? await journal.places() else { return [] }
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return visits.compactMap { visit in
            guard visit.moment != nil, let place = visit.placeID.flatMap({ byID[$0] }),
                  SharePolicy.audience(of: visit, at: place) != .onlyMe else { return nil }
            if let since, visit.startedAt < since, !visit.isAudienceChosen { return nil }
            let id = SocialPaths.remoteID(for: visit.id)
            // Always the same name, so sending it again is the same photo.
            let token = String(SocialPaths.uuid(named: "sample." + id.rawValue).filter { $0 != "-" }.prefix(12))
            return VisitUpload(
                id: id, place: PlaceReference(place), visitedAt: visit.startedAt, note: visit.note,
                photoPath: SocialPaths.photo(user: me, visit: id, token: token), thumbPath: SocialPaths.thumb(user: me, visit: id, token: token),
                audience: SharePolicy.circle(of: visit, at: place)
            )
        }
    }
}
