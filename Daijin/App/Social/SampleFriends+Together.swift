import DaijinCore
import Foundation

// What the pretend friends plan, leave, say and like, and how they answer.
extension SampleFriends {
    /// A friend's own phone on the pretend server.
    static func phone(_ handle: String, on server: ScriptedSocial) async -> ScriptedSocial.Phone {
        let phone = server.phone(handle)
        if (try? await phone.session()) ?? nil == nil { _ = try? await phone.signIn(with: .scripted(handle)) }
        return phone
    }

    /// One of `ScriptedSocial`'s own sample visits, by its number there.
    static func visit(_ number: Int) -> SharedVisit.ID { .init(SocialPaths.uuid(named: "scripted.visit.\(number)")) }

    private static func id(of handle: String) -> SocialProfile.ID { ScriptedSocial.userID(for: "scripted.\(handle)") }

    /// A plan that waits for an answer, one settled for tomorrow with a few lines on it, a note still
    /// sealed and one opened, two conversations, and everyone's favourites.
    static func gather(on server: ScriptedSocial, as me: SocialProfile.ID, shares: [SharedVisit.ID], journal: JournalStore, now: Date) async {
        guard let places = try? await journal.places(), let visits = try? await journal.visits() else { return }
        func spot(_ key: String) -> TogetherPlace? { places.first { $0.id.rawValue == "demo.place.\(key)" }.map { TogetherPlace($0) } }
        func options(_ name: String, _ keys: [String]) -> [SharedPlan.Option] {
            keys.compactMap(spot).enumerated().map { .init(id: .init(SocialPaths.uuid(named: "sample.\(name).\($0.offset)")), spot: $0.element) }
        }
        func hour(_ hour: Int, inDays days: Int) -> Date {
            let calendar = Calendar.autoupdatingCurrent
            let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now)) ?? now
            return calendar.date(byAdding: .hour, value: hour, to: day) ?? now
        }
        let asha = await phone("asha", on: server), kabir = await phone("kabir", on: server), meera = await phone("meera_eats", on: server)

        // Asha was in Goa on one of the days the sample person was.
        if let away = visits.first(where: { $0.id.rawValue == "demo.visit.early-goa-2" }), let loft = places.first(where: { $0.id == away.placeID }) {
            await server.addSampleVisit(of: "asha", at: loft, on: away.startedAt + 25 * 60, note: "Croissant", photo: "croissant")
        }

        // Whoever went somewhere for the first time after the sample person had wanted to since.
        let own = await server.rows(of: me)
        for handle in ["meera_eats", "kabir", "asha"] {
            let theirs = await server.rows(of: id(of: handle)).sorted { $0.visitedAt < $1.visitedAt }
            let pair = theirs.lazy.compactMap { visit -> (SharedVisit, SharedVisit)? in
                guard theirs.first(where: { $0.placeID == visit.placeID })?.id == visit.id,
                      let mine = own.first(where: { $0.placeID == visit.placeID && $0.visitedAt < visit.visitedAt - 2 * 86_400 }) else { return nil }
                return (mine, visit)
            }.first
            guard let (mine, visit) = pair else { continue }
            await server.addSampleWish(of: handle, on: mine.id, at: visit.visitedAt - 86_400)
            break
        }

        // The three know each other too, so one of them can ask the others.
        await server.introduce([id(of: "asha"), id(of: "kabir"), id(of: "meera_eats")])
        // Now that she sees Meera's visits, Asha would go to the cake studio on the sample person's own list.
        try? await asha.push(.reaction(ReactionChange(visitID: visit(12), kind: .want)))
        let dinner = PlanDraft(
            id: .init(SocialPaths.uuid(named: "sample.plan.dinner")), startsAt: hour(20, inDays: 3), options: options("dinner", ["neithal", "biryani", "pizzeria"]),
            people: [me, id(of: "kabir"), id(of: "meera_eats")]
        )
        try? await asha.send(.savePlan(dinner))
        try? await asha.send(.answerPlan(dinner.id, .in, votes: dinner.options.prefix(1).map(\.id)))
        try? await meera.send(.answerPlan(dinner.id, .in, votes: dinner.options.prefix(2).map(\.id)))
        let lunch = PlanDraft(
            id: .init(SocialPaths.uuid(named: "sample.plan.lunch")), startsAt: hour(13, inDays: 1), options: options("lunch", ["thinnai", "poonga"]),
            people: [me, id(of: "asha")]
        )
        try? await kabir.send(.savePlan(lunch))
        try? await server.send(.answerPlan(lunch.id, .in, votes: lunch.options.prefix(1).map(\.id)))
        try? await asha.send(.answerPlan(lunch.id, .out, votes: []))
        if let first = lunch.options.first { try? await kabir.send(.settlePlan(lunch.id, first.id)) }
        let written: [(any SocialBackend, String)] = [(kabir, "I’ll ask for the table by the window"), (server, "I’ll come straight from work"), (kabir, "Come hungry")]
        for (index, line) in written.enumerated() {
            try? await line.0.send(.sayInPlan(PlanLineDraft(id: .init(SocialPaths.uuid(named: "sample.line.lunch.\(index)")), planID: lunch.id, text: line.1)))
        }

        if let thinnai = spot("thinnai") {
            let note = NoteDraft(id: .init(SocialPaths.uuid(named: "sample.note.thinnai")), readerID: me, spot: thinnai, text: "Ask for the podi dosa. It isn’t on the menu.")
            try? await meera.send(.leaveNote(note))
            await server.backdate(note.id, to: now - 20 * 3600)
        }
        if let kaapi = spot("kaapi"), let been = visits.filter({ $0.placeID?.rawValue == "demo.place.kaapi" && $0.moment != nil }).map(\.startedAt).max() {
            let note = NoteDraft(id: .init(SocialPaths.uuid(named: "sample.note.kaapi")), readerID: me, spot: kaapi, text: "Sit by the window. The second coffee is on me.")
            try? await asha.send(.leaveNote(note))
            await server.backdate(note.id, to: been - 3 * 86_400)
            _ = try? await server.openNote(note.id)
        }

        // One about the sample person's visit, with a line not looked at yet,
        // and one about Kabir's.
        if let own = shares.dropFirst().first {
            await say([(asha, "You went without me?", 7), (server, "Come along on Saturday", 6.5), (asha, "Done. You’re ordering", 2)], on: own, guest: id(of: "asha"), server, now)
        }
        await say([(server, "As good as last time?", 22), (kabir, "Better. Go before one, it runs out", 21)], on: visit(5), guest: me, server, now)

        let liked: [(any SocialBackend, [String])] = [
            (asha, ["kaapi", "bakehouse", "sakkarai", "neithal"]), (kabir, ["biryani", "brew", "burger"]), (meera, ["thinnai", "poonga", "park-cafe", "cake"]),
            (server, ["kaapi", "thinnai", "neithal"]),
        ]
        for (phone, keys) in liked { try? await phone.send(.setFavourites(keys.compactMap(spot))) }
    }

    /// Lines of one conversation, each so many hours ago.
    private static func say(
        _ lines: [(from: any SocialBackend, text: String, hoursAgo: Double)], on visit: SharedVisit.ID, guest: SocialProfile.ID, _ server: ScriptedSocial, _ now: Date
    ) async {
        for (index, line) in lines.enumerated() {
            let draft = ReplyDraft(id: .init(SocialPaths.uuid(named: "sample.reply.\(visit.rawValue).\(index)")), visitID: visit, guestID: guest, text: line.text)
            try? await line.from.send(.sendReply(draft))
            await server.backdate(draft.id, to: now - line.hoursAgo * 3600)
        }
    }

    /// Friends answer what the sample person did, after a moment. Returns
    /// whether anyone had something to say.
    static func answer(_ change: TogetherChange, on server: ScriptedSocial, as me: SocialProfile.ID) async -> Bool {
        let handles = ["asha", "kabir", "meera_eats"]
        switch change {
        case .savePlan(let draft):
            let asked = handles.filter { draft.people.contains(id(of: $0)) }
            guard !asked.isEmpty else { return false }
            for (index, handle) in asked.enumerated() {
                do { try await Task.sleep(for: .seconds(index == 0 ? 2 : 0.8)) } catch { return false }
                // Not everyone wants the same place.
                let votes = draft.options.isEmpty ? [] : [draft.options[index % draft.options.count].id]
                try? await phone(handle, on: server).send(.answerPlan(draft.id, .in, votes: votes))
            }
            return true
        case .sayInPlan(let draft):
            // Whoever else is coming.
            let people = (try? await server.together())?.plans.first { $0.id == draft.planID }?.people ?? []
            guard let handle = handles.first(where: { handle in people.contains { $0.id == id(of: handle) && $0.answer == .in } }) else { return false }
            do { try await Task.sleep(for: .seconds(3)) } catch { return false }
            let words = ["No hurry, we’ll order", "See you there", "I’ll keep you a seat"]
            let pick = draft.text.unicodeScalars.reduce(0) { $0 + Int($1.value) } % words.count
            try? await phone(handle, on: server).send(.sayInPlan(PlanLineDraft(planID: draft.planID, text: words[pick])))
            return true
        case .sendReply(let draft):
            guard let handle = await other(in: draft, on: server, as: me) else { return false }
            do { try await Task.sleep(for: .seconds(3)) } catch { return false }
            let words = ["Ha, let’s go together next time", "Noted. Save me a seat", "Now I’m hungry"]
            let pick = draft.text.unicodeScalars.reduce(0) { $0 + Int($1.value) } % words.count
            try? await phone(handle, on: server).send(.sendReply(ReplyDraft(visitID: draft.visitID, guestID: draft.guestID, text: words[pick])))
            return true
        default:
            return false
        }
    }

    /// The pretend friend a reply was written to: the guest, or whoever made the visit.
    private static func other(in draft: ReplyDraft, on server: ScriptedSocial, as me: SocialProfile.ID) async -> String? {
        for handle in ["asha", "kabir", "meera_eats"] {
            if draft.guestID == id(of: handle) { return handle }
            if draft.guestID == me, await server.rows(of: id(of: handle)).contains(where: { $0.id == draft.visitID }) { return handle }
        }
        return nil
    }
}
