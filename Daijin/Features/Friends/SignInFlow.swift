import DaijinCore
import SwiftUI

/// The steps after Apple's sheet: what friends see, for somebody who is 18 or
/// older, and a name. Whoever comes back is asked about the visits since then
/// instead. Nothing is shared before the last one is answered.
///
/// When more is shared than somebody once agreed to, the first of them comes
/// again by itself, and leaving it changes nothing.
struct SignInFlow: View {
    @Environment(AppModel.self) private var app
    @State private var path: [SocialModel.Step] = []

    var body: some View {
        NavigationStack(path: $path) {
            if let setup = app.social.setup {
                screen(setup.first)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Not now", systemImage: "xmark") {
                                if setup.isAgain { app.social.putOffAgreement() } else { Task { await app.social.abandonSetup() } }
                            }
                                .accessibilityIdentifier("setup-close")
                        }
                    }
                    .navigationDestination(for: SocialModel.Step.self) { screen($0) }
            }
        }
        .pageGround()
        .presentsProblems()
        #if DEBUG
        .task { path = FriendsDebug.steps }
        #endif
    }

    @ViewBuilder
    private func screen(_ step: SocialModel.Step) -> some View {
        switch step {
        case .agreement: if app.social.setup?.isAgain == true { AgreementAgain() } else { AgreementStep { path.append(.name) } }
        case .name: NameStep()
        case .earlier: EarlierStep()
        }
    }
}

/// A heading, what belongs to it, and the button at the bottom.
private struct StepPage<Art: View, Content: View, Action: View>: View {
    var title: String
    @ViewBuilder var art: Art
    @ViewBuilder var content: Content
    @ViewBuilder var action: Action
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isTyping = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.large) {
                // At the largest text the words need the room.
                if !typeSize.isAccessibilitySize, !isTyping { art.frame(height: 120).frame(maxWidth: .infinity).transition(.opacity) }
                Text(title)
                    .type(.display)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("step-title")
                content
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Space.page)
            .padding(.top, Space.medium)
            .padding(.bottom, Space.large)
        }
        .scrollBounceBehavior(.basedOnSize)
        .pageGround()
        .bottomAction { action.padding(.bottom, Space.small) }
        .navigationBarTitleDisplayMode(.inline)
        // The cat makes way for the keyboard, or what is said about the handle hides behind the button.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isTyping = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isTyping = false }
        .motion(Motion.move, value: isTyping)
    }
}

// MARK: - What is shared

private struct AgreementStep: View {
    var next: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        StepPage(title: "What friends see") {
            CatView(pose: .privacy)
        } content: {
            Agreement()
        } action: {
            VStack(spacing: Space.small) {
                WideButton("I’m 18 or older and I agree") {
                    app.social.agree()
                    next()
                }
                .accessibilityIdentifier("agree")
                QuietButton("I’m not 18 yet") { Task { await app.social.abandonSetup() } }
                    .accessibilityHint("Friends is for adults. Everything else works without it.")
                    .accessibilityIdentifier("adult-no")
            }
        }
    }
}

/// The list has grown since the user agreed to it.
private struct AgreementAgain: View {
    @Environment(AppModel.self) private var app
    @State private var isAgreeing = false

    var body: some View {
        StepPage(title: "What friends see has changed") {
            CatView(pose: .privacy)
        } content: {
            Agreement()
        } action: {
            VStack(spacing: Space.small) {
                WideButton("I agree", isBusy: isAgreeing) {
                    isAgreeing = true
                    Task {
                        _ = await app.social.agreeAgain()
                        isAgreeing = false
                    }
                }
                .accessibilityIdentifier("agree-again")
                QuietButton("Later") { app.social.putOffAgreement() }
                    .disabled(isAgreeing)
                    .accessibilityIdentifier("agree-later")
            }
        }
    }
}

/// The same list, from the account page.
struct AgreementPage: View {
    var body: some View {
        ScrollView {
            Agreement()
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.medium)
        }
        .pageGround()
        .navigationTitle("What Daijin shares")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Exactly what leaves this iPhone for friends, and what never does.
private struct Agreement: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            group("Shared", [
                ("camera", "Your photo"), ("mappin", "The place and where you took the photo"), ("clock", "The time"), ("fork.knife", "What you had"),
            ])
            group("Never shared", [
                ("indianrupeesign", "What you paid"), ("creditcard", "Your cards"), ("message", "Bank messages"), ("location", "Your live location"),
            ])
            VStack(alignment: .leading, spacing: Space.small) {
                Text("Friends see a visit two hours after it’s sent. One more than a day old they see at once.")
                Text("Cafés, restaurants, bakeries and dessert places are shared. Other places stay with you unless you choose.")
                Text("“Close friends” keeps a visit to the friends you pick, and nobody is told who they are. “Only me” keeps it to yourself.")
                Text("A reply or a note goes to one friend. A plan goes to the people asked, who see each other’s name, handle and picture.")
                Text("Harassment, hate, nudity and violence aren’t allowed. A person reads every report, and whoever breaks this loses their account.")
                    .accessibilityIdentifier("conduct")
            }
            .foregroundStyle(Color.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func group(_ title: String, _ rows: [(symbol: String, name: String)]) -> some View {
        VStack(alignment: .leading, spacing: Space.half) {
            Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            ForEach(rows, id: \.name) { row in
                HStack(spacing: Space.medium) {
                    IconSlot(row.symbol)
                    Text(row.name)
                }
                // Read, never tapped, so closer than rows are.
                .frame(minHeight: Row.target - Space.small)
            }
        }
    }
}

// MARK: - Handle and name

private struct NameStep: View {
    @Environment(AppModel.self) private var app
    @State private var form = ProfileForm()
    @State private var isFinishing = false

