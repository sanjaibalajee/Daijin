import DaijinCore
import SwiftUI

/// Shops that never ask for a photo after a payment, and the way back.
struct QuietShopsView: View {
    @Environment(AppModel.self) private var model
    @State private var shops: [QuietShop]?

    var body: some View {
        Page {
            ForEach(shops ?? []) { shop in
                TakenBackRow(name: shop.name, action: "Ask again", identifiers: ("quiet-shop", "ask-again")) { await askAgain(shop) }
            }
        }
        .overlay { if shops?.isEmpty == true { CatNote("Every place may ask for a photo", .camera).accessibilityIdentifier("quiet-shops-empty") } }
        .motion(Motion.move, value: shops)
        .navigationTitle(Setting.quietShops.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do {
            shops = try await model.personalJournal?.quietShops()
        } catch {
            model.problem = "The shops couldn’t be loaded. Go back and try again."
        }
    }

    private func askAgain(_ shop: QuietShop) async {
        do {
            try await model.personalJournal?.askAgain(at: shop.merchantKey)
        } catch {
            model.problem = "That wasn’t saved. Try again."
        }
        await load()
    }
}

/// Shops whose payments never go to the Journal, and the way back.
struct ShopsWithoutVisitsView: View {
    @Environment(AppModel.self) private var model
    @State private var shops: [ShopWithoutVisits]?

    var body: some View {
        Page {
            ForEach(shops ?? []) { shop in
                TakenBackRow(name: shop.merchantName, action: "Allow", identifiers: ("shop-without-visits", "allow-visits")) {
                    guard await model.perform("\(shop.merchantName) can be a visit again", { try await $0.allowVisits(atShop: shop.merchantKey) }) else { return }
                    await model.keepJournal()
                }
            }
        }
        .overlay { if shops?.isEmpty == true { CatNote("Every place can be a visit", .pin).accessibilityIdentifier("shops-without-visits-empty") } }
        .motion(Motion.move, value: shops)
        .navigationTitle(Setting.shopsWithoutVisits.name)
        .navigationBarTitleDisplayMode(.inline)
        .ledgerBottomBar()
        .task(id: model.revision) {
            do {
                shops = try await model.store?.shopsWithoutVisits()
            } catch {
                model.problem = "The shops couldn’t be loaded. Go back and try again."
            }
        }
    }
}

/// A name, and the one button that takes back what was said about it.
struct TakenBackRow<Lead: View>: View {
    var name: String
    var action: String
    var identifiers: (row: String, action: String)
    var act: () async -> Void
    var lead: Lead
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isBusy = false

    init(name: String, action: String, identifiers: (row: String, action: String), act: @escaping () async -> Void, @ViewBuilder lead: () -> Lead) {
        self.name = name
        self.action = action
        self.identifiers = identifiers
        self.act = act
        self.lead = lead()
    }

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let row = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.small)) : AnyLayout(HStackLayout(spacing: Space.row))
        row {
            HStack(spacing: Space.row) {
                lead
                Text(name).lineLimit(isLarge ? 3 : 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(identifiers.row)
            Button {
                isBusy = true
                Task {
                    await act()
                    isBusy = false
                }
            } label: {
                Text(action).font(TextRole.sub.font).fontWeight(.semibold).frame(minHeight: Row.target - 14)
            }
            .buttonStyle(.quietCapsule)
            .disabled(isBusy)
            .accessibilityLabel("\(action): \(name)")
            .accessibilityIdentifier(identifiers.action)
        }
        .padding(.vertical, isLarge ? Space.row : 0)
        .frame(minHeight: Row.height)
    }
}

extension TakenBackRow where Lead == EmptyView {
    init(name: String, action: String, identifiers: (row: String, action: String), act: @escaping () async -> Void) {
        self.init(name: name, action: action, identifiers: identifiers, act: act) { EmptyView() }
    }
}
