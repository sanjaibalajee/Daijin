import SwiftUI

/// What photos take on this iPhone, and what may go.
struct StorageView: View {
    @Environment(AppModel.self) private var model
    @State private var own: Int64?
    @State private var friends: Int64?
    @State private var copies: Int64?
    @State private var isClearing = false

    var body: some View {
        Page {
            FigureRow(name: "Your photos", figure: words(own)).accessibilityElement(children: .combine).accessibilityIdentifier("storage-own")
            if model.social.isOffered {
                FigureRow(name: "Friends’ photos", figure: words(friends)).accessibilityElement(children: .combine).accessibilityIdentifier("storage-friends")
                FigureRow(name: "Copies made for friends", figure: words(copies)).accessibilityElement(children: .combine)
                Button("Clear friends’ photos") {
                    isClearing = true
                    Task {
                        await model.social.clearFriendsPhotos()
                        await load()
                        isClearing = false
                    }
                }
                .disabled(isClearing || friends ?? 0 == 0)
                .accessibilityHint("Each comes back when you look at it")
                .accessibilityIdentifier("storage-clear")
                Gap()
                Toggle("Full-size photos over Wi-Fi only", isOn: Bindable(model.preferences).savesData)
                    .tint(Color.secondaryInk)
                    .accessibilityHint("Elsewhere friends’ photos come small")
                    .accessibilityIdentifier("storage-wifi")
            }
        }
        .navigationTitle("Photo storage")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func words(_ bytes: Int64?) -> String { bytes?.formatted(.byteCount(style: .file)) ?? "" }

    private func load() async {
        own = await model.moments.size()
        (friends, copies) = await model.social.photoSizes()
    }
}
