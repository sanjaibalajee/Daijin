import DaijinCore
import SwiftUI

/// The guide as it will be, in one of two shapes, with its title to change,
/// and the ways to hand it on: the picture, or plain lines for a chat.
struct GuideView: View {
    var choices: [GuideChoice]
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @State private var shape = GuideCard.Shape.post
    /// Untouched, the field shows what the places have in common.
    @State private var title = ""
    @State private var stops: [Guide.Stop]?
    @State private var photos: [Int: UIImage] = [:]
    @State private var maps: [GuideCard.Shape: GuideMap] = [:]
    @State private var made: [GuideCard.Shape: Drawn] = [:]
    /// Why there is no picture.
    @State private var failure: String?
    /// Counts the tries.
    @State private var tries = 0
    @State private var folder = VisitPictureCard.folder(UUID())

    /// A picture, and the guide it is of.
    private struct Drawn {
        var guide: Guide
        var picture: VisitPictureCard.Made
    }

    private struct Key: Equatable {
        var guide: Guide?
        var shape: GuideCard.Shape
        var tries: Int
    }

    private var fallback: String { Guide.title(areas: choices.map(\.area), cities: choices.map(\.place.city)) }
    private var guide: Guide? { stops.map { Guide(title: title, fallback: fallback, stops: $0) } }
    /// Only one that says what the title says now can be sent.
    private var ready: VisitPictureCard.Made? { made[shape].flatMap { $0.guide == guide ? $0.picture : nil } }

    var body: some View {
        NavigationStack {
            VStack(spacing: Space.medium) {
                TextField(fallback, text: $title, prompt: Text(fallback).foregroundStyle(.primary))
                    .type(.title)
                    .submitLabel(.done)
                    .frame(minHeight: Row.target)
                    .onChange(of: title) { if title.count > Guide.longestTitle { title = String(title.prefix(Guide.longestTitle)) } }
                    .accessibilityLabel("Title")
                    .accessibilityIdentifier("guide-title")
                Picker("Shape", selection: $shape) {
                    ForEach(GuideCard.Shape.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("guide-shape")
                picture.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.small)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .background(Color.ground)
            .bottomAction { actions }
            // The picture stays as large while the title is typed above it.
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .navigationTitle("Guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("guide-close")
                }
            }
        }
        .presentationDetents([.large])
        .task { await read() }
        .task(id: Key(guide: guide, shape: shape, tries: tries)) { await draw() }
        .sensoryFeedback(Haptic.selection, trigger: shape)
        // Whoever it was shared with has their own copy.
        .onDisappear { try? FileManager.default.removeItem(at: folder) }
    }

    @ViewBuilder
    private var picture: some View {
        if let failure {
            VStack(spacing: Space.medium) {
                CatNote(failure, .tornPhoto).accessibilityIdentifier("guide-failed")
                Button("Try again") {
                    self.failure = nil
                    tries += 1
                }
                .buttonStyle(.quietCapsule)
                .accessibilityIdentifier("guide-again")
            }
        } else {
            Color.surfaceRaised
                .aspectRatio(shape.size.width / shape.size.height, contentMode: .fit)
                // The last one stays while the next is drawn, so typing doesn't blink.
                .overlay { if let image = made[shape]?.picture.image { Image(uiImage: image).resizable().scaledToFit().fades() } }
                .clipShape(.rect(cornerRadius: Radius.photo, style: .continuous))
                // The picture is white. On a white page a hairline says where it ends.
                .overlay { RoundedRectangle(cornerRadius: Radius.photo, style: .continuous).strokeBorder(.separator) }
                .motion(Motion.move, value: shape)
                .accessibilityElement()
                .accessibilityLabel(((guide?.words ?? []) + [RecapPoster.signature]).joined(separator: ". "))
                .accessibilityAddTraits(.isImage)
                .accessibilityIdentifier(ready == nil ? "guide-picture-loading" : "guide-picture")
        }
    }

    private var actions: some View {
        VStack(spacing: Space.half) {
            if let ready, failure == nil {
                ShareLink(item: ready.file, preview: SharePreview(guide?.title ?? fallback, image: Image(uiImage: ready.image))) {
                    WideLabel("Share")
                }
                .prominentAction()
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("guide-send")
            } else {
                // Keeps the picture where it will be once the button is there.
                WideLabel("Share").hidden().accessibilityHidden(true)
            }
            // Works without the map, and for whoever reads it without the app.
            ShareLink(item: guide?.text ?? "") {
                Text("Send as text").frame(maxWidth: .infinity, minHeight: Row.target).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(guide == nil)
            .accessibilityIdentifier("guide-text")
        }
    }

    // MARK: - Making it

    /// What the user has at each place, and their newest photo of it.
    private func read() async {
        guard stops == nil, let journal = app.journal else { return }
        do {
            var stops: [Guide.Stop] = [], photos: [Int: UIImage] = [:]
            for (index, choice) in choices.enumerated() {
                let page = try await journal.placePage(choice.id)
                stops.append(.init(number: index + 1, name: choice.place.name, area: choice.area, usual: page?.usual ?? []))
                // As sharp as the tallest line draws it.
                if let moment = page?.visits.lazy.compactMap(\.moment).first {
                    photos[index + 1] = await app.moments.photo(of: moment, side: 210 / displayScale)
                }
            }
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            self.photos = photos
            self.stops = stops
        } catch is CancellationError {
            return
        } catch {
            failure = "Your places couldn’t be loaded"
        }
    }

    private func draw() async {
        guard let guide else {
            // The places couldn't be read, and the user asked for another try.
            if tries > 0 { await read() }
            return
        }
        guard made[shape]?.guide != guide else { return }
        // Not one for every letter.
        if made[shape] != nil {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        }
        let shape = shape
        do {
            let map: GuideMap
            if let known = maps[shape] { map = known } else {
                map = try await GuideMap.draw(choices.map(\.place.coordinate), size: GuideCard.Measures(shape: shape, stops: choices.count).map)
                maps[shape] = map
            }
            // Closed meanwhile: a file written now would have nobody to remove it.
            guard !Task.isCancelled else { return }
            guard let picture = GuideCard.render(guide, map: map, photos: photos, shape: shape, into: folder) else {
                failure = "The picture couldn’t be made"
                return
            }
            failure = nil
            withAnimation(Motion.fade) { made[shape] = Drawn(guide: guide, picture: picture) }
        } catch {
            guard !Task.isCancelled else { return }
            failure = "The map couldn’t be loaded"
        }
    }
}
