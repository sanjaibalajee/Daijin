import DaijinCore
import SwiftUI

/// The user as friends know them, what friends see, and the ways out.
struct FriendsAccountView: View {
    @Environment(AppModel.self) private var app
    @State private var isEditing = false
    @State private var isSigningOut = false
    @State private var isDeleting = false
    @State private var isWorking = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let social = app.social
        Page {
            Button { isEditing = true } label: { header }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Changes your name and handle")
                .accessibilityIdentifier("account-edit")
            NavigationLink(value: FriendsRoute.shares) {
                count("What friends see", social.me?.sharedVisitCount ?? 0)
            }
            .accessibilityIdentifier("account-shares")
            Toggle("Share visits from before I joined", isOn: Binding {
                social.me?.sharingSince == nil
            } set: { shares in
                isWorking = true
                Task {
                    await social.setSharesEarlier(shares)
                    isWorking = false
                }
            })
            // White on white in the dark otherwise.
            .tint(Color.secondaryInk)
            .disabled(isWorking)
            .airy()
            .accessibilityIdentifier("account-earlier")
            NavigationLink(value: FriendsRoute.agreement) { Text("What Daijin shares").airy() }
                .accessibilityIdentifier("account-agreement")
            NavigationLink(value: FriendsRoute.blocked) { count("Blocked", social.blocked.count) }
                .accessibilityIdentifier("account-blocked")
            Gap()
            Button("Sign out") { isSigningOut = true }
                .accessibilityIdentifier("sign-out")
                .confirmationDialog("Sign out of Friends?", isPresented: $isSigningOut, titleVisibility: .visible) {
                    Button("Sign out") { Task { await social.signOut() } }
                } message: {
                    Text("Friends’ visits leave this iPhone. What you shared stays with them. Your journal and your money don’t change.")
                }
            Button("Delete account", role: .destructive) { isDeleting = true }
                .foregroundStyle(.red)
                .disabled(isWorking)
                .accessibilityIdentifier("delete-account")
                .confirmationDialog("Delete your account?", isPresented: $isDeleting, titleVisibility: .visible) {
                    Button("Delete account", role: .destructive) {
                        isWorking = true
                        Task {
                            await social.deleteAccount()
                            isWorking = false
                        }
                    }
                } message: {
                    Text("Removes your name and handle, your friends, your paws, and every visit and photo you shared. Your journal and your money stay on this iPhone. This can’t be undone.")
                }
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isEditing) { ProfileEditor(name: social.displayName, handle: social.handle) }
        .task { await social.refreshBlocked() }
        #if DEBUG
        .task { if FriendsDebug.screen == "edit" { isEditing = true } }
        #endif
    }

    private var header: some View {
        HStack(spacing: Space.medium) {
            PersonMark(app.social.displayName, side: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.social.displayName).type(.title)
                Text("@\(app.social.handle)").type(.sub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize { Text("Edit").foregroundStyle(Color.secondaryInk) }
        }
        .padding(.vertical, Space.medium)
        .accessibilityElement(children: .combine)
    }

    private func count(_ name: String, _ figure: Int) -> some View {
        HStack {
            Text(name)
            Spacer(minLength: Space.medium)
            if figure > 0 { Text(figure.formatted()).foregroundStyle(Color.secondaryInk).monospacedDigit() }
        }
        .airy()
    }
}

private extension View {
    /// Room between rows whose words wrap at the largest sizes.
    func airy() -> some View { modifier(Airy()) }
}

private struct Airy: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content.padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
    }
}

/// Another name or handle.
private struct ProfileEditor: View {
    @State private var form: ProfileForm
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    init(name: String, handle: String) {
        _form = State(initialValue: ProfileForm(name: name, handle: handle))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                ProfileFields(form: form)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.page)
                    .padding(.vertical, Space.medium)
            }
            .background(Color.ground)
            .navigationTitle("Name and handle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await form.save(with: app.social) { dismiss() } } }
                        .disabled(!form.canSave)
                        .accessibilityIdentifier("profile-save")
                }
            }
        }
        .presentsProblems()
    }
}
