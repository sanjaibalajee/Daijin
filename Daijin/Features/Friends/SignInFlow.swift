import DaijinCore
import SwiftUI

/// The steps after Apple's sheet, one question to a screen: 18 or over, what is
/// shared, a handle and a name, and whether earlier visits go along. Nothing is
/// shared before the last one is answered.
struct SignInFlow: View {
    @Environment(AppModel.self) private var app
    @State private var path: [SocialModel.Step] = []

    var body: some View {
        NavigationStack(path: $path) {
            if let setup = app.social.setup {
                screen(setup.first)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Not now", systemImage: "xmark") { Task { await app.social.abandonSetup() } }
                                .accessibilityIdentifier("setup-close")
                        }
                    }
                    .navigationDestination(for: SocialModel.Step.self) { screen($0) }
            }
        }
        .background(Color.ground)
        .presentsProblems()
        #if DEBUG
        .task { path = FriendsDebug.steps }
        #endif
    }

    @ViewBuilder
    private func screen(_ step: SocialModel.Step) -> some View {
        switch step {
        case .adult: AdultStep { path.append(.agreement) }
        case .agreement: AgreementStep { path.append(.name) }
        case .name:
            NameStep {
                // Nothing to ask about without earlier visits. They stay private.
                if app.social.setup?.earlierCount == 0 {
                    Task { await app.social.finishSetup(sharingEarlier: false) }
                } else {
                    path.append(.earlier)
                }
            }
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
                if !typeSize.isAccessibilitySize, !isTyping { art.frame(height: 120).transition(.opacity) }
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
        .background(Color.ground)
        .bottomAction { action.padding(.bottom, Space.small) }
        .navigationBarTitleDisplayMode(.inline)
        // The cat makes way for the keyboard, or what is said about the handle hides behind the button.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isTyping = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isTyping = false }
        .motion(Motion.move, value: isTyping)
    }
}

// MARK: - 18 or over

private struct AdultStep: View {
    var next: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        StepPage(title: "Are you 18 or older?") {
            CatView(pose: .adult)
        } content: {
            Text("Friends is for adults. The map, the journal and your money work without it.")
                .foregroundStyle(Color.secondaryInk)
        } action: {
            VStack(spacing: Space.small) {
                WideButton("I’m 18 or older") {
                    app.social.confirmAdult()
                    next()
                }
                .accessibilityIdentifier("adult-yes")
                QuietButton("I’m not") { Task { await app.social.abandonSetup() } }
                    .accessibilityIdentifier("adult-no")
            }
        }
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
            WideButton("Agree") {
                app.social.agree()
                next()
            }
            .accessibilityIdentifier("agree")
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
        .background(Color.ground)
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
                Text("Friends see a visit two hours after it’s sent, never sooner.")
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
    var next: () -> Void
    @Environment(AppModel.self) private var app
    @State private var form = ProfileForm()

    var body: some View {
        StepPage(title: "Your name") {
            CatView(pose: .wave)
        } content: {
            ProfileFields(form: form)
        } action: {
            WideButton("Continue") {
                Task { if await form.save(with: app.social) { next() } }
            }
            .disabled(!form.canSave)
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
    static let nameLimit = 40

    private var cleanName: String { Self.clean(name) }

    private static func clean(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    var canSave: Bool {
        !cleanName.isEmpty && Self.handleLength.contains(handle.count) && ![.taken, .refused, .notAllowed, .tooSoon].contains(check) && !isSaving
    }

    /// Small letters, digits and underscores are all a handle can be.
    func tidy() {
        let typed = String(handle.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }.prefix(Self.handleLength.upperBound))
        if typed != handle { handle = typed }
        if name.count > Self.nameLimit { name = String(name.prefix(Self.nameLimit)) }
        // One line, also when several are pasted.
        let line = String(about.replacing(/\s*\n\s*/, with: " ").prefix(SocialProfile.aboutLimit))
        if line != about { about = line }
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
            check = switch status {
            case .free: .free
            case .taken: .taken
            case .notAllowed: .notAllowed
            case .tooSoon: .tooSoon
            case .yours: .none
            }
        } catch {
            if asked == handle, !Task.isCancelled { check = .unreachable }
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
            default: .unreachable
            }
            return false
        }
    }

    /// A name or a line typed anew may pass where the last one didn't.
    func nameChanged() {
        if check == .refused { check = .none }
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
                TextField("handle", text: $form.handle)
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
        .onAppear { if form.name.isEmpty { focus = .name } }
    }

    private var symbol: String? {
        switch form.check {
        case .free: "checkmark"
        case .taken, .refused, .notAllowed: "xmark"
        case .tooSoon: "clock"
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
        case .unreachable: "Daijin couldn’t reach the server. Try again."
        case .asking: "Checking"
        case .none: form.handle.isEmpty || ProfileForm.handleLength.contains(form.handle.count)
            ? "People find you by your handle" : "At least 3 letters, numbers or _"
        }
    }
}

// MARK: - Earlier visits

private struct EarlierStep: View {
    @Environment(AppModel.self) private var app
    @State private var shares = false
    @State private var isWorking = false

    var body: some View {
        StepPage(title: "Your earlier visits") {
            CatView(pose: .friendsMany)
        } content: {
            VStack(alignment: .leading, spacing: Space.medium) {
                Text(words).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    choice(isReturning ? "Keep the others to myself" : "Keep them to myself", false, "earlier-no")
                    choice(isReturning ? "Share the others too" : "Share them with friends", true, "earlier-yes")
                }
            }
        } action: {
            WideButton("Done") {
                isWorking = true
                Task {
                    await app.social.finishSetup(sharingEarlier: shares)
                    isWorking = false
                }
            }
            .disabled(isWorking)
            .accessibilityIdentifier("setup-done")
        }
        .navigationBarBackButtonHidden()
        // Keeps the bar, so the heading stands where it did.
        .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
    }

    private var isReturning: Bool { app.social.setup?.isReturning == true }

    private var words: String {
        let setup = app.social.setup
        if isReturning { return "Visits you shared before stay with your friends." }
        return switch setup?.earlierCount ?? 0 {
        case 0: "Your journal has no earlier visits friends could see."
        case 1: "Your journal has 1 visit with a photo that friends could see."
        case let count: "Your journal has \(count) visits with a photo that friends could see."
        }
    }

    private func choice(_ name: String, _ value: Bool, _ identifier: String) -> some View {
        Button { shares = value } label: { ChoiceRow(name: name, isChosen: shares == value) }
            .buttonStyle(PressableStyle())
            .accessibilityAddTraits(shares == value ? .isSelected : [])
            .accessibilityIdentifier(identifier)
    }
}
