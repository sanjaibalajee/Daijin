import DaijinCore
import SwiftUI

/// Files a purchase, for every visit to the shop unless the user says otherwise, and
/// shows what that changes. In Review a tap on a category is the answer.
struct CategoryDecisionSheet: View {
    /// Purchases from one merchant.
    var rows: [EntryRow]
    var suggestion: SpendingCategory.ID?
    /// Asked by Review, where it stays until it is answered and the first tap answers.
    var isQuestion = false

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.reviewFlow) private var flow
    @State private var categoryID: SpendingCategory.ID?
    @State private var scope = CategoryScope.justThisOne
    @State private var selectedID: LedgerEntry.ID?
    @State private var preview: MerchantRulePreview?
    @State private var isSaving = false

    private struct PreviewKey: Equatable {
        var categoryID: SpendingCategory.ID?
        var entryID: LedgerEntry.ID?
    }

    var body: some View {
        NavigationStack {
            Page(rowsSetHeight: true) {
                // What it is about comes before the answers.
                if rows.count == 1 { EntryRowView(row: rows[0], showsDate: true) }
                CategoryGrid(selection: choice, suggestion: isQuestion ? nil : suggestion)
                    .padding(.vertical, Space.small)
                if canRemember {
                    scopeOption(.rememberForMerchant, "Always for \(name)")
                    scopeOption(.justThisOne, "Only this one")
                }
                if rows.count > 1 || scope == .rememberForMerchant { Gap() }
                affected
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isQuestion {
                    ToolbarItem(placement: .topBarTrailing) { Button("Later") { flow.later(or: dismiss) } }
                } else {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            }
            // Without a guess, Review needs no button: the tap on a category is enough.
            .asks(!isQuestion || suggestion != nil) {
                WideButton(saveTitle, isBusy: isSaving, action: save)
                    .disabled(!canSave)
                    .accessibilityIdentifier("apply-category")
            }
            .onAppear(perform: prepare)
            // The one that was marked is filed, or gone.
            .onChange(of: rows.map(\.id)) { _, ids in if !ids.contains(where: { $0 == selectedID }) { selectedID = ids.first } }
            .task(id: PreviewKey(categoryID: categoryID, entryID: selectedID)) { await loadPreview() }
        }
        .lockedByMoney()
        .presentsProblems()
    }

    // MARK: - Sections

    private func scopeOption(_ option: CategoryScope, _ title: String) -> some View {
        Button {
            withAnimation(Motion.gentle(Motion.quick)) { scope = option }
        } label: {
            HStack(spacing: Space.medium) {
                Image(systemName: scope == option ? "checkmark.circle.fill" : "circle")
                    .imageScale(.large)
                    .foregroundStyle(scope == option ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.secondaryInk))
                Text(title).multilineTextAlignment(.leading)
            }
            .frame(minHeight: Row.height)
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(scope == option ? .isSelected : [])
        .accessibilityIdentifier(option == .justThisOne ? "scope-one" : "scope-merchant")
    }

    @ViewBuilder
    private var affected: some View {
        switch scope {
        case .justThisOne:
            Section {
                ForEach(rows) { row in
                    if rows.count > 1 {
                        Button { selectedID = row.id } label: {
                            HStack {
                                EntryRowView(row: row, showsDate: true)
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.primary)
                                    .opacity(selectedID == row.id ? 1 : 0)
                            }
                        }
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(selectedID == row.id ? .isSelected : [])
                    }
                }
            }
        case .rememberForMerchant:
            if let preview {
                Section {
                    ForEach(preview.affected) { row in EntryRowView(row: row, showsDate: true) }
                } header: {
                    Text(preview.affected.count == 1 ? "Changes 1 payment, and the ones to come" : "Changes \(preview.affected.count) payments, and the ones to come")
                        .type(.sub)
                        .textCase(nil)
                }
            }
        }
    }

    // MARK: - State

    private var name: String { rows.first?.entry.merchantName ?? "Purchase" }
    private var isNamed: Bool { rows.first?.entry.merchantKey.isEmpty == false }
    private var canRemember: Bool { isNamed && MerchantIdentity(name: name).canBeRemembered }

    private var canSave: Bool { categoryID != nil && !isSaving }

    /// In Review, choosing is answering.
    private var choice: Binding<SpendingCategory.ID?> {
        Binding { categoryID } set: { chosen in
            categoryID = chosen
            if isQuestion { save() }
        }
    }

    private var saveTitle: String {
        guard let category = model.categories.first(where: { $0.id == categoryID }) else { return "Choose a category" }
        return scope == .rememberForMerchant ? "Always \(category.name)" : category.name
    }

    private func prepare() {
        guard selectedID == nil else { return }
        selectedID = rows.first?.id
        categoryID = suggestion
        // A shop is nearly always one thing, and Undo takes it back.
        scope = canRemember ? .rememberForMerchant : .justThisOne
    }

    private func loadPreview() async {
        guard canRemember, let categoryID, let selectedID, let store = model.store else {
            preview = nil
            return
        }
        do {
            preview = nil
            preview = try await store.previewRemembering(categoryID, from: selectedID)
        } catch is CancellationError {
            return
        } catch {
            model.problem = "Daijin couldn’t check what this would change. Close this and try again."
        }
    }

    private func save() {
        guard let categoryID, let selectedID, !isSaving else { return }
        let scope = scope
        // With only one of several answered, the question stays for the others.
        let asksOn = flow != nil && isQuestion && scope == .justThisOne && rows.count > 1
        let categoryName = model.categories.first { $0.id == categoryID }?.name ?? ""
        let message = scope == .rememberForMerchant ? "Always \(categoryName) for \(name) now" : "\(name) is \(categoryName)"
        isSaving = true
        Task {
            let saved = await model.perform(message) { store in
                try await store.categorize(selectedID, as: categoryID, scope: scope).undo
            }
            isSaving = false
            guard saved else { return }
            if asksOn { self.categoryID = suggestion } else { flow.answered(or: dismiss) }
        }
    }
}
