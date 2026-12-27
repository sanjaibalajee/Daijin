import DaijinCore
import SwiftUI

/// A trip's name and the photo it opens with, on one page: the cover large as
/// it will be, and the trip's other photos under it to pick from.
struct TripEditor: View {
    var story: TripStory
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var cover: Visit.ID?
    @State private var isSaving = false
    @State private var failures = 0

    init(story: TripStory) {
        self.story = story
        _name = State(initialValue: story.look.name ?? "")
        _cover = State(initialValue: story.look.cover)
    }

    private var photos: [ViewedPhoto] { story.photos.viewed() }
    private var shown: ViewedPhoto? { photos.first { $0.id == (cover ?? story.cover?.id) } ?? photos.first }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.medium) {
                    // Empty, it goes by its towns, which the field then shows.
                    TextField(story.trip.name, text: $name, prompt: Text(story.trip.name).foregroundStyle(Color.secondaryInk), axis: .vertical)
                        .type(.display)
                        .submitLabel(.done)
                        .textInputAutocapitalization(.sentences)
                        .frame(minHeight: Row.target)
                        .onChange(of: name) {
                            // One line, however long: Return only puts the keyboard away.
                            let line = name.replacing("\n", with: "")
                            let kept = String(line.prefix(TripLook.longestName))
                            if kept != name { name = kept }
                        }
                        .accessibilityLabel("Name")
                        .accessibilityIdentifier("trip-name")
                    if let shown {
                        MomentPhoto(moment: shown.moment, place: shown.place)
                            .id(shown.id)
                            .fades()
                            .containerRelativeFrame(.horizontal) { width, _ in min(width - Space.page * 2, 320) }
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("Cover, \(shown.place)")
                            .accessibilityIdentifier("trip-cover")
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.small)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                if photos.count > 1 { choices }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.ground)
            .navigationTitle("Name and cover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.accessibilityIdentifier("trip-cancel") }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(isSaving).accessibilityIdentifier("trip-save")
                }
            }
        }
        .sensoryFeedback(Haptic.selection, trigger: cover)
        .sensoryFeedback(Haptic.failed, trigger: failures)
        .presentsProblems()
    }

    /// The chosen one has a ring.
    private var choices: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: Space.small) {
                ForEach(photos) { photo in
                    let isChosen = photo.id == shown?.id
                    Button { withAnimation(Motion.gentle(Motion.fade)) { cover = photo.id } } label: {
                        MomentPhoto(moment: photo.moment, place: photo.place, radius: Radius.thumbnail)
                            .frame(width: 72, height: 96)
                            .overlay {
                                if isChosen { RoundedRectangle(cornerRadius: Radius.thumbnail, style: .continuous).strokeBorder(.primary, lineWidth: 3) }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(photo.place), \(photo.time.formatted(.dateTime.day().month(.wide)))")
                    .accessibilityHint("Makes it the cover")
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                    .accessibilityIdentifier("trip-cover-choice")
                }
            }
            .frame(height: 96)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, Space.page, for: .scrollContent)
        .padding(.bottom, Space.large)
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            if await app.setLook(of: story.trip, name: name, cover: cover) { dismiss() } else {
                isSaving = false
                failures += 1
            }
        }
    }
}
