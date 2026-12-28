import DaijinCore
import PhotosUI
import SwiftUI

/// The user as friends know them, what friends see, and the ways out.
struct FriendsAccountView: View {
    @Environment(AppModel.self) private var app
    @State private var isEditing = false
    @State private var isSigningOut = false
    @State private var isDeleting = false
    @State private var isWorking = false
    /// Friends see this many earlier visits, and would lose them.
    @State private var taking: Int?
    /// Visits from before joining that friends could see and don't.
    @State private var earlierCount = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let social = app.social
        Page(rowsSetHeight: true) {
            Button { isEditing = true } label: { header }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Changes your picture, name, handle and line")
                .accessibilityIdentifier("account-edit")
            NavigationLink(value: FriendsRoute.own) { named("Your page", "person.crop.circle", .iris).airy() }
                .accessibilityHint("Shows your page as friends see it")
                .accessibilityIdentifier("account-own")
            OwnFavourites()
            NavigationLink(value: FriendsRoute.shares) {
                count("Shared visits", "photo.on.rectangle", .persimmon, social.me?.sharedVisitCount ?? 0)
            }
            .accessibilityIdentifier("account-shares")
            NavigationLink(value: FriendsRoute.close) { count("Close friends", "star", .honey, social.closeFriends.count) }
                .accessibilityIdentifier("account-close")
            Toggle(isOn: Binding {
                social.me?.sharingSince == nil
            } set: { shares in
                isWorking = true
                Task {
                    // Taking visits back from friends is asked about first.
                    let count = shares ? 0 : await social.earlierShared()
                    if count > 0 { taking = count } else { await social.setSharesEarlier(shares) }
                    isWorking = false
                }
            }) {
                named("Share visits from before I joined", "clock.arrow.circlepath", .honey)
            }
            .confirmationDialog(
                taking == 1 ? "Take back 1 earlier visit?" : "Take back \(taking ?? 0) earlier visits?",
                isPresented: Binding { taking != nil } set: { if !$0 { taking = nil } }, titleVisibility: .visible
            ) {
                Button("Take back", role: .destructive) { Task { await social.setSharesEarlier(false) } }
            } message: {
                Text("Friends no longer see visits from before you joined, and their paws on them go.")
            }
            .tint(Tint.leaf.color)
            .disabled(isWorking)
            .airy()
            .accessibilityIdentifier("account-earlier")
            // Not all of them, but these.
            if social.me?.sharingSince != nil, earlierCount > 0 {
                NavigationLink(value: FriendsRoute.earlier) { count("Pick earlier visits to share", "checklist", .honey, earlierCount) }
                    .accessibilityIdentifier("account-pick-earlier")
            }
            Toggle(isOn: Binding {
                social.me?.isFindable != false
            } set: { isFindable in
                isWorking = true
                Task {
                    await social.setFindable(isFindable)
                    isWorking = false
                }
            }) {
                named("Found by search", "magnifyingglass", .leaf)
            }
            .tint(Tint.leaf.color)
            .disabled(isWorking)
            .airy()
            .accessibilityHint("Off, only your code or link leads to you")
            .accessibilityIdentifier("account-findable")
            // The sample's friends do nothing while it is closed.
            if !app.isDemo {
                NavigationLink { FriendNoticesView() } label: {
                    HStack {
                        named("Notifications", "bell", .rose)
                        Spacer(minLength: Space.medium)
                        Text(social.notices.isOn && !app.permission.isDenied ? "On" : "Off").foregroundStyle(Color.secondaryInk)
                    }
                    .airy()
                }
                .accessibilityIdentifier("account-notices")
            }
            NavigationLink(value: FriendsRoute.agreement) { named("What Daijin shares", "hand.raised", .sea).airy() }
                .accessibilityIdentifier("account-agreement")
            if !social.hidden.isEmpty {
                NavigationLink(value: FriendsRoute.hidden) { count("Hidden", "eye.slash", .stone, social.hidden.count) }
                    .accessibilityIdentifier("account-hidden")
            }
            NavigationLink(value: FriendsRoute.blocked) { count("Blocked", "nosign", .stone, social.blocked.count) }
                .accessibilityIdentifier("account-blocked")
            Gap()
            Button { isSigningOut = true } label: { Text("Sign out").airy() }
                .disabled(social.isDeletingAccount)
                .accessibilityIdentifier("sign-out")
                .confirmationDialog("Sign out of Friends?", isPresented: $isSigningOut, titleVisibility: .visible) {
                    Button("Sign out") { Task { await social.signOut() } }
                } message: {
                    Text("Friends’ visits leave this iPhone. What you shared stays with them. Your journal and your money don’t change.")
                }
            Button(role: .destructive) { isDeleting = true } label: {
                HStack(spacing: Space.row) {
                    Text(social.isDeletingAccount ? "Deleting your account" : "Delete account").contentTransition(.opacity)
                    if social.isDeletingAccount { ProgressView().fades() }
                }
                .airy()
            }
            .foregroundStyle(.red)
            .motion(Motion.fade, value: social.isDeletingAccount)
            .disabled(isWorking || social.isDeletingAccount)
            .accessibilityIdentifier("delete-account")
            .confirmationDialog("Delete your account?", isPresented: $isDeleting, titleVisibility: .visible) {
                Button("Delete account", role: .destructive) { Task { await social.deleteAccount() } }
            } message: {
                Text("Removes your name and handle, your friends, your paws, and every visit and photo you shared. Your journal and your money stay on this iPhone. Nobody can take your handle for 90 days, not even you. This can’t be undone.")
            }
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isEditing) { ProfileEditor(name: social.displayName, handle: social.handle, about: social.me?.about ?? "") }
        .task { await social.refreshBlocked() }
        .task(id: social.revision) { earlierCount = await social.earlierVisits().count }
        .motion(Motion.fade, value: earlierCount > 0)
        .followsNoticePermission()
        #if DEBUG
        .task { if FriendsDebug.screen == "edit" { isEditing = true } }
        #endif
    }

    private var header: some View {
        HStack(spacing: Space.medium) {
            PersonMark(app.social.displayName, picture: app.social.picture, side: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.social.displayName).type(.title)
                Text("@\(app.social.handle)").type(.sub)
                if let about = app.social.me?.about, !about.isEmpty { Text(about).padding(.top, Space.half) }
                if typeSize.isAccessibilitySize { Text("Edit").foregroundStyle(Color.secondaryInk).padding(.top, Space.half) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize { Text("Edit").foregroundStyle(Color.secondaryInk) }
        }
        .padding(.vertical, Space.medium)
        .accessibilityElement(children: .combine)
    }

    /// As Settings writes its rows.
    private func named(_ name: String, _ symbol: String, _ tint: Tint) -> some View {
        HStack(spacing: Space.medium) {
            IconSlot(symbol, tint: tint)
            Text(name)
        }
    }

    private func count(_ name: String, _ symbol: String, _ tint: Tint, _ figure: Int) -> some View {
        HStack {
            named(name, symbol, tint)
            Spacer(minLength: Space.medium)
            if figure > 0 { Text(figure.formatted()).foregroundStyle(Color.secondaryInk).monospacedDigit() }
        }
        .airy()
    }
}

