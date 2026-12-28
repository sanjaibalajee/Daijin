import DaijinCore
import SwiftUI

/// What is in a backup, and bringing it back. The whole file is read before
/// anything shows, and until the user says so nothing has changed.
struct RestoreView: View {
    var file: BackupFile
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.reading
    @State private var password = ""
    @State private var isWrong = false
    @State private var withMoney = true
    /// Something of the user's own is here, so adding and replacing differ.
    @State private var hasOwn = true
    @State private var isReplacing = false
    @State private var progress = WorkProgress()
    @State private var brought = 0

    private enum Step {
        case reading
        case password
        case contents(CheckedBackup)
        case working
        case done(Backup.Outcome)
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .pageGround()
                .navigationTitle("Backup")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if !isWorking {
                        ToolbarItem(placement: isDone ? .confirmationAction : .cancellationAction) {
                            Button(isDone ? "Done" : "Cancel") { dismiss() }.accessibilityIdentifier("restore-close")
                        }
                    }
                }
        }
        .interactiveDismissDisabled(isWorking)
        .sensoryFeedback(Haptic.saved, trigger: brought)
        .presentsProblems()
        .task { await begin() }
    }

    private var isWorking: Bool { if case .working = step { true } else { false } }
    private var isDone: Bool { if case .done = step { true } else { false } }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .reading: waiting("Reading the backup")
        case .working: waiting("Bringing it back")
        case .password: asking
        case .contents(let backup): showing(backup)
        case .done(let outcome): note(Self.words(for: outcome)) { CatMotion(.jump) }.accessibilityIdentifier("restore-done")
        case .failed(let message): note(message, .sad).accessibilityIdentifier("restore-failed")
        }
    }

    private func waiting(_ words: String) -> some View {
        VStack(spacing: Space.large) {
            CatMotion(.walk).frame(width: 156)
            ProgressView(value: progress.share).tint(.primary).frame(maxWidth: 220).accessibilityLabel(words)
            Text(words).foregroundStyle(Color.secondaryInk)
        }
        .padding(Space.page)
        .accessibilityIdentifier("restore-progress")
    }

    /// Scrolls, for a long line at the largest sizes.
    private func note(_ words: String, _ art: CatArt) -> some View { note(words) { CatView(pose: art) } }

    private func note(_ words: String, @ViewBuilder art: () -> some View) -> some View {
        ScrollView { CatNote(line: words, art: art).padding(.vertical, Space.extraLarge).frame(maxWidth: .infinity) }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.center, for: .alignment)
    }

    // MARK: - Password

    private var asking: some View {
        Page {
            SecureField("Password", text: $password)
                .textContentType(.password)
                .submitLabel(.go)
                .onSubmit(open)
                .accessibilityIdentifier("restore-password")
            if isWrong {
                Text("That password doesn’t open this backup.").foregroundStyle(Color.secondaryInk).accessibilityIdentifier("restore-wrong")
            }
        }
        .bottomAction {
            WideButton("Open", action: open).disabled(password.isEmpty).accessibilityIdentifier("restore-open")
        }
    }

    // MARK: - Contents

    private func showing(_ backup: CheckedBackup) -> some View {
        let contents = backup.contents
        return Page(rowsSetHeight: true) {
            row("Made", contents.madeAt.stamp)
            row("Visits", contents.visitCount.formatted())
            if let first = contents.firstVisitAt, let last = contents.lastVisitAt { row("From", Self.months(first, last)) }
            row("Photos", contents.photoCount.formatted())
            if contents.savedCount > 0 { row("Want to go", contents.savedCount.formatted()) }
            if contents.companionCount > 0 { row("People you were with", contents.companionCount.formatted()) }
            if contents.missingPhotoCount > 0 {
                Text(contents.missingPhotoCount == 1 ? "1 photo was already missing when it was made." : "\(contents.missingPhotoCount) photos were already missing when it was made.")
                    .foregroundStyle(Color.secondaryInk)
                    .frame(minHeight: Row.height)
            }
            if let count = contents.paymentCount, count > 0 {
                Gap()
                Toggle(count == 1 ? "With 1 payment" : "With \(count.formatted()) payments", isOn: $withMoney)
                    .tint(Tint.leaf.color)
                    .frame(minHeight: Row.height)
                    .accessibilityIdentifier("restore-money")
            }
        }
        .accessibilityIdentifier("restore-contents")
        .bottomAction {
            VStack(spacing: Space.small) {
                if let problem = model.moneyLock.message {
                    Text(problem).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
                WideButton(hasOwn ? "Add to what is here" : "Bring it back") { bring(backup, hasOwn ? .merge : .replace) }
                    .accessibilityIdentifier("restore-add")
                if hasOwn {
                    QuietButton("Replace what is here") { isReplacing = true }
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("restore-replace")
                        .confirmationDialog("Replace what is here?", isPresented: $isReplacing, titleVisibility: .visible) {
                            Button("Replace", role: .destructive) { replace(with: backup, takesPayments: contents.hasMoney && withMoney) }
                        } message: {
                            Text(warning(contents))
                        }
                }
            }
        }
    }

    /// Whoever may not see Money may not take its payments away either.
    private func replace(with backup: CheckedBackup, takesPayments: Bool) {
        Task {
            if takesPayments, model.isMoneyLocked { guard await model.moneyLock.unlock(reason: "Replace your payments") else { return } }
            bring(backup, .replace)
        }
    }

    private func warning(_ contents: BackupContents) -> String {
        var words = "Every visit and photo in your journal now is deleted, and those in the backup take their place."
        if model.social.isSignedIn { words += " Friends lose the visits that aren’t in it." }
        if contents.hasMoney, withMoney { words += " So is every payment, and your sources have to be connected again." }
        return words + " This can’t be undone."
    }

    private func row(_ name: String, _ figure: String) -> some View {
        FigureRow(name: name, figure: figure).accessibilityElement(children: .combine)
    }

    /// "Mar 2026 – Dec 2026"
    private static func months(_ first: Date, _ last: Date) -> String {
        let style = Date.FormatStyle.dateTime.month(.abbreviated).year(), from = first.formatted(style), to = last.formatted(style)
        return from == to ? from : "\(from) – \(to)"
    }

    private static func words(for outcome: Backup.Outcome) -> String {
        let visits = outcome.visitCount == 1 ? "1 visit" : "\(outcome.visitCount.formatted()) visits"
        let payments = outcome.paymentCount == 1 ? "1 payment" : "\(outcome.paymentCount.formatted()) payments"
        return switch (outcome.visitCount, outcome.paymentCount) {
        case (0, 0): "Everything in it was here already"
        case (_, 0): "\(visits) brought back"
        case (0, _): "\(payments) brought back"
        default: "\(visits) and \(payments) brought back"
        }
    }

    // MARK: - Work

    private func begin() async {
        #if DEBUG
        if let made = Self.stepToShow { return step = made }
        #endif
        guard case .reading = step else { return }
        do {
            try await BackupFile.fetch(file.url)
            if try Backup.needsPassword(at: file.url) { step = .password } else { await read(nil) }
        } catch {
            fail(error)
        }
    }

    private func open() {
        guard !password.isEmpty else { return }
        isWrong = false
        step = .reading
        Task { await read(password) }
    }

    private func read(_ password: String?) async {
        progress.start()
        do {
            let backup = try await Backup.check(file.url, password: password, progress: progress.step)
            let journal = try await model.openJournal().personal
            // Only where nothing at all would be lost is replacing the quiet way.
            // A ledger that can't be read may hold anything.
            var hasLedger = true
            if let ledger = model.personalStore {
                // Every ledger starts out with cash.
                let entries = try await ledger.entryCount(), accounts = try await ledger.accounts(includingArchived: true)
                hasLedger = entries > 0 || accounts.count > 1
            }
            let visits = try await journal.visits(), saved = try await journal.savedPlaces()
            hasOwn = !visits.isEmpty || !saved.isEmpty || hasLedger
            self.password = ""
            step = .contents(backup)
        } catch BackupError.wrongPassword {
            isWrong = true
            step = .password
        } catch {
            fail(error)
        }
    }

    private func bring(_ backup: CheckedBackup, _ way: Backup.Way) {
        progress.start()
        step = .working
        Task {
            guard let outcome = await model.bringBack(backup, way, withMoney: withMoney, progress: progress.step) else {
                // `problem` says why. What was read is still good to try again.
                step = .contents(backup)
                return
            }
            brought += 1
            step = .done(outcome)
        }
    }

    private func fail(_ error: any Error) {
        if error is CancellationError { return }
        step = .failed((error as? BackupError)?.errorDescription ?? "The backup couldn’t be read. Check that the file is still there, and open it again.")
    }
}

#if DEBUG
/// `-restoreScreen password|working|done|failed`: that step, without a file.
extension RestoreView {
    private static var stepToShow: Step? {
        switch UserDefaults.standard.string(forKey: "restoreScreen") {
        case "password": .password
        case "working": .working
        case "done": .done(Backup.Outcome(visitCount: 42, paymentCount: 0, obsoleteFiles: []))
        case "failed": .failed(BackupError.damaged.errorDescription ?? "")
        default: nil
        }
    }
}
#endif
