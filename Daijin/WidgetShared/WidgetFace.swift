import DaijinCore
import SwiftUI
import WidgetKit

/// What the widget looks like, in each of its shapes. Settings shows the same
/// view, so what is promised there is what lands on the Home Screen.
///
/// A photo, a name and a place. Nothing is drawn on the photo, and there is
/// never an amount.
struct WidgetFace: View {
    enum Shape { case small, medium, circle, line }

    var content: WidgetSnapshot.Content
    var picture: UIImage?
    var shape: Shape

    var body: some View {
        Group {
            switch shape {
            case .small: small
            case .medium: medium
            case .circle: circle
            case .line: line
            }
        }
        // What friends did and where the user was is nobody else's to read on a locked iPhone.
        .privacySensitive(isPersonal)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    // MARK: - Home Screen

    @ViewBuilder
    private var small: some View {
        if isCat {
            cat
        } else {
            VStack(alignment: .leading, spacing: 8) {
                // The one place a photo isn't 3:4: here it takes the square the lines leave.
                if picture != nil { photo.frame(maxWidth: .infinity, maxHeight: .infinity) } else { cat }
                words
            }
        }
    }

    @ViewBuilder
    private var medium: some View {
        if isCat {
            cat
        } else {
            HStack(spacing: 16) {
                if picture != nil { photo.aspectRatio(3 / 4, contentMode: .fit) } else { cat.frame(maxWidth: 120) }
                words
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    /// One or two lines, and never below 13 pt.
    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
        }
        .lineLimit(shape == .medium ? 2 : 1)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        // Under the photo the lines come first. Beside it they would take all the width and leave it none.
        .layoutPriority(shape == .small ? 1 : 0)
    }

    // MARK: - Lock Screen

    private var circle: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let picture {
                drawn(Image(uiImage: picture)).scaledToFill().clipShape(.circle)
            } else {
                cat.padding(8)
            }
        }
        .clipShape(.circle)
    }

    private var line: some View {
        HStack(spacing: 8) {
            if picture != nil {
                photo.aspectRatio(3 / 4, contentMode: .fit)
            } else {
                cat.frame(maxWidth: isCat ? .infinity : 48)
            }
            if !isCat { words }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    // MARK: - Parts

    private var photo: some View {
        // The frame decides the size and the picture fills it, never the other way round.
        Color.clear
            .overlay { if let picture { drawn(Image(uiImage: picture)).scaledToFill() } }
            .clipShape(.rect(cornerRadius: shape == .line ? 8 : 12, style: .continuous))
    }

    private var cat: some View {
        drawn(Image(isPick ? "Cat/pose-stretch" : "Cat/sit"))
            .scaledToFit()
            .frame(maxWidth: 180, maxHeight: 120)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// On a tinted Home Screen the system paints everything in one color, which
    /// would leave a photo and the cat as plain shapes. This keeps their lights and darks.
    private func drawn(_ image: Image) -> some View {
        image.resizable().widgetAccentedRenderingMode(.desaturated)
    }

    private var isCat: Bool { content == .cat }
    private var isPick: Bool { if case .pick = content { true } else { false } }

    private var isPersonal: Bool {
        switch content {
        case .friend, .memory, .own, .earlier: true
        case .pick, .cat: false
        }
    }

    // MARK: - Words

    private var title: String {
        switch content {
        case .friend(let visit): visit.firstName
        case .memory(let memory): PhotoMemory.words(monthsAgo: memory.monthsAgo)
        case .own(let own): own.place ?? "Your photo"
        case .pick(let pick): pick.name
        case .earlier(let visit): visit.isTogether ? "You and \(visit.firstName)" : visit.firstName
        case .cat: ""
        }
    }

    private var detail: String? {
        switch content {
        case .friend(let visit): visit.place
        case .memory(let memory): memory.place
        case .own(let own): own.startedAt.formatted(.dateTime.day().month(.wide))
        // The cat beside it is what says "the cat’s pick".
        case .pick(let pick): pick.area
        case .earlier(let visit): [visit.place, when(visit)].compactMap(\.self).joined(separator: ", ")
        case .cat: nil
        }
    }

    private var spoken: String {
        switch content {
        case .friend(let visit): "\(visit.firstName)’s photo" + (visit.place.map { ", \($0)" } ?? "")
        case .memory(let memory): "Your photo, \(PhotoMemory.words(monthsAgo: memory.monthsAgo).lowercased())" + (memory.place.map { ", \($0)" } ?? "")
        case .own(let own): "Your photo" + (own.place.map { ", \($0)" } ?? "") + ", \(own.startedAt.formatted(.dateTime.day().month(.wide)))"
        case .pick(let pick): "The cat’s pick, \(pick.name)" + (pick.area.map { ", \($0)" } ?? "")
        case .earlier(let visit):
            "\(visit.firstName)’s photo" + (visit.place.map { ", \($0)" } ?? "") + ", \(when(visit))" + (visit.isTogether ? ", you were there too" : "")
        case .cat: "Daijin"
        }
    }

    /// By the day it shows on, so the words are the same however late iOS draws it.
    private func when(_ visit: WidgetSnapshot.Earlier) -> String { EarlierWords.when(visit.visitedAt, now: visit.day, calendar: .autoupdatingCurrent) }
}
