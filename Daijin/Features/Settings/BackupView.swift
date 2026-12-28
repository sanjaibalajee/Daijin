import DaijinCore
import SwiftUI
import UniformTypeIdentifiers

/// What is safe right now and what isn't, and everything that puts the journal
/// somewhere, brings it back or takes it away.
struct BackupView: View {
    @Environment(AppModel.self) private var model
    @State private var figures = SettingsFigures()
    /// Visits that came after the last backup. `nil` until counted, and without a backup.
    @State private var newVisits: Int?
    @State private var isMaking = false
    @State private var isPicking = false
    @State private var isErasing = false

    var body: some View {
        Page(rowsSetHeight: true) {
            // A sample is nothing to keep, and is cleared from Settings instead.
            if !model.isDemo {
                CatView(pose: .backup).frame(width: 220).frame(maxWidth: .infinity).padding(.vertical, Space.medium)
                standing("Visits and photos", model.lastBackupAt).accessibilityIdentifier("backup-last")
                if model.preferences.money != .undecided {
                    standing("Payments and cards", model.preferences.lastMoneyBackupAt).accessibilityIdentifier("backup-last-money")
                }
                Text(words)
                    .type(.sub)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, Space.small)
                    .accessibilityIdentifier("backup-iphone")
                WideButton("Make a backup") { isMaking = true }
                    .padding(.vertical, Space.medium)
                    .accessibilityIdentifier("backup-start")
                Button { isPicking = true } label: { SettingLabel(setting: .restore) }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier(Setting.restore.identifier)
            }
            SettingLink(.export)
            SettingLink(.storage, figures)
            if !model.isDemo {
                Gap()
                erasing.frame(minHeight: Row.height)
                if let problem = model.moneyLock.message {
                    Text(problem)
                        .foregroundStyle(Color.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: Row.height)
                        .accessibilityIdentifier("erase-lock-message")
                }
            }
        }
        .disabled(model.isErasing)
        .interactiveDismissDisabled(model.isErasing)
        .navigationTitle(Setting.backup.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isMaking) { MakeBackupView() }
        // It opens on the root, over whatever is there: the first launch and Files do the same.
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.daijinBackup]) { result in
            switch result {
            case .success(let url): model.openBackup(url)
            case .failure: model.problem = "That file couldn’t be opened. Try again."
            }
        }
        .task { figures = await model.settingsFigures() }
        .task(id: model.lastBackupAt) { await count() }
    }

    // MARK: - What is safe

    private func standing(_ name: String, _ date: Date?) -> some View {
        HStack(spacing: Space.medium) {
            IconSlot(date == nil ? "exclamationmark" : "checkmark", tint: date == nil ? .honey : .leaf)
            FigureRow(name: name, figure: date?.stamp ?? "Not backed up")
        }
        .accessibilityElement(children: .combine)
    }

    private var words: String {
        let own = model.leavesPaymentsOut
            ? "Your iPhone’s own backup has your visits and photos, if it is on. It leaves payments out, because some come from email."
            : "Your iPhone’s own backup has a copy too, if it is on."
        guard let newVisits, newVisits > 0 else { return own }
        return (newVisits == 1 ? "1 visit is newer than your backup. " : "\(newVisits) visits are newer than your backup. ") + own
    }

    private func count() async {
        guard !model.isDemo, let last = model.lastBackupAt else { return newVisits = nil }
        newVisits = try? await model.personalJournal?.visits().count { $0.createdAt > last }
    }

    // MARK: - Erasing

    private var erasing: some View {
        Button(role: .destructive) { isErasing = true } label: {
            HStack(spacing: Space.medium) {
                SettingName(.erase).foregroundStyle(.red)
                if model.isErasing { ProgressView() }
            }
        }
        .accessibilityIdentifier(Setting.erase.identifier)
        .confirmationDialog("Erase everything?", isPresented: $isErasing, titleVisibility: .visible) {
            Button("Back up first") { isMaking = true }
            Button("Erase everything", role: .destructive) {
                Task {
                    // Whoever may not see Money may not take it away either.
                    if model.isMoneyLocked { guard await model.moneyLock.unlock(reason: "Erase everything") else { return } }
                    await model.eraseEverything()
                }
            }
        } message: {
            Text(warning)
        }
    }

    private var warning: String {
        let lost = "Deletes every payment, visit and photo in Daijin on this iPhone."
        let account = model.social.isSignedIn ? " You are signed out of Friends, and your account and what friends see stay until you delete the account." : ""
        let last = model.lastBackupAt.map { " Your last backup is from \($0.stamp)." } ?? " You have no backup."
        return lost + account + last + " This can’t be undone."
    }
}

