import DaijinCore
import MapKit
import SwiftUI

/// What can be said to a friend's visit: a line only they read, "I want to go
/// there too", and a paw.
struct VisitActions: View {
    var item: FeedItem
    /// The place's name, for VoiceOver.
    var place: String
    @Environment(AppModel.self) private var app
    /// Tapped here, before the visit itself says so.
    @State private var paw = Tapped()
    @State private var want = Tapped()

    private struct Tapped {
        var isOn: Bool?
        /// Taps that wait for their answer.
        var count = 0

        mutating func tap(_ value: Bool) {
            isOn = value
            count += 1
        }

        /// The last tap decides, unless it couldn't be done.
        mutating func answered(_ isDone: Bool) {
            count -= 1
            if !isDone, count == 0 { isOn = nil }
        }

        /// The visit says something else by now, and not because of a tap here.
        mutating func changed() { if count == 0 { isOn = nil } }
    }

    var body: some View {
        HStack(spacing: 0) {
            ReplyButton(item: item, place: place)
            WantButton(isOn: want.isOn ?? item.isWantedByMe, place: place) { isOn in
                want.tap(isOn)
                Task {
                    let isDone = await app.social.setWant(isOn, on: item)
                    want.answered(isDone)
                }
            }
            PawButton(isOn: paw.isOn ?? item.isPawedByMe, name: "\(item.author.firstName)’s visit to \(place)") { isOn in
                paw.tap(isOn)
                Task {
                    let isDone = await app.social.setPaw(isOn, on: item.id)
                    paw.answered(isDone)
                }
            }
        }
        .onChange(of: item.isWantedByMe) { want.changed() }
        .onChange(of: item.isPawedByMe) { paw.changed() }
    }
}

/// Puts a friend's place on the user's own list, and lets the friend know.
struct WantButton: View {
    var isOn: Bool
    var place: String
    var set: (Bool) -> Void
    @State private var given = 0

    var body: some View {
        Button {
            if !isOn { given += 1 }
            set(!isOn)
        } label: {
            Image(systemName: isOn ? "bookmark.fill" : "bookmark")
                .type(.title)
                .fontWeight(.regular)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(isOn ? Tint.honey.color : Color.secondaryInk)
                .swapsSymbol(isOn)
                .frame(minWidth: Row.target, minHeight: Row.target)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(Haptic.cat, trigger: given)
        .accessibilityLabel("Want to go to \(place)")
        .accessibilityValue(isOn ? "Saved" : "Not saved")
        .accessibilityHint("Your friend sees that you want to go")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("want")
    }
}

/// Hands a place to Apple Maps for the way there.
enum MapDirections {
    static func open(_ coordinate: Coordinate, name: String) {
        let item: MKMapItem
        if #available(iOS 26, *) {
            item = MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
        } else {
            item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate.location))
        }
        item.name = name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
    }
}
