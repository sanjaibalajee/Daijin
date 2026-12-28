import DaijinCore
import SwiftUI

/// The sheet of a week, for a sheet to open with.
struct WeekRequest: Identifiable {
    var sheet: WeekSheet
    /// Straight to the picture, past the photos.
    var showsPicture = false

    var id: Date { sheet.interval.start }
}

/// The week's photos side by side, with their places and days. It is for the
/// user alone, so everything is on it. A picture of it to keep or hand on is
/// the next page.
struct WeekSheetView: View {
    var sheet: WeekSheet
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var viewing: PhotoViewing?
    @State private var isMaking: Bool
    @Namespace private var photos

    init(_ request: WeekRequest) {
        sheet = request.sheet
        _isMaking = State(initialValue: request.showsPicture)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.medium) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your week").type(.display).shrinksToFit(.display)
                        Text(sheet.days).type(.sub)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("week-heading")
                    LazyVGrid(columns: columns, alignment: .leading, spacing: Space.medium) {
                        ForEach(sheet.items) { item in cell(item) }
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.small)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .followsPhotoViewer(viewing)
            .background(Color.ground)
            .bottomAction {
                WideButton("Make a picture") { isMaking = true }.accessibilityIdentifier("week-make")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("week-close")
                }
            }
            .navigationTitle("Your week")
            .navigationBarTitleDisplayMode(.inline)
            // The page says it larger.
            .toolbar(removing: .title)
            .navigationDestination(isPresented: $isMaking) { WeekPictureView(sheet: sheet) }
        }
        .photoViewer($viewing, in: photos)
        // From a photo the user went on to the map.
        .onChange(of: app.placeToShow) { _, place in if place != nil { dismiss() } }
        .presentsProblems()
    }

    /// A quiet week has large photos. Three to a row only once there are many.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: Space.small, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : sheet.items.count > 6 ? 3 : 2)
    }

    private func cell(_ item: WeekSheet.Item) -> some View {
        Button {
            viewing = PhotoViewing(photos: sheet.items.map(\.viewed), first: item.id)
        } label: {
            VStack(alignment: .leading, spacing: Space.half) {
                MomentPhoto(moment: item.moment, place: item.placeName, radius: Radius.thumbnail)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.placeName).font(TextRole.sub.font).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    Text(item.startedAt.formatted(.dateTime.weekday(.wide))).type(.sub).lineLimit(1)
                }
            }
            .multilineTextAlignment(.leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .photoSource(item.id, in: photos)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Photo, \(item.placeName), \(item.startedAt.formatted(.dateTime.weekday(.wide)))")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the photo")
        .accessibilityIdentifier("week-photo")
    }
}

extension WeekSheet {
    /// "7 – 13 December"
    var days: String { (interval.start..<interval.end - 1).formatted(.interval.day().month(.wide)) }
}

extension WeekSheet.Item {
    var placeName: String { place ?? "Place not known" }
    var viewed: ViewedPhoto { ViewedPhoto(id: id, moment: moment, place: placeName, time: startedAt) }
}

#if DEBUG
extension WeekRequest {
    /// The sample's week is never over, so the last three months stand in for one.
    static func debug(journal: JournalStore?, now: Date) async -> WeekRequest? {
        let sheet = try? await journal?.weekSheet(in: DateInterval(start: now - 90 * 86_400, end: now + 1))
        return sheet.flatMap { $0 }.map { WeekRequest(sheet: $0, showsPicture: JournalDebug.sheet == "weekpicture") }
    }
}
#endif
