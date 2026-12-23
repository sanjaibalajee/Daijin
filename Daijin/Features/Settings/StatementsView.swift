import DaijinCore
import SwiftUI
import UniformTypeIdentifiers

/// The statements the ledger was checked against, and importing another.
struct StatementsView: View {
    var openReview: () -> Void
    @Environment(AppModel.self) private var model
    @State private var isChoosing = false
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28

    private var statements: StatementModel { model.statements }

    var body: some View {
        Page {
            if statements.reports.isEmpty {
                Gap()
                hint("doc.text", "Axis as CSV, HSBC as PDF")
                hint("iphone", "Read on this iPhone. The file and its password aren’t kept")
            }
            ForEach(statements.reports) { report in
                NavigationLink { StatementView(id: report.id, openReview: openReview) } label: {
                    FigureRow(name: name(of: report), figure: report.isVerified ? "Checked" : "Not checked")
                        .accessibilityElement(children: .combine)
                }
                .accessibilityIdentifier("statement")
            }
        }
        .navigationTitle("Statements")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.revision) { await statements.load() }
        .bottomAction {
            WideButton("Import a statement", action: choose)
                .disabled(statements.isWorking)
                .accessibilityIdentifier("import-statement")
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.pdf, .commaSeparatedText, .plainText, .spreadsheet]) { result in
            switch result {
            case .success(let url): Task { await statements.open(url) }
            case .failure: model.problem = StatementError.damaged.errorDescription
            }
        }
        .sheet(isPresented: Binding(get: { statements.step != nil }, set: { if !$0 { statements.close() } })) {
            StatementImportSheet()
        }
        .sensoryFeedback(.success, trigger: statements.imports)
    }

    private func choose() {
        #if DEBUG
        if let file = StatementRehearsal.next() {
            Task { await statements.open(file) }
            return
        }
        #endif
        isChoosing = true
    }

    private func name(of report: StatementReport) -> String {
        let account = model.accounts.first { $0.id == report.statement.accountID }?.name ?? report.statement.layout.title
        return report.statement.period.map { "\(account), \($0.bankDays)" } ?? account
    }

    private func hint(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
            Image(systemName: symbol).frame(width: iconWidth).accessibilityHidden(true)
            Text(text)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

/// One import: whether the ledger agrees with it, and what is in the way.
struct StatementView: View {
    var id: StatementImport.ID
    var openReview: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isUndoing = false

    private var report: StatementReport? { model.statements.reports.first { $0.id == id } }

    var body: some View {
        Page {
            if let report { content(report) }
        }
        .navigationTitle(model.accounts.first { $0.id == report?.statement.accountID }?.name ?? "Statement")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.revision) { await model.statements.load() }
        .bottomAction {
            if report?.problems.contains(where: { if case .toReview = $0 { true } else { false } }) == true {
                WideButton("Open Review", action: openReview)
            }
        }
    }

    @ViewBuilder
    private func content(_ report: StatementReport) -> some View {
        Text(report.isVerified ? "Checked against this statement" : "Not checked yet")
            .fontWeight(.semibold)
            .padding(.vertical, Space.medium)
            .accessibilityIdentifier("statement-status")
        ForEach(Array(report.problems.enumerated()), id: \.offset) { ProblemRow(text: $1.text) }
        ForEach(report.unlisted) { row in
            NavigationLink(value: LedgerRoute.entry(row.id)) { EntryRowView(row: row, showsDate: true) }
                .navigationLinkIndicatorVisibility(.hidden)
        }
        ForEach(report.missing, id: \.sourceItemID) { PaymentRow(payment: $0) }
        if !report.isVerified { Gap() }
        StatementFigures(
            period: report.statement.period, rowCount: report.statement.rowCount,
            opening: report.statement.openingMinor, closing: report.statement.closingMinor, isCard: report.statement.layout.isCard
        )
        FigureRow(name: "Imported", figure: report.statement.importedAt.stamp).accessibilityElement(children: .combine)
        Gap()
        Button("Undo this import", role: .destructive) { isUndoing = true }
            .foregroundStyle(.red)
            .disabled(model.statements.isWorking)
            .accessibilityIdentifier("undo-import")
            .confirmationDialog("Undo this import?", isPresented: $isUndoing, titleVisibility: .visible) {
                Button("Undo import", role: .destructive) {
                    Task { if await model.statements.remove(id) { dismiss() } }
                }
            } message: {
                Text("Removes what only this statement added. Purchases that you or another source also recorded stay.")
            }
    }
}

/// What the statement says about itself.
struct StatementFigures: View {
    var period: ClosedRange<Date>?
    var rowCount: Int
    var opening: Int64?
    var closing: Int64?
    var isCard: Bool

    var body: some View {
        row("Period", period?.bankDays ?? "Not found")
        row("Payments", rowCount.formatted())
        row(isCard ? "Previous balance" : "Opening balance", text(opening))
        row("Closing balance", text(closing))
    }

    private func row(_ name: String, _ figure: String) -> some View {
        FigureRow(name: name, figure: figure).accessibilityElement(children: .combine)
    }

    /// A card prints what is owed as a plain figure.
    private func text(_ minor: Int64?) -> String {
        minor.map { Money.inr(paise: isCard ? -$0 : $0).formatted() } ?? "Not found"
    }
}

/// One reason a statement isn't checked, in plain words.
struct ProblemRow: View {
    var text: String
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 28

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
            Image(systemName: "exclamationmark.circle").frame(width: iconWidth).accessibilityHidden(true)
            Text(text)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("statement-problem")
    }
}

extension StatementProblem {
    var text: String {
        func rupees(_ paise: Int64) -> String { Money.inr(paise: abs(paise)).formatted() }
        func count(_ number: Int, _ one: String, _ many: String) -> String { number == 1 ? "1 \(one)" : "\(number) \(many)" }
        return switch self {
        case .unread(let place):
            switch place.reason {
            case .row: "\(place.position) couldn’t be read"
            case .date: "\(place.position) has no clear date"
            case .amount: "\(place.position) has no clear amount"
            case .direction: "\(place.position) doesn’t say if money went out or came in"
            case .outsidePeriod: "\(place.position) is outside the period"
            case .page: "\(place.position) couldn’t be read"
            case .missingPage: "\(place.position) is missing"
            }
        case .noPeriod: "No statement period was found"
        case .noOpening: "No opening balance was found"
        case .noClosing: "No closing balance was found"
        case .unexplained(let paise): "\(rupees(paise)) of the closing balance is unexplained"
        case .totalDiffers(let paise): "A printed total is \(rupees(paise)) away from its rows"
        case .balanceDiffers(let position): "The balance at \(position.lowercased()) doesn’t follow"
        case .rowCountDiffers(let printed, let read): "The statement counts \(printed) payments, but \(read) were read"
        case .contradictoryTotals: "The same total is printed twice with different amounts"
        case .noIndependentTotals: "It prints too few totals to check every row"
        case .toReview(let number): count(number, "payment to check in Review", "payments to check in Review")
        case .missingRows(let number): count(number, "row has no payment here any more", "rows have no payment here any more")
        case .changedAmounts(let paise): "Amounts here differ by \(rupees(paise))"
        case .notOnStatement(let number): count(number, "payment here isn’t on the statement", "payments here aren’t on the statement")
        case .startsElsewhere(let paise): "It starts \(rupees(paise)) away from where the one before ended"
        }
    }
}