    var body: some View {
        StepPage(title: "Your name") {
            CatMotion(.hello)
        } content: {
            ProfileFields(form: form)
        } action: {
            WideButton("Continue", isBusy: isFinishing) {
                isFinishing = true
                Task {
                    // Visits from before stay private. Once there is a friend, the user picks some.
                    if await form.save(with: app.social) { await app.social.finishSetup(sharingEarlier: false) }
                    isFinishing = false
                }
            }
            .disabled(!form.canSave && !isFinishing)
            .accessibilityIdentifier("name-continue")
        }
    }
}

/// A handle and a name being typed, and what the server says about them.
@Observable
final class ProfileForm {
    enum Check: Equatable {
        case none, asking, free, taken
        /// Too short for the server, or a word it doesn't take, in the handle alone.
        case notAllowed
        /// Changed within the last thirty days.
        case tooSoon
        /// The server's list of words said no, to the handle, the name or the line.
        case refused
        /// As many as one day takes.
        case tooMany
        case unreachable
    }

    var name: String
    var handle: String
    /// One line about the user, on their card. Not asked for while signing in.
    var about: String
    let offersAbout: Bool
    private(set) var check = Check.none
    private(set) var isSaving = false
    /// The handle the user has now, which is theirs to keep.
    private let current: String
    /// The handle made from the name. It follows the name until the user types one.
    private var suggested = ""
    /// Suggestions that somebody else had already.
    private var misses = 0
    private let currentAbout: String

    init(name: String = "", handle: String = "", about: String? = nil) {
        self.name = name
        self.handle = handle
        self.about = about ?? ""
        offersAbout = about != nil
        current = handle
        currentAbout = about ?? ""
    }

    static let handleLength = 3...20

    private var cleanName: String { Self.clean(name) }

    private static func clean(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    var canSave: Bool {
        !cleanName.isEmpty && Self.handleLength.contains(handle.count) && ![.taken, .refused, .notAllowed, .tooSoon].contains(check) && !isSaving
    }

    /// Small letters, digits and underscores are all a handle can be.
    static func tidyHandle(_ text: String) -> String {
        String(text.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }.prefix(handleLength.upperBound))
    }

    func tidy() {
        let typed = Self.tidyHandle(handle)
        if typed != handle { handle = typed }
        if !ServerText.fits(name, SocialProfile.nameLimit) { name = ServerText.shortened(name, to: SocialProfile.nameLimit) }
        // One line, also when several are pasted.
        let line = ServerText.shortened(about.replacing(/\s*\n\s*/, with: " "), to: SocialProfile.aboutLimit)
        if line != about { about = line }
    }

    private static let mostMisses = 5

    /// A handle out of the letters of a name, in any script. Empty when there are too few.
    static func handle(from name: String) -> String {
        let latin = name.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? name
        let letters = String(latin.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(handleLength.upperBound))
        return handleLength.contains(letters.count) ? letters : ""
    }

    private func suggest() {
        guard current.isEmpty, handle == suggested else { return }
        misses = 0
        suggested = Self.handle(from: name)
        handle = suggested
    }

    /// Somebody has the suggested one: the same with a number, for a few tries.
    private func suggestAnother() -> Bool {
        guard !suggested.isEmpty, handle == suggested, misses < Self.mostMisses else { return false }
        misses += 1
        suggested = "\(Self.handle(from: name).prefix(Self.handleLength.upperBound - 3))\(Int.random(in: 10...999))"
        handle = suggested
        return true
    }

    /// Asks whether the handle is free, after a pause in the typing.
    func ask(_ social: SocialModel) async {
        check = .none
        guard Self.handleLength.contains(handle.count), handle != current else { return }
        check = .asking
        do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
        let asked = handle
        do {
            let status = try await social.status(of: asked)
            guard asked == handle, !Task.isCancelled else { return }
            if status == .taken, suggestAnother() { return }
            check = switch status {
            case .free: .free
            case .taken: .taken
            case .notAllowed: .notAllowed
            case .tooSoon: .tooSoon
            case .yours: .none
            }
        } catch {
            if asked == handle, !Task.isCancelled { check = error as? SocialError == .tooMany ? .tooMany : .unreachable }
        }
    }

