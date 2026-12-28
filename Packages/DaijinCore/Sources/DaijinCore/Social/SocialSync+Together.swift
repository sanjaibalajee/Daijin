import Foundation

// Plans, left notes, replies and favourites on their way up and down. What the
// user does is written down first, so it shows at once and survives being
// offline; it goes up in the order it was done.

extension SocialSync {
    /// How a change the user just made fared.
    public enum Delivery: Hashable, Sendable {
        /// The server has it.
        case sent
        /// It shows here, and goes up when the server can be reached.
        case waiting
        /// The server won't take it, or the session is over. It no longer
        /// shows, but for a reply or a line on a plan the server refused: that
        /// is kept as not sent.
        case failed(SocialError)
    }

    /// Writes a change down, tries to send it at once, and says how that went.
    ///
    /// - Parameter shown: Runs once it is written down, before the server is
    ///   asked, so the screens can read it.
    public func deliver(_ change: TogetherChange, now: Date = .now, shown: (@Sendable () async -> Void)? = nil) async -> Delivery {
        do {
            return try await send(change, now: now, shown: shown)
        } catch let error as SocialError {
            return .failed(error)
        } catch {
            // Called off on its way, or this phone's own file couldn't be read.
            let isKept = try? await Task { try await self.store.waitingChanges().contains { $0.change == change && $0.refusedAt == nil } }.value
            return isKept == true ? .waiting : .failed(.offline)
        }
    }

    /// Sends a reply the server refused once more, as it is. To do away with
    /// it, send `.removeReply`.
    public func retryReply(_ id: VisitReply.ID, now: Date = .now, shown: (@Sendable () async -> Void)? = nil) async -> Delivery {
        await retry(words: id.rawValue, shown: shown)
    }

    /// The same for a line on a plan. To do away with it, send `.removePlanLine`.
    public func retryLine(_ id: PlanLine.ID, shown: (@Sendable () async -> Void)? = nil) async -> Delivery {
        await retry(words: id.rawValue, shown: shown)
    }

    private func retry(words id: String, shown: (@Sendable () async -> Void)?) async -> Delivery {
        do {
            guard let row = try await store.retry(words: id), let number = row.number else { return .failed(.notFound) }
            return try await send(row.change, as: number, shown: shown)
        } catch {
            return .failed(error as? SocialError ?? .offline)
        }
    }

    /// Writes a change down and tries to send it at once, after any that wait.
    ///
    /// Throws the server's answer when it won't take it: then it no longer
    /// shows either, but for words that are kept as not sent. Being offline is not an error.
    ///
    /// - Parameter shown: Runs once it is written down, before the server is
    ///   asked, so the screens can read it.
    @discardableResult
    public func send(_ change: TogetherChange, now: Date = .now, shown: (@Sendable () async -> Void)? = nil) async throws -> Delivery {
        guard let number = try await store.queue(change, now: now) else { return .sent }
        return try await send(change, as: number, shown: shown)
    }

    private func send(_ change: TogetherChange, as number: Int64, shown: (@Sendable () async -> Void)?) async throws -> Delivery {
        awaited.insert(number)
        defer {
            awaited.remove(number)
            refusals[number] = nil
        }
        await shown?()
        let run = try await sendChanges(onlyRemovals: false, epoch: epoch)
        // Offline it stays written down.
        if run.stoppedBy == .signedOut { throw SocialError.signedOut }
        if let refusal = refusals[number] {
            // Taking away what is gone already is what was wanted.
            guard refusal == .notFound, change.isRemoval else { throw refusal }
        }
        if run.sent > 0 {
            // The server's own word for it. If this fails, the next read brings it.
            try? await readTogether()
        }
        return try await store.waitingChanges().contains { $0.number == number } ? .waiting : .sent
    }

    /// Opens the sealed notes that the journal says the user has been to since
    /// they were left. Call it after a visit or its photo changed, and after
    /// anything that read from the server. The writer is not told.
    ///
    /// - Returns: The notes it opened. Their words may still be on their way.
    @discardableResult
    public func openNotes(in journal: JournalStore, now: Date = .now) async throws -> [LeftNote.ID] {
        // The sample's visits open the sample's notes and no others.
        guard journal.kind == store.kind else { return [] }
        let sealed = try await store.notes().sealed
        guard !sealed.isEmpty else { return [] }
        let opened = NoteOpening.opened(sealed, by: try await journal.visits(), at: try await journal.places())
        for id in opened {
            do {
                try await send(.openNote(id), now: now)
            } catch SocialError.notFound {
                // Taken back by its writer meanwhile.
            } catch SocialError.refused {
                // The next look at the journal tries again.
            }
        }
        return opened
    }

