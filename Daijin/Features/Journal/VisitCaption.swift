import DaijinCore
import SwiftUI

/// The two lines of a visit: place and time; then what you had, the area, and
/// the amount last, with a small check when a payment stands behind it.
struct VisitCaption: View {
    var row: JournalRow
    var payment: VisitPayment?
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            NameThenTime {
                Text(row.placeName).fontWeight(.semibold).foregroundStyle(.primary)
                Text(app.visitTime(row.visit)).type(.sub)
            }
            detail.type(.sub).monospacedDigit()
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// "Chai · Mylapore · ✓ ₹40"
    @ViewBuilder
    private var detail: some View {
        let words = [row.visit.note, row.place?.neighbourhood ?? ""].filter { !$0.isEmpty }.joined(separator: typeSize.factSeparator)
        if let paid = shownPayment {
            let check = Text(Image(systemName: "checkmark")).font(TextRole.stamp.font)
            let paid = (app.showsAmountsOutsideMoney ? paid.besideAPhoto : nil).map { Text("\(check)\u{00A0}\($0)") } ?? check
            let separator = words.isEmpty ? "" : typeSize.factSeparator
            if typeSize.isAccessibilitySize {
                Text("\(words)\(separator)\(paid)")
            } else {
                // A long line gives up the end of the area, never the amount.
                HStack(spacing: 0) {
                    Text(words).truncationMode(.tail)
                    Text("\(separator)\(paid)").fixedSize()
                }
                .lineLimit(1)
            }
        } else if !words.isEmpty {
            Text(words)
        }
    }

    /// Without Money nothing says that there are payments. What it was is only for
    /// a user who asked for amounts beside visits.
    private var shownPayment: VisitPayment? { app.isMoneyOn ? payment : nil }

    /// The same for VoiceOver, where the check is a word and the amount still comes last.
    private var spoken: String {
        [row.placeName, app.visitTime(row.visit), row.visit.note, row.place?.neighbourhood, app.showsAmountsOutsideMoney ? shownPayment?.spoken : shownPayment.map { _ in "paid" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// One visit in the feed. With a photo: the photo, which opens the viewer, and
/// its two lines, which open the visit. Without one: a plain row.
struct VisitCell: View {
    var row: JournalRow
    var payment: VisitPayment?
    var namespace: Namespace.ID
    var openPhoto: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let moment = row.visit.moment {
            VStack(alignment: .leading, spacing: Space.small) {
                Button(action: openPhoto) {
                    MomentPhoto(moment: moment, place: row.placeName)
                }
                .buttonStyle(.plain)
                .photoSource(row.id, in: namespace)
                // Spoken as the picture it is, which a button would hide. The hint says that it opens.
                .accessibilityRemoveTraits(.isButton)
                .accessibilityAddTraits(.isImage)
                .accessibilityHint("Opens the photo")
                NavigationLink(value: JournalRoute.visit(row.id)) {
                    VisitCaption(row: row, payment: payment)
                        .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .topLeading)
                        .contentShape(.rect)
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Opens the visit")
                .accessibilityIdentifier("visit")
            }
        } else {
            NavigationLink(value: JournalRoute.visit(row.id)) {
                HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: Space.medium) {
                    IconSlot(row.place?.category.symbol ?? "mappin", tint: row.place?.category.tint ?? .stone)
                    VisitCaption(row: row, payment: payment)
                }
                .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(PressableStyle())
            .accessibilityHint("Opens the visit")
            .accessibilityIdentifier("visit")
        }
    }
}

/// A payment for eating out that has no place yet. Quiet, and one tap from a place.
struct UnplacedRow: View {
    var item: WaitingPayment
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let line = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
        HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: Space.medium) {
            IconSlot("mappin.and.ellipse", tint: .honey)
            line {
                Text(item.payment.merchantName)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(detail).monospacedDigit().fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
            }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(Color.secondaryInk)
        .font(TextRole.body.font)
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
        .frame(maxWidth: .infinity, minHeight: Row.target, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Choose where this was")
    }

    /// "20 Dec · ₹425"
    private var detail: String {
        [item.payment.occurredAt.formatted(.dateTime.day().month(.abbreviated)), app.showsAmountsOutsideMoney ? item.spent.besideAPhoto : nil].compactMap(\.self).joined(separator: " · ")
    }
}
