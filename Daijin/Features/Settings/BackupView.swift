import DaijinCore
import SwiftUI

/// The whole journal as one file, to keep where the user likes. With the money
/// only when they tick it, and then the page says what that means.
struct BackupView: View {
    @Environment(AppModel.self) private var model
    @State private var withMoney = false
    @State private var hasPassword = false
    @State private var password = ""
    @State private var again = ""
    @State private var progress = WorkProgress()
    @State private var work: Task<Void, Never>?
    @State private var file: URL?
    @State private var isSaving = false
    /// Counts backups put somewhere, for the hand to feel.
    @State private var saves = 0

    var body: some View {
        Page {
            CatView(pose: .backup).frame(width: 220).frame(maxWidth: .infinity).padding(.vertical, Space.medium)
            FigureRow(name: "Last backup", figure: model.lastBackupAt?.stamp ?? "Never")
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("backup-last")
            Toggle("With payments and cards", isOn: $withMoney)
                .tint(Color.secondaryInk)
                .accessibilityIdentifier("backup-money")
            if withMoney {
                Text("The file then holds what you paid.").foregroundStyle(Color.secondaryInk).accessibilityIdentifier("backup-money-note")
            }
            Toggle("Password", isOn: $hasPassword)
                .tint(Color.secondaryInk)
                .accessibilityIdentifier("backup-password-toggle")
            if hasPassword {
                SecureField("Password", text: $password)
                    .textContentType(.newPassword)
                    .accessibilityIdentifier("backup-password")
                SecureField("The same again", text: $again)
                    .textContentType(.newPassword)
                    .accessibilityIdentifier("backup-password-again")
                Text(!again.isEmpty && again != password ? "The two are not the same." : "Nobody can open the file without it, not even Daijin.")
                    .foregroundStyle(Color.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("backup-password-note")
            } else {
                Text("Anyone with the file can read it.").foregroundStyle(Color.secondaryInk)
            }
        }
        .disabled(work != nil)
        .navigationTitle("Back up")
        .navigationBarTitleDisplayMode(.inline)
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
                WideButton("Make a backup", action: make)
                    .disabled(hasPassword && (password.isEmpty || password != again))
                    .accessibilityIdentifier("backup-make")
            }
        }
        .fileMover(isPresented: $isSaving, file: file) { result in
            switch result {
            case .success:
                model.preferences.lastBackupAt = .now
                saves += 1
            case .failure: model.problem = "The backup wasn’t saved. Try another place."
            }
            tidy()
        } onCancellation: {
            tidy()
        }
        .sensoryFeedback(Haptic.saved, trigger: saves)
        .interactiveDismissDisabled(work != nil)
        .onDisappear { work?.cancel() }
    }

    private func make() {
        progress.start()
        work = Task {
            defer { work = nil }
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
    private func tidy() {
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
        password = ""
        again = ""
        hasPassword = false
    }
}