/// The whole journal as one file, to keep where the user likes: with payments
/// and a password unless they say otherwise, and then it says what that means.
struct MakeBackupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// `nil` until the user chose. Payments go along for whoever has some.
    @State private var chosenMoney: Bool?
    @State private var hasPassword = true
    @State private var password = ""
    @State private var again = ""
    @State private var progress = WorkProgress()
    @State private var work: Task<Void, Never>?
    @State private var file: URL?
    @State private var isSaving = false
    @State private var isSaved = false

    /// Shorter ones are guessed.
    private static let shortest = 8

    private var withMoney: Bool { chosenMoney ?? (model.preferences.money != .undecided) }

    var body: some View {
        NavigationStack {
            Group {
                if isSaved { saved } else { form }
            }
            .navigationTitle("Make a backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isSaved, work == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            }
        }
        .fileMover(isPresented: $isSaving, file: file) { result in
            switch result {
            case .success:
                model.preferences.lastBackupAt = .now
                if withMoney { model.preferences.lastMoneyBackupAt = .now }
                isSaved = true
            case .failure: model.problem = "The backup wasn’t saved. Try another place."
            }
            tidy()
        } onCancellation: {
            tidy()
        }
        .sensoryFeedback(Haptic.saved, trigger: isSaved)
        .interactiveDismissDisabled(work != nil)
        .presentsProblems()
        .onDisappear { work?.cancel() }
    }

    private var form: some View {
        Page {
            Toggle("With payments and cards", isOn: Binding { withMoney } set: { chosenMoney = $0 })
                .tint(Tint.leaf.color)
                .accessibilityIdentifier("backup-money")
            if !withMoney, model.preferences.money != .undecided {
                note("Payments and cards are then only on this iPhone.").accessibilityIdentifier("backup-money-note")
            }
            Toggle("Password", isOn: $hasPassword)
                .tint(Tint.leaf.color)
                .accessibilityIdentifier("backup-password-toggle")
            if hasPassword {
                SecureField("Password", text: $password)
                    .textContentType(.newPassword)
                    .accessibilityIdentifier("backup-password")
                SecureField("The same again", text: $again)
                    .textContentType(.newPassword)
                    .accessibilityIdentifier("backup-password-again")
            }
            note(passwordWords).accessibilityIdentifier("backup-password-note")
            if let problem = model.moneyLock.message { note(problem) }
        }
        .motion(Motion.move, value: [withMoney, hasPassword])
        .disabled(work != nil)
        .bottomAction {
            if work != nil {
                VStack(spacing: Space.small) {
                    ProgressView(value: progress.share)
                        .tint(.primary)
                        .accessibilityLabel("Making the backup")
                        .accessibilityIdentifier("backup-progress")
                    QuietButton("Cancel") { work?.cancel() }
                }
            } else {
                WideButton("Choose where to keep it", action: make)
                    .disabled(hasPassword && (password.count < Self.shortest || password != again))
                    .accessibilityIdentifier("backup-make")
            }
        }
    }

    private var saved: some View {
        CenteredPage {
            CatNote(withMoney ? "Your visits, photos and payments are safe" : "Your visits and photos are safe", .jump)
                .accessibilityIdentifier("backup-saved")
        }
        .pageGround()
        .bottomAction { WideButton("Done") { dismiss() }.accessibilityIdentifier("backup-done") }
    }

    private func note(_ words: String) -> some View {
        Text(words).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
    }

    private var passwordWords: String {
        guard hasPassword else {
            return "Anyone who gets the file can see your photos and where you were\(withMoney ? ", and what you paid" : "")."
        }
        if !password.isEmpty, password.count < Self.shortest { return "At least \(Self.shortest) characters." }
        if !again.isEmpty, again != password { return "The two are not the same." }
        return "At least \(Self.shortest) characters. Write it down: nobody can open the file without it, not even Daijin."
    }

    private func make() {
        progress.start()
        work = Task {
            defer { work = nil }
            // The file holds amounts, so whoever may not see Money may not take them along.
            if withMoney, model.isMoneyLocked { guard await model.moneyLock.unlock(reason: "Back up your payments") else { return } }
            do {
                let made = try await model.makeBackup(withMoney: withMoney, password: hasPassword ? password : nil, progress: progress.step)
                // Left meanwhile: nobody is there to say where it goes.
                guard !Task.isCancelled else { return try FileManager.default.removeItem(at: made) }
                file = made
                isSaving = true
            } catch is CancellationError {
            } catch {
                model.problem = (error as? BackupError)?.errorDescription
                    ?? "The backup couldn’t be made. Unlock your iPhone, check that it has room, and try again."
            }
        }
    }

    /// A file that wasn't put anywhere is no backup, and would only take room.
    /// What was typed stays, for another try.
    private func tidy() {
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }
}
