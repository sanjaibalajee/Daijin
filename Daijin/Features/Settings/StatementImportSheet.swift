import DaijinCore
import SwiftUI

/// A password if the file needs one, then a look before anything is saved.
struct StatementImportSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            Group {
                switch model.statements.step {
                case .password(let wasWrong): PasswordStep(wasWrong: wasWrong)
                case .preview(let readout): PreviewStep(readout: readout)
                case nil: Color.ground
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.statements.close() } }
            }
        }
        .lockedByMoney()
        .presentsProblems()
    }
}

private struct PasswordStep: View {
    var wasWrong: Bool
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        Page {
            SecureField("PDF password", text: $password)
                // Not an account password: Keychain must not offer to keep it.
                .textContentType(.oneTimeCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($isFocused)
                .onSubmit(open)
                .accessibilityIdentifier("pdf-password")
            Text(wasWrong ? "That password didn’t open the PDF. Your bank’s email says what it is." : "Your bank’s email says what it is.")
                .foregroundStyle(Color.secondaryInk)
        }
        .navigationTitle("Locked PDF")
        .bottomAction {
            WideButton("Open", action: open)
                .disabled(password.isEmpty || model.statements.isWorking)
                .accessibilityIdentifier("open-pdf")
        }
        .onAppear { isFocused = true }
    }

    private func open() {
        guard !password.isEmpty else { return }
        let once = password
        password = ""
        Task { await model.statements.unlock(with: once) }
    }
}

private struct PreviewStep: View {
    var readout: StatementReadout
    @Environment(AppModel.self) private var model
    @State private var adding: Account?

    private var statements: StatementModel { model.statements }

    var body: some View {
        Page(rowsSetHeight: true) {
            accountMenu
            StatementFigures(
                period: readout.period, rowCount: readout.rows.count,
                opening: readout.totals.openingMinor, closing: readout.totals.closingMinor, isCard: readout.layout.isCard
            )
            row("Money out", total { $0 < 0 })
            row("Money in", total { $0 > 0 })
            if let plan = statements.plan {
                Gap()
                row("New", plan.added.formatted())
                row("Already here", (plan.matched + plan.covered).formatted())
                if plan.toAsk > 0 { row("To check in Review", plan.toAsk.formatted()) }
            }
            if !readout.problems.isEmpty || statements.plan?.hasOtherDigits == true {
                Gap()
                if statements.plan?.hasOtherDigits == true, let digits = readout.digits {
                    ProblemRow(text: "The statement is for the one ending \(digits)")
                }
                ForEach(Array(readout.problems.enumerated()), id: \.offset) { ProblemRow(text: $1.text) }
            }
            Gap()
            ForEach(readout.rows, id: \.position) { PaymentRow(payment: $0.candidate) }
        }
        .navigationTitle(readout.layout.title)
        .bottomAction {
            WideButton(isReady ? "Import" : readout.layout.isCard ? "Choose a card" : "Choose an account") {
                Task { await statements.importStatement() }
            }
            .disabled(!isReady || statements.isWorking)
            .accessibilityIdentifier("confirm-import")
        }
        .sheet(item: $adding) { account in
            AccountEditor(account: account, isNew: true) { id in Task { await statements.choose(id) } }
        }
    }

    private var isReady: Bool { statements.accountID != nil || statements.newAccount != nil }

    private var accountMenu: some View {
        Menu {
            Picker("Account", selection: Binding(get: { statements.accountID }, set: { id in
                if let id { Task { await statements.choose(id) } }
            })) {
                ForEach(accounts) { Text($0.fullName).tag(Account.ID?.some($0.id)) }
            }
            .pickerStyle(.inline)
            Button("New account", systemImage: "plus") {
                adding = .named(by: readout.namedBy)
            }
        } label: {
            FigureRow(
                name: readout.layout.isCard ? "Card" : "Account",
                figure: model.accounts.first { $0.id == statements.accountID }?.fullName
                    ?? statements.newAccount.map { "\($0.fullName), new" } ?? "Choose",
                symbol: "chevron.up.chevron.down"
            )
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("statement-account")
    }

    private var accounts: [Account] {
        model.spendingAccounts.filter { $0.kind == (readout.layout.isCard ? .creditCard : .bank) }
    }

    private func row(_ name: String, _ figure: String) -> some View {
        FigureRow(name: name, figure: figure).accessibilityElement(children: .combine)
    }

    private func total(where isIncluded: (Int64) -> Bool) -> String {
        let minor = readout.rows.map(\.candidate.amount.minorUnits).filter(isIncluded).reduce(0, +)
        return Money.inr(paise: abs(minor)).formatted()
    }
}
