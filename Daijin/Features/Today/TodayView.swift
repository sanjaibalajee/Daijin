import DaijinCore
import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [LedgerRoute] = []
    @State private var isShowingSettings = false
    @State private var isEditingLimit = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                if let today = model.today {
                    VStack(alignment: .leading, spacing: Space.extraLarge) {
                        WeekTotal(today: today)
                        WeekDots(days: today.days)
                        figures(today)
                    }
                    .padding(.horizontal, Space.large)
                    .padding(.vertical, Space.large)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Color.ground)
            .navigationTitle("Today")
            .navigationBarTitleDisplayMode(.inline)
            .marksSample(model.isDemo)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                        .accessibilityIdentifier("settings")
                }
            }
            .ledgerBottomBar()
            .ledgerDestinations()
        }
        .sheet(isPresented: $isShowingSettings) { SettingsView() }
        .sheet(isPresented: $isEditingLimit) { LimitEditor(status: model.today?.limit) }
    }

    private func figures(_ today: TodaySummary) -> some View {
        VStack(spacing: 0) {
            if !today.total.awaiting.isZero {
                NavigationLink(value: LedgerRoute.awaiting(today.week)) {
                    FigureRow(name: "Awaiting", figure: today.total.awaiting.formatted())
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(today.total.awaiting.formatted()) awaiting confirmation, not in the total yet")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("awaiting")
            }
            if let change = today.change {
                NavigationLink(value: LedgerRoute.change(ChangeEvidence(change))) {
                    FigureRow(
                        name: change.category.name,
                        figure: change.difference.magnitude.formatted(),
                        symbol: change.isIncrease ? "arrow.up" : "arrow.down"
                    )
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken(change))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("change-card")
            }
            Button { isEditingLimit = true } label: {
                FigureRow(name: "Weekly limit", figure: today.limit.map(left) ?? "Off")
            }
            .accessibilityIdentifier("limit-card")
            ForEach(today.cards) { card in
                FigureRow(
                    name: card.account.fullName,
                    figure: "\(card.outstanding.magnitude.formatted()) \(card.outstanding.isNegative ? "in credit" : "owed")"
                )
                .accessibilityElement(children: .combine)
            }
        }
        .buttonStyle(PressableStyle())
    }

    private func left(_ status: WeeklyLimitStatus) -> String {
        "\(status.remaining.magnitude.formatted()) \(status.remaining.isNegative ? "over" : "left")"
    }

    private func spoken(_ change: SpendingChange) -> String {
        "\(change.category.name) is \(change.isIncrease ? "up" : "down") \(change.difference.magnitude.formatted()) on this time last week"
    }
}

/// The number that matters, with the cat looking over the line below it.
private struct WeekTotal: View {
    var today: TodaySummary
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: LedgerRoute.week(today.week)) {
                HeroAmount(money: today.total.confirmed)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(PressableStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Spent this week, \(today.total.confirmed.formatted())")
            .accessibilityHint("Shows the purchases")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("week-total")

            // The cat shares this line, so it can never cover the number. The
            // largest text sizes need the whole width.
            HStack(alignment: .top) {
                Text("this week")
                    .foregroundStyle(Color.secondaryInk)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize {
                    CatView(pose: .peek)
                        .frame(width: Self.catWidth)
                        .padding(.top, Space.small)
                        .padding(.bottom, -Self.catWidth * CatView.pawShare)
                }
            }
            .zIndex(1)
            Rectangle()
                .fill(Color.surfaceRaised)
                .frame(height: 1)
                .padding(.top, typeSize.isAccessibilitySize ? Space.medium : 0)
        }
    }

    private static let catWidth: CGFloat = 88
}