private extension View {
    /// As tall as a row, with room between rows whose words wrap at the largest sizes.
    func airy() -> some View { modifier(Airy()) }
}

private struct Airy: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content.padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0).frame(minHeight: Row.height)
    }
}

/// Another picture, name, handle or line.
struct ProfileEditor: View {
    @State private var form: ProfileForm
    @State private var picked: PhotosPickerItem?
    /// Chosen and looked at here. It goes to friends with Save and not before.
    @State private var picture: UIImage?
    @State private var removesPicture = false
    @State private var isSaving = false
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    init(name: String, handle: String, about: String) {
        _form = State(initialValue: ProfileForm(name: name, handle: handle, about: about))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.medium) {
                    pictureRow
                    ProfileFields(form: form)
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.page)
                    .padding(.vertical, Space.medium)
            }
            .pageGround()
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(!form.canSave || isSaving)
                        .accessibilityIdentifier("profile-save")
                }
            }
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self), let square = await Self.square(from: data) else {
                    app.problem = "Daijin couldn’t read that picture. Try another one."
                    return
                }
                picture = square
                removesPicture = false
            }
        }
        .interactiveDismissDisabled(isSaving)
        .presentsProblems()
    }

    private var hasPicture: Bool { picture != nil || app.social.picture != nil && !removesPicture }

    private var pictureRow: some View {
        let words = hasPicture ? "Change" : "Add a picture", height = Row.target - 14
        return HStack(spacing: Space.medium) {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFill().frame(width: 72, height: 72).clipShape(.circle)
                    .accessibilityLabel("Your new picture")
            } else {
                PersonMark(form.name, picture: removesPicture ? nil : app.social.picture, side: 72)
            }
            PhotosPicker(selection: $picked, matching: .images, preferredItemEncoding: .compatible) {
                Text(words).frame(minHeight: height)
            }
            .buttonStyle(.quietCapsule)
            .accessibilityIdentifier("profile-picture")
            if hasPicture {
                Button("Remove") {
                    picture = nil
                    picked = nil
                    removesPicture = true
                }
                .buttonStyle(.quietCapsule)
                .accessibilityIdentifier("profile-picture-remove")
            }
        }
    }

    @concurrent
    private nonisolated static func square(from data: Data) async -> UIImage? { ProfilePicture.square(from: data) }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        guard await form.save(with: app.social) else { return }
        if picture != nil || removesPicture && app.social.picture != nil {
            guard await app.social.setPicture(picture) else { return }
        }
        dismiss()
    }
}