    /// Asks for everything that is there now. An answer from before a change
    /// of this phone's own is thrown away and asked for again.
    func readTogether() async throws {
        let started = epoch
        for _ in 0..<4 {
            guard let account = try await store.signedIn(), epoch == started else { return }
            let answer: Together
            do {
                answer = try await backend.together()
            } catch let error as SocialError where error == .refused || error == .notFound {
                // A server that doesn't have this yet. The rest still works.
                return
            }
            guard epoch == started else { return }
            if let gone = try await store.take(answer, for: account.userID, edition: account.togetherEdition) {
                await cache?.removeCached(paths: gone)
                return
            }
        }
    }

    /// What sending the waiting changes led to.
    struct LaneRun: Sendable {
        var sent = 0
        /// Refused, and gone from this phone. Not those whose sender is
        /// waiting to hear it.
        var refused: [(change: TogetherChange, error: SocialError)] = []
        /// Refused too, and kept as not sent.
        var refusedReplies: [ReplyDraft] = []
        var refusedLines: [PlanLineDraft] = []
        /// `.offline` or `.signedOut`. The rest still waits.
        var stoppedBy: SocialError?
    }

    /// Sends what waits, in order, once whoever is sending now is done.
    func sendChanges(onlyRemovals: Bool, epoch started: Int) async throws -> LaneRun {
        let before = lane
        let task = Task {
            // Calling this one off calls off what it waits for.
            await withTaskCancellationHandler { await before?.value } onCancel: { before?.cancel() }
            return try await self.drain(onlyRemovals: onlyRemovals, epoch: started)
        }
        lane = Task { await withTaskCancellationHandler { _ = try? await task.value } onCancel: { task.cancel() } }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func drain(onlyRemovals: Bool, epoch started: Int) async throws -> LaneRun {
        var run = LaneRun()
        // Today's limit is reached for these, and what is about the same thing waits with them.
        var full: Set<String> = [], held: Set<String> = []
        for row in try await store.waitingChanges() where row.refusedAt == nil && (!onlyRemovals || row.change.isRemoval) {
            let isAwaited = row.number.map(awaited.contains) == true
            if held.contains(row.change.subject) || row.change.plan.map(held.contains) == true || (!isAwaited && full.contains(row.change.limited)) {
                held.insert(row.change.subject)
                continue
            }
            // Taken back, or said anew, since the list was read.
            guard let number = row.number, try await store.markTouched(change: number, now: row.queuedAt) else { continue }
            do {
                if Task.isCancelled { throw SocialError.offline }
                guard epoch == started else { throw SocialError.signedOut }
                var words: String?
                if case .openNote(let id) = row.change { words = try await backend.openNote(id) } else { try await backend.send(row.change) }
                guard epoch == started else { throw SocialError.signedOut }
                try await store.confirm(change: number, words: words)
                run.sent += 1
            } catch let error as SocialError {
                if error == .offline || error == .signedOut || epoch != started {
                    run.stoppedBy = epoch == started ? error : .signedOut
                    return run
                }
                if error == .tooMany, !awaited.contains(number) {
                    // Tomorrow has a new day's worth.
                    full.insert(row.change.limited)
                    held.insert(row.change.subject)
                    continue
                }
                if row.change.keepsWords, error != .notFound {
                    try await store.refuse(change: number, now: .now)
                    if awaited.contains(number) { refusals[number] = error } else if case .sendReply(let draft) = row.change {
                        run.refusedReplies.append(draft)
                    } else if case .sayInPlan(let draft) = row.change {
                        run.refusedLines.append(draft)
                    }
                    continue
                }
                try await store.drop(change: number)
                if awaited.contains(number) { refusals[number] = error } else { run.refused.append((row.change, error)) }
            }
        }
        return run
    }
}
