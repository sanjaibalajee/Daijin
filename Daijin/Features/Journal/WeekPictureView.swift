import DaijinCore
import Photos
import SwiftUI

/// The picture of the week as it will be, looked at before it goes anywhere.
/// Visits not every friend sees aren't on it until the user puts one back.
struct WeekPictureView: View {
    var sheet: WeekSheet
    @Environment(AppModel.self) private var app
    @State private var chosen: Set<Visit.ID> = []
    @State private var made: VisitPictureCard.Made?
    /// The last picture's shape, kept while the next is drawn, so the switches under it stay put.
    @State private var shape: CGFloat = 0.8
    @State private var hasFailed = false
    @State private var isSaving = false
    @State private var isSaved = false
    /// Counts pictures that got into Photos, for the hand to feel.
    @State private var saves = 0
    @State private var folder = VisitPictureCard.folder(UUID())

    private var content: WeekPoster.Content { WeekPoster.Content(sheet, puttingBack: chosen) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.medium) {
                picture
                if !sheet.held.isEmpty { held }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Color.ground)
        .bottomAction { actions }
        .navigationTitle("Share")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: chosen) { await make() }
        .sensoryFeedback(Haptic.selection, trigger: chosen)
        .sensoryFeedback(Haptic.saved, trigger: saves)
        // Whoever it was shared with has their own copy.
        .onDisappear { try? FileManager.default.removeItem(at: folder) }
    }

    @ViewBuilder
    private var picture: some View {
        if content.photos.isEmpty {
            CatNote("Every photo of this week is private", .napping)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.large)
                .accessibilityIdentifier("week-picture-empty")
        } else if hasFailed {
            CatNote("The picture couldn’t be made", .confused)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.large)
                .accessibilityIdentifier("week-picture-failed")
        } else {
            Group {
                if let made { Image(uiImage: made.image).resizable().scaledToFit().fades() } else { Color.surfaceRaised.aspectRatio(shape, contentMode: .fit) }
            }
            .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
            // The picture is white. On a white page a hairline says where it ends.
            .overlay { RoundedRectangle(cornerRadius: Radius.photo, style: .continuous).strokeBorder(.separator) }
            .accessibilityElement()
            .accessibilityLabel(content.words.joined(separator: ", "))
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier(made == nil ? "week-picture-loading" : "week-picture")
        }
    }

    private var held: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Private").fontWeight(.semibold).frame(minHeight: Row.target).accessibilityAddTraits(.isHeader)
            ForEach(sheet.held) { item in
                Toggle(isOn: Binding { chosen.contains(item.id) } set: { if $0 { chosen.insert(item.id) } else { chosen.remove(item.id) } }) {
                    HStack(spacing: Space.medium) {
                        MomentPhoto(moment: item.moment, place: item.placeName, radius: Radius.thumbnail).frame(width: 36).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.placeName)
                            Text(item.startedAt.formatted(.dateTime.weekday(.wide))).type(.sub)
                        }
                    }
                }
                .tint(Color.secondaryInk)
                .padding(.vertical, Space.half)
                .frame(minHeight: Row.height)
                .accessibilityHint("Puts the photo on the picture")
                .accessibilityIdentifier("week-held")
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if !content.photos.isEmpty, !hasFailed {
            VStack(spacing: Space.half) {
                if let made {
                    ShareLink(item: made.file, preview: SharePreview("Your week", image: Image(uiImage: made.image))) { WideLabel("Share") }
                        .prominentAction()
                        .buttonBorderShape(.capsule)
                        .accessibilityIdentifier("week-share")
                } else {
                    // Keeps the bar as tall as it will be.
                    WideLabel("Share").hidden().accessibilityHidden(true)
                }
                QuietButton(isSaved ? "Saved to Photos" : "Save to Photos") { if let made { save(made.file) } }
                    .disabled(made == nil || isSaving || isSaved)
                    .accessibilityIdentifier("week-save")
            }
        }
    }

    private func make() async {
        // The old picture may show what was just taken off, so it goes first.
        made = nil
        isSaved = false
        hasFailed = false
        guard !content.photos.isEmpty else { return }
        let picture = await WeekPoster.render(content, moments: app.moments, into: folder)
        guard !Task.isCancelled else { return }
        if let size = picture?.image.size, size.height > 0 { shape = size.width / size.height }
        withAnimation(Motion.fade) { made = picture }
        hasFailed = picture == nil
    }

    private func save(_ file: URL) {
        isSaving = true
        Task {
            do {
                try await PhotosApp.add(file)
                isSaved = true
                saves += 1
            } catch PhotosApp.Problem.refused {
                app.problem = "Daijin may not add to Photos. You can allow it in the iPhone’s Settings, under Apps."
            } catch {
                app.problem = "The picture couldn’t be saved. Your iPhone may be full. Try again."
            }
            isSaving = false
        }
    }
}

/// Puts a picture into the iPhone's Photos. Daijin can add there and never look.
private nonisolated enum PhotosApp {
    enum Problem: Error { case refused }

    static func add(_ file: URL) async throws {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { throw Problem.refused }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: file, options: nil)
        }
    }
}
