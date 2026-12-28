import DaijinCore
import SwiftUI

/// Files a purchase, once or for every visit to the shop, and shows what each
/// choice would change before anything happens.
struct CategoryDecisionSheet: View {
    /// Purchases from one merchant.
    var rows: [EntryRow]
    var suggestion: SpendingCategory.ID?
    /// Asked by Review, where it stays until it is answered.
    var isQuestion = false

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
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
            Page {
                // What it is about comes before the answers.
                if rows.count == 1 { EntryRowView(row: rows[0], showsDate: true) }
                CategoryGrid(selection: $categoryID, suggestion: suggestion)
                    .padding(.vertical, Space.small)
                if canRemember {
                    scopeOption(.justThisOne, "Just this one")
                    scopeOption(.rememberForMerchant, "Remember for this merchant")
                }
                if rows.count > 1 || scope == .rememberForMerchant { Gap() }
                affected
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(isQuestion ? "Later" : "Cancel") { dismiss() } }
            }
            .bottomAction {
                Button(action: save) {
                    Text(saveTitle)
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: Row.target)
                }
                .prominentAction()
                .buttonBorderShape(.capsule)
                .disabled(!canSave)
                .accessibilityIdentifier("apply-category")
            }
            .onAppear(perform: prepare)
            .task(id: PreviewKey(categoryID: categoryID, entryID: selectedID)) { await loadPreview() }
        }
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
            .frame(minHeight: Row.target)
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
                    Text(preview.affected.count == 1 ? "Changes 1 purchase" : "Changes \(preview.affected.count) purchases")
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

    /// Remembering waits for its preview, so nobody agrees to changes unseen.
    private var canSave: Bool {
        categoryID != nil && !isSaving && (scope == .justThisOne || preview != nil)
    }

    private var saveTitle: String {
        guard let category = model.categories.first(where: { $0.id == categoryID }) else { return "Choose a category" }
        return scope == .rememberForMerchant ? "Remember as \(category.name)" : "File under \(category.name)"
    }

    private func prepare() {
        guard selectedID == nil else { return }
        selectedID = rows.first?.id
        categoryID = suggestion
        // Several visits to one shop make remembering the likelier wish.
        scope = canRemember && rows.count > 1 ? .rememberForMerchant : .justThisOne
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
        let categoryName = model.categories.first { $0.id == categoryID }?.name ?? ""
        let message = scope == .rememberForMerchant ? "\(name) remembered as \(categoryName)" : "Filed under \(categoryName)"
        isSaving = true
        Task {
            let saved = await model.perform(message) { store in
                try await store.categorize(selectedID, as: categoryID, scope: scope).undo
            }
            isSaving = false
            if saved { dismiss() }
        }
    }
}