    /// Whether it was saved. What the server says otherwise stands under the fields.
    func save(with social: SocialModel) async -> Bool {
        guard canSave else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            let line = Self.clean(about)
            try await social.saveProfile(handle: handle, name: cleanName, about: line == currentAbout ? nil : line)
            return true
        } catch {
            check = switch error as? SocialError {
            case .conflict: .taken
            case .refused: .refused
            case .tooMany: .tooMany
            default: .unreachable
            }
            return false
        }
    }

    /// A name or a line typed anew may pass where the last one didn't.
    func nameChanged() {
        if check == .refused { check = .none }
        suggest()
    }
}

struct ProfileFields: View {
    @Bindable var form: ProfileForm
    @Environment(AppModel.self) private var app
    @FocusState private var focus: Field?

    private enum Field { case name, handle, about }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.medium) {
            TextField("Name", text: $form.name)
                .type(.title)
                .textContentType(.name)
                .textInputAutocapitalization(.words)
                .submitLabel(.next)
                .focused($focus, equals: .name)
                .onSubmit { focus = .handle }
                .frame(minHeight: Row.height)
                .accessibilityIdentifier("profile-name")
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("@").type(.title).foregroundStyle(form.handle.isEmpty ? Color.secondaryInk : .primary).accessibilityHidden(true)
                TextField("handle", text: handle)
                    .type(.title)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .submitLabel(.done)
                    .focused($focus, equals: .handle)
                    .accessibilityLabel("Handle")
                    .accessibilityIdentifier("profile-handle")
            }
            .frame(minHeight: Row.height)
            Label {
                Text(words)
            } icon: {
                if let symbol { Image(systemName: symbol) }
            }
            .foregroundStyle(Color.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("handle-check")
            if form.offersAbout {
                TextField("A line about you", text: $form.about, axis: .vertical)
                    .lineLimit(1...4)
                    .submitLabel(.done)
                    .focused($focus, equals: .about)
                    .frame(minHeight: Row.height)
                    .accessibilityLabel("A line about you")
                    .accessibilityIdentifier("profile-about")
            }
        }
        .onChange(of: form.handle) { form.tidy() }
        .onChange(of: form.name) {
            form.tidy()
            form.nameChanged()
        }
        .onChange(of: form.about) { old, new in
            // Return is "Done" here: the line has no second one.
            if new.count == old.count + 1, new.contains("\n") { focus = nil }
            form.tidy()
            form.nameChanged()
        }
        .task(id: form.handle) { await form.ask(app.social) }
    }

    /// Tidied on its way in. Tidied afterwards, letters typed meanwhile were lost.
    private var handle: Binding<String> {
        Binding { form.handle } set: { typed in
            let tidy = ProfileForm.tidyHandle(typed)
            // With nothing new in it the field wouldn't be told, and keep what it can't have.
            form.handle = tidy == form.handle ? typed : tidy
        }
    }

    private var symbol: String? {
        switch form.check {
        case .free: "checkmark"
        case .taken, .refused, .notAllowed: "xmark"
        case .tooSoon, .tooMany: "clock"
        case .unreachable: "wifi.slash"
        case .none, .asking: nil
        }
    }

    private var words: String {
        switch form.check {
        case .free: "@\(form.handle) is free"
        case .taken: "@\(form.handle) is taken"
        case .notAllowed: "@\(form.handle) isn’t allowed"
        case .tooSoon: "A handle can change once in 30 days"
        case .refused: form.offersAbout ? "Daijin doesn’t allow a word in your name, handle or line" : "Daijin doesn’t allow a word in that name or handle"
        case .tooMany: "That’s a lot of tries for one day. Try again tomorrow."
        case .unreachable: "Daijin couldn’t reach the server. Try again."
        case .asking: "Checking"
        case .none: form.handle.isEmpty || ProfileForm.handleLength.contains(form.handle.count)
            ? "People find you by your handle" : "At least 3 letters, numbers or _"
        }
    }
}

// MARK: - Earlier visits

/// For somebody who signs in again: the visits friends don't have yet.
private struct EarlierStep: View {
    @Environment(AppModel.self) private var app
    @State private var shares = false
    @State private var isWorking = false

    var body: some View {
        StepPage(title: "Welcome back") {
            CatView(pose: .friendsMany)
        } content: {
            VStack(alignment: .leading, spacing: Space.medium) {
                Text("Visits you shared before stay with your friends.").foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    choice("Keep the others to myself", false, "earlier-no")
                    choice("Share the others too", true, "earlier-yes")
                }
            }
        } action: {
            WideButton("Done", isBusy: isWorking) {
                isWorking = true
                Task {
                    await app.social.finishSetup(sharingEarlier: shares)
                    isWorking = false
                }
            }
            .accessibilityIdentifier("setup-done")
        }
        .navigationBarBackButtonHidden()
        // Keeps the bar, so the heading stands where it did.
        .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
    }

    private func choice(_ name: String, _ value: Bool, _ identifier: String) -> some View {
        Button { shares = value } label: { ChoiceRow(name: name, isChosen: shares == value) }
            .buttonStyle(PressableStyle())
            .accessibilityAddTraits(shares == value ? .isSelected : [])
            .accessibilityIdentifier(identifier)
    }
}
