import DaijinCore
import SwiftUI

/// What a card, or several of one bank together, may owe. The bank's number is
/// only saved here, by the user.
struct CreditLimitEditor: View {
    enum Subject {
        case proposal(LimitProposal)
        case card(CardStanding)
    }

    var subject: Subject
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.reviewFlow) private var flow
    @State private var amountText = ""
    @State private var covered: Set<Account.ID> = []
    @State private var isPrepared = false
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Page(rowsSetHeight: true) {
                AmountField(text: $amountText, isFocused: $isFocused).frame(minHeight: Row.height)
                if let proposal {
                    if let current = proposal.current { row("Now", current.formatted()) }
                    if let available = proposal.figures.availableMinor {
                        row("Available, \(proposal.seenAt.bankDay)", Money.inr(paise: available).formatted())
                    }
                    if let owed = proposal.figures.owedMinor { row("Owed, \(proposal.seenAt.bankDay)", Money.inr(paise: owed).formatted()) }
                }
                if cards.count > 1 {
                    Gap()
                    ForEach(cards) { choice($0) }
                }
                if case .card(let standing) = subject, standing.limit != nil {
                    Button("Remove limit", role: .destructive) { remove(standing) }
                        .foregroundStyle(.red)
                        .frame(minHeight: Row.height)
                        .accessibilityIdentifier("remove-limit")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: proposal == nil ? .cancellationAction : .topBarTrailing) { Button(proposal == nil ? "Cancel" : "Later") { flow.later(or: dismiss) } }
                // A form saves up here. What the bank's email says is a question, with its answers below.
                if proposal == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: save).disabled(!canSave).accessibilityIdentifier("save-card-limit")
                    }
                }
            }
            .asks(proposal != nil) {
                VStack(spacing: Space.small) {
                    WideButton("Save limit", action: save)
                        .disabled(!canSave)
                        .accessibilityIdentifier("save-card-limit")
                    if let proposal {
                        QuietButton(proposal.current.map { "Keep \($0.formatted())" } ?? "Don’t save this") { refuse(proposal) }
                            .accessibilityIdentifier("refuse-limit")
                    }
                }
            }
            .onAppear(perform: prepare)
        }
        .lockedByMoney()
        .presentsProblems()
    }

    private var canSave: Bool { amount != nil && !covered.isEmpty }

    private func row(_ name: String, _ figure: String) -> some View {
        FigureRow(name: name, figure: figure).accessibilityElement(children: .combine)
    }

    private func choice(_ card: Account) -> some View {
        let isChosen = covered.contains(card.id)
        return Button { covered.formSymmetricDifference([card.id]) } label: {
            HStack(spacing: Space.medium) {
                IconSlot { Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").imageScale(.large) }
                    .foregroundStyle(isChosen ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.secondaryInk))
                Text(card.fullName).multilineTextAlignment(.leading)
            }
            .frame(minHeight: Row.height)
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("limit-covers")
    }

    // MARK: - What is on screen

    private var proposal: LimitProposal? { if case .proposal(let proposal) = subject { proposal } else { nil } }
    private var amount: Money? { AmountInput.typed(amountText) }

    private var account: Account {
        switch subject {
        case .proposal(let proposal): proposal.account
        case .card(let standing): standing.account
        }
    }

    private var title: String { proposal.map(\.title) ?? "\(account.name) limit" }

    /// Cards of one bank can share a limit.
    private var cards: [Account] {
        guard let issuer = account.issuer, issuer != .other else { return [account] }
        return model.spendingAccounts.filter { $0.kind == .creditCard && $0.issuer == issuer }
    }

    private func prepare() {
        guard !isPrepared else { return }
        isPrepared = true
        switch subject {
        case .proposal(let proposal):
            amountText = AmountInput.fieldText(for: proposal.amount)
            covered = Set(proposal.cards.map(\.id))
        case .card(let standing):
            amountText = standing.limit.map { AmountInput.fieldText(for: $0.amount) } ?? ""
            covered = Set([standing.id] + standing.sharing)
            isFocused = standing.limit == nil
        }
    }

    // MARK: - Saving

    private func save() {
        guard let amount else { return }
        let cards = covered, proposed = proposal?.amount, asked = Set(proposal?.cards.map(\.id) ?? []), now = model.now
        finish("Limit saved") {
            try await $0.setCreditLimit(amount, for: cards, insteadOf: proposed, leavingOut: asked.subtracting(cards), now: now)
        }
    }

    private func remove(_ standing: CardStanding) {
        let cards = Set([standing.id] + standing.sharing), now = model.now
        finish("Limit removed") { try await $0.setCreditLimit(nil, for: cards, now: now) }
    }

    private func refuse(_ proposal: LimitProposal) {
        finish(proposal.current == nil ? "Not saved" : "Limit kept") { try await $0.refuseLimit(proposal.amount, for: Set(proposal.cards.map(\.id))) }
    }

    private func finish(_ message: String, _ change: @escaping @Sendable (LedgerStore) async throws -> LedgerUndo) {
        Task { if await model.perform(message, { try await change($0) }) { flow.answered(or: dismiss) } }
    }
}

extension LimitProposal {
    /// "Axis card limit". The limit may cover more than one card.
    var title: String { cards.count > 1 ? "\(account.issuer?.shortName ?? "") card limit" : "\(account.name) limit" }
}
