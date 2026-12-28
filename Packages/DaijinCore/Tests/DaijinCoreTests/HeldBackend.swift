import Foundation
@testable import DaijinCore

/// A connection on which one answer can be held back: the server has done its
/// part, and the phone hasn't heard yet.
actor HeldBackend: SocialBackend {
    enum Answer { case changes, together, upload, fetch }

    private let line: ScriptedSocial.Phone
    private var holding: Answer?
    private var held: CheckedContinuation<Void, Never>?
    private var arrival: CheckedContinuation<Void, Never>?
    /// The pictures it was told are about to be asked for, call by call.
    private(set) var prepared: [[String]] = []

    init(_ line: ScriptedSocial.Phone) { self.line = line }

    /// The next such answer stays on the way until `release()`.
    func holdNext(_ answer: Answer) { holding = answer }

    /// Returns once that answer is on the way.
    func untilHeld() async {
        guard held == nil else { return }
        await withCheckedContinuation { arrival = $0 }
    }

    func release() {
        held?.resume()
        held = nil
    }

    private func pass(_ answer: Answer) async {
        guard holding == answer else { return }
        holding = nil
        await withCheckedContinuation {
            held = $0
            arrival?.resume()
            arrival = nil
        }
    }

    func changes(after cursor: SocialCursor?, limit: Int) async throws -> SocialChanges {
        let page = try await line.changes(after: cursor, limit: limit)
        await pass(.changes)
        return page
    }

    func together() async throws -> Together {
        let answer = try await line.together()
        await pass(.together)
        return answer
    }

    func session() async throws -> SocialSession? { try await line.session() }
    func signIn(with credential: AppleCredential) async throws -> SocialSession { try await line.signIn(with: credential) }
    func signOut() async throws { try await line.signOut() }
    func saveProfile(_ draft: ProfileDraft) async throws -> SocialProfile { try await line.saveProfile(draft) }
    func handleStatus(_ handle: String) async throws -> HandleStatus { try await line.handleStatus(handle) }
    func setAvatar(_ path: String?) async throws -> SocialProfile { try await line.setAvatar(path) }
    func setFindable(_ isFindable: Bool) async throws { try await line.setFindable(isFindable) }
    func invitedProfile(handle: String) async throws -> SocialProfile? { try await line.invitedProfile(handle: handle) }
    func agree(_ version: Int) async throws { try await line.agree(version) }
    func exportMe() async throws -> Data { try await line.exportMe() }
    func deleteAccount() async throws -> AppleOutcome { try await line.deleteAccount() }
    func push(_ change: SocialChange) async throws { try await line.push(change) }
    func save(_ visit: VisitUpload, revision: Int?, again: Bool) async throws -> Int? {
        try await line.save(visit, revision: revision, again: again)
    }
    func uploadPhoto(from file: URL, to path: String) async throws {
        try await line.uploadPhoto(from: file, to: path)
        await pass(.upload)
    }
    func removePhotos(at paths: [String]) async throws { try await line.removePhotos(at: paths) }
    func registerPushToken(_ registration: PushRegistration) async throws { try await line.registerPushToken(registration) }
    func removePushToken(deviceID: String) async throws { try await line.removePushToken(deviceID: deviceID) }
    func setCloseFriend(_ id: SocialProfile.ID, _ isClose: Bool) async throws { try await line.setCloseFriend(id, isClose) }
    func savePushChoices(_ choices: PushChoices, silent: [SocialProfile.ID]?) async throws { try await line.savePushChoices(choices, silent: silent) }
    func fetchPhoto(at path: String, to file: URL) async throws {
        try await line.fetchPhoto(at: path, to: file)
        await pass(.fetch)
    }
    func preparePhotos(at paths: [String]) async { prepared.append(paths) }
    func findProfiles(handlePrefix: String) async throws -> [SocialProfile] { try await line.findProfiles(handlePrefix: handlePrefix) }
    func requestFriend(_ id: SocialProfile.ID) async throws -> Friendship.Status { try await line.requestFriend(id) }
    func acceptFriend(_ id: SocialProfile.ID) async throws { try await line.acceptFriend(id) }
    func removeFriend(_ id: SocialProfile.ID) async throws -> Bool { try await line.removeFriend(id) }
    func block(_ id: SocialProfile.ID) async throws { try await line.block(id) }
    func unblock(_ id: SocialProfile.ID) async throws { try await line.unblock(id) }
    func blockedProfiles() async throws -> [BlockedProfile] { try await line.blockedProfiles() }
    func report(_ report: SocialReport) async throws { try await line.report(report) }
    func send(_ change: TogetherChange) async throws { try await line.send(change) }
    func openNote(_ id: LeftNote.ID) async throws -> String { try await line.openNote(id) }
}
