import DaijinCore
import SwiftUI

/// Who was there, as one quiet row on the look step and on a visit's page: a
/// tap on a name from before, or a plus for a new one.
///
/// The names are the user's own note. They are never sent, and the row has
/// nothing to do with who is a friend in Daijin.
struct CompanyRow: View {
    @Binding var names: [String]
    /// Everybody named before, most often first.
    var known: [String]
    /// Friends are offered as names, where the journal is the one on screen.
    var suggestsFriends = true
    /// The names on offer, in the order they came up. One that is tapped off
    /// stays where it was, so a slip is undone with the same tap.
    @State private var offered: [String] = []
    @State private var isPicking = false
    /// Counts names tapped, for the hand to feel.
    @State private var picks = 0

    /// More would be a wall. The rest are one tap further.
    private static let mostOffered = 3

    private struct Source: Equatable {
        var names: [String]
        var known: [String]
    }

    var body: some View {
        HStack(spacing: Space.medium) {
            if offered.isEmpty {
                Button { isPicking = true } label: {
                    HStack(spacing: Space.medium) {
                        IconSlot(Self.symbol).foregroundStyle(Color.secondaryInk)
                        Text("With someone").foregroundStyle(Color.secondaryInk).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: Row.target)
                    .contentShape(.rect)
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Notes who was there, only for you")
                .accessibilityIdentifier("company-add")
            } else {
                IconSlot(Self.symbol).foregroundStyle(Color.secondaryInk)
                chips
            }
        }
        .onChange(of: Source(names: names, known: known), initial: true) { offer() }
        .sensoryFeedback(Haptic.selection, trigger: picks)
        .sheet(isPresented: $isPicking) { CompanyPicker(names: $names, known: known, suggestsFriends: suggestsFriends) }
    }

    static let symbol = "figure.2.arms.open"

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.small) {
                ForEach(offered, id: \.self) { name in
                    let isOn = names.contains { Companion.isSame($0, name) }
                    Button {
                        names.toggleCompany(name)
                        picks += 1
                    } label: {
                        ChoiceChip(title: name, isOn: isOn)
                    }
                    .buttonStyle(ChipStyle())
                    .accessibilityLabel("With \(name)")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityIdentifier("company-chip")
                }
                Button { isPicking = true } label: {
                    Image(systemName: "plus")
                        .foregroundStyle(Color.secondaryInk)
                        .frame(minWidth: Row.target, minHeight: Row.target)
                        .contentShape(.rect)
                }
                .buttonStyle(ChipStyle())
                .accessibilityLabel("Someone else")
                .accessibilityIdentifier("company-add")
            }
        }
        .scrollIndicators(.hidden)
    }

    private func offer() {
        // Under another name now, or forgotten: neither here nor known any more.
        offered.removeAll { name in !(names + known).contains { Companion.isSame($0, name) } }
        func add(_ name: String) {
            if !offered.contains(where: { Companion.isSame($0, name) }) { offered.append(name) }
        }
        names.forEach(add)
        for name in known where offered.count < max(Self.mostOffered, names.count) { add(name) }
    }
}

extension [String] {
    /// Puts someone on the list, or takes them off it.
    mutating func toggleCompany(_ name: String) {
        if let index = firstIndex(where: { Companion.isSame($0, name) }) { remove(at: index) } else { append(name) }
    }
}

/// Everybody who may have been there: a name to type, those from before, and
/// friends the journal doesn't know by name yet.
struct CompanyPicker: View {
    @Binding var names: [String]
    var known: [String]
    var suggestsFriends: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    /// Everyone on the list, in an order that stays while the sheet is open.
    @State private var everyone: [String] = []
    @State private var picks = 0
    @FocusState private var isWriting: Bool

    var body: some View {
        NavigationStack {
            Page {
                HStack(spacing: Space.medium) {
                    IconSlot("plus").foregroundStyle(Color.secondaryInk)
                    TextField("Name", text: $typed)
                        .textContentType(.givenName)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($isWriting)
                        .onSubmit { add() }
                        .accessibilityIdentifier("company-name")
                    if !typed.isEmpty {
                        Button("Add") { add() }.buttonStyle(.quietCapsule).accessibilityIdentifier("company-name-add")
                    }
                }
                .frame(minHeight: Row.height)
                ForEach(shown, id: \.self) { name in
                    let isOn = names.contains { Companion.isSame($0, name) }
                    Button {
                        names.toggleCompany(name)
                        picks += 1
                    } label: {
                        ChoiceRow(name: name, isChosen: isOn)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityIdentifier("company-choice")
                }
            }
            .navigationTitle("With someone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        add()
                        dismiss()
                    }
                    .accessibilityIdentifier("company-done")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .sensoryFeedback(Haptic.selection, trigger: picks)
        .onAppear {
            everyone = union(names, known, suggestsFriends ? friends : [])
            // With nobody to tap there is only a name to type.
            isWriting = everyone.isEmpty
        }
        // Dropped with a name still in the field: it was meant.
        .onDisappear { add() }
    }

    /// While a name is being typed, only those it could be.
    private var shown: [String] {
        let text = typed.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? everyone : everyone.filter { $0.localizedStandardContains(text) }
    }

    /// By their first name, or by the whole of it where two share the first.
    private var friends: [String] {
        let all = app.social.shownFriends
        return all.map { friend in all.count { $0.firstName == friend.firstName } > 1 ? friend.displayName : friend.firstName }
    }

    private func union(_ lists: [String]...) -> [String] {
        lists.joined().reduce(into: []) { all, name in if !all.contains(where: { Companion.isSame($0, name) }) { all.append(name) } }
    }

    private func add() {
        for name in Companion.names(in: typed) {
            // As it was written before, where it was.
            let name = everyone.first { Companion.isSame($0, name) } ?? name
            if !names.contains(where: { Companion.isSame($0, name) }) { names.append(name) }
            // Somebody new comes first, where they were just typed: the list may be long.
            if !everyone.contains(where: { Companion.isSame($0, name) }) { everyone.insert(name, at: 0) }
        }
        typed = ""
    }
}
