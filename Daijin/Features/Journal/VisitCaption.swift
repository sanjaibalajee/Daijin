import DaijinCore
import SwiftUI

/// The two lines of a visit: place and time; then what you had, the area, and
/// the amount last, with a small check when a payment stands behind it.
struct VisitCaption: View {
    var row: JournalRow
    var payment: VisitPayment?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            let line = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
            line {
                Text(row.placeName)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    // As many lines as the name needs, however large the text.
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Beside the name it keeps its line. Under it, large, it may take two.
                Text(row.visit.startedAt.stamp).type(.sub).fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
            }
            if let detail { detail.type(.sub).monospacedDigit() }
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// "Chai · Mylapore · ✓ ₹40"
    private var detail: Text? {
        let words = [row.visit.note, row.place?.neighbourhood ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        guard let payment else { return words.isEmpty ? nil : Text(words) }
        let check = Text(Image(systemName: "checkmark")).font(TextRole.stamp.font)
        let lead = words.isEmpty ? "" : "\(words) · "
        guard let amount = payment.besideAPhoto else { return Text("\(lead)\(check)") }
        return Text("\(lead)\(check)\u{00A0}\(amount)")
    }

    /// The same for VoiceOver, where the check is a word and the amount still comes last.
    private var spoken: String {
        let paid: String? = payment.map { $0.besideAPhoto.map { "paid \($0)" } ?? "paid" }
        return [row.placeName, row.visit.startedAt.stamp, row.visit.note, row.place?.neighbourhood, paid]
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
                HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
                    IconSlot(row.place?.category.symbol ?? "mappin").foregroundStyle(Color.secondaryInk)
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
    var item: UnplacedPayment
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let line = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.small))
        HStack(alignment: .firstTextBaseline, spacing: Space.medium) {
            IconSlot("mappin.and.ellipse")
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
        [item.payment.occurredAt.formatted(.dateTime.day().month(.abbreviated)), item.amount].compactMap { $0 }.joined(separator: " · ")
    }
}
