import DaijinCore
import UIKit

/// What one pin shows right now. Two pins with the same look share one picture.
struct PinLook: Hashable {
    enum Mark: Hashable {
        /// Visited, seen from far: a solid persimmon dot.
        case dot
        /// Saved, seen from far: a thin ring.
        case ring
        /// Shut for good: a thin gray circle around nothing.
        case closed(large: Bool)
        /// A starter place: a small dot in the color of its kind. Several of them: a gray one.
        case quiet(Tint, large: Bool)
        /// Where only friends have been, seen from far: a small diamond.
        /// Its shape says so, and not its color alone.
        case diamond
        /// A symbol in its color on a small pale disc: somewhere the user hasn't been.
        case glyph(String, Tint)
        /// A symbol on a disc full of its color: the user's own, or just found.
        case solid(String, Tint)
        /// The newest photo, round. `side` is the photo's diameter.
        case photo(String, side: CGFloat)
        /// A photo that is still being read.
        case blank(side: CGFloat)
        /// Several places without a photo between them.
        case count(Int, isQuiet: Bool)
        /// The selected pin without a photo: its symbol, larger.
        case chosenGlyph(String, Tint)
    }

    var mark: Mark
    /// The persimmon ring of the selected pin.
    var isChosen = false
    /// A friend's photo, which a thin honey ring sets apart from the user's own.
    var isFriends = false
    /// A cluster's number, on the corner.
    var badge: Int?
    /// What waits at the place, on the lower corner.
    var sticker: Pin.Sticker?
}

extension PinLook {
    static let chosenSide: CGFloat = 56

    /// A single place.
    init(_ pin: Pin, tier: MapTier, isChosen: Bool) {
        self.isChosen = isChosen
        let isFar = tier == .city
        if isChosen {
            mark = if let thumb = pin.thumbName { .photo(thumb, side: Self.chosenSide) } else { .chosenGlyph(Self.symbol(of: pin), Self.tint(of: pin)) }
            sticker = pin.sticker
            return
        }
        // What waits somewhere is seen from any height.
        if isFar, let sticker = pin.sticker {
            mark = .solid(sticker.symbol, .persimmon)
            return
        }
        mark = switch pin.kind {
        case .visited:
            if isFar { .dot } else if let thumb = pin.thumbName { .photo(thumb, side: tier == .street ? 44 : 36) } else { .solid(Self.symbol(of: pin), Self.tint(of: pin)) }
        case .saved: isFar ? .ring : .solid(Self.symbol(of: pin), Self.tint(of: pin))
        case .friend:
            if isFar { .diamond } else if let thumb = pin.thumbName { .photo(thumb, side: Self.friendSide(tier)) } else { .glyph("person.2", .honey) }
        case .starter:
            tier == .street || tier == .neighbourhood && (pin.isNotable || pin.sticker != nil)
                ? .glyph(Self.symbol(of: pin), Self.tint(of: pin)) : .quiet(Self.tint(of: pin), large: false)
        case .found: .solid(Self.symbol(of: pin), Self.tint(of: pin))
        case .closed: .closed(large: !isFar)
        }
        isFriends = pin.kind == .friend
        sticker = pin.sticker
    }

    /// Several places drawn as one: the newest photo and how many.
    init(cluster pins: [Pin], tier: MapTier) {
        let isQuiet = pins.allSatisfy { $0.group == .starter }
        // Friends' places gather among themselves, so one speaks for all.
        isFriends = pins.allSatisfy { $0.kind == .friend }
        // A place that shut speaks for none that is open.
        let open = pins.filter { $0.kind != .closed }
        if isQuiet {
            mark = .quiet(.stone, large: true)
        } else if isFriends, tier == .city {
            // How many there are says little from this far, and would be louder than the user's own dots.
            mark = .diamond
        } else if let thumb = open.sorted(by: { ($0.lastVisitAt ?? .distantPast) > ($1.lastVisitAt ?? .distantPast) }).lazy.compactMap(\.thumbName).first {
            mark = .photo(thumb, side: isFriends ? Self.friendSide(tier) : tier == .street ? 44 : 36)
            badge = pins.count
        } else {
            mark = .count(pins.count, isQuiet: isFriends || open.isEmpty)
        }
        sticker = pins.lazy.compactMap(\.sticker).first
    }

    /// Always a step smaller than the user's own photos.
    private static func friendSide(_ tier: MapTier) -> CGFloat { tier == .street ? 36 : 28 }

    private static func symbol(of pin: Pin) -> String {
        pin.kind == .saved ? "bookmark.fill" : pin.place.category.symbol
    }

    private static func tint(of pin: Pin) -> Tint {
        pin.kind == .saved ? .sea : pin.kind == .closed ? .stone : pin.place.category.tint
    }

    /// The thumbnail this look needs before it can be drawn.
    var photo: (name: String, side: CGFloat)? {
        if case .photo(let name, let side) = mark { (name, side) } else { nil }
    }

    /// The diameter of the photo, whether or not it is here yet.
    var photoSide: CGFloat? {
        switch mark {
        case .photo(_, let side), .blank(let side): side
        default: nil
        }
    }

    /// The same pin while its photo is read.
    var waiting: PinLook {
        guard let photo else { return self }
        return PinLook(mark: .blank(side: photo.side), isChosen: isChosen, isFriends: isFriends, badge: badge, sticker: sticker)
    }
}

/// Draws pins as plain pictures and keeps them: one per look, appearance and
/// text size. Photos are cut round off the main thread, in two sizes.
///
/// Nothing here is a view. A pin on the map is an image and, close up, a
/// second image with its name.
final class PinArt {
    struct Picture {
        var image: UIImage
        /// What the pin measures, without the room its shadow needs.
        var size: CGSize
    }

    /// Room around every mark for its shadow.
    static let bleed: CGFloat = 6
    /// The two sizes a photo is cut to. Each pin size is drawn from the next larger one.
    private static let discSides: [CGFloat] = [36, 56]

    private let moments: MomentFiles
    private var pictures = Shelf<PictureKey, Picture>(room: 24_000_000)
    private var captions = Shelf<CaptionKey, Picture>(room: 6_000_000)
    private var discs = Shelf<DiscKey, UIImage>(room: 24_000_000)
    private var cutting: [DiscKey: Task<UIImage?, Never>] = [:]

    init(moments: MomentFiles) {
        self.moments = moments
        // The camera needs the room more. What is on the map is drawn again when it is asked for.
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.clear() }
        }
    }

    private func clear() {
        pictures.clear()
        captions.clear()
        discs.clear()
    }

    /// Pictures drawn before, up to so many bytes. When they are full it starts
    /// over: whatever is still on the map holds its own, and the rest is drawn again.
    private struct Shelf<Key: Hashable, Value> {
        let room: Int
        private var values: [Key: Value] = [:]
        private var bytes = 0

        init(room: Int) { self.room = room }

        subscript(key: Key) -> Value? { values[key] }

        mutating func keep(_ value: Value, of image: UIImage, for key: Key) {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            if bytes + cost > room { clear() }
            if values.updateValue(value, forKey: key) == nil { bytes += cost }
        }

        mutating func clear() {
            values = [:]
            bytes = 0
        }
    }

    private struct PictureKey: Hashable {
        var look: PinLook
        var isDark: Bool
        var text: UIContentSizeCategory
    }

    private struct CaptionKey: Hashable {
        var name: String
        var isQuiet: Bool
        var isDark: Bool
        var text: UIContentSizeCategory
    }

    private struct DiscKey: Hashable {
        var name: String
        var side: CGFloat
    }

    // MARK: - Photos

    /// Reads and cuts the photo this look needs, unless it is ready.
    func prepare(_ look: PinLook) async {
        guard let photo = look.photo else { return }
        _ = await disc(named: photo.name, side: Self.discSide(for: photo.side))
    }

    func isReady(_ look: PinLook) -> Bool {
        guard let photo = look.photo else { return true }
        return discs[DiscKey(name: photo.name, side: Self.discSide(for: photo.side))] != nil
    }

    private static func discSide(for side: CGFloat) -> CGFloat {
        discSides.first { $0 >= side } ?? discSides[discSides.count - 1]
    }

    private func disc(named name: String, side: CGFloat) async -> UIImage? {
        let key = DiscKey(name: name, side: side)
        if let disc = discs[key] { return disc }
        if let task = cutting[key] { return await task.value }
        let moments = moments, scale = UITraitCollection.current.displayScale
        // Kept by the task itself, so everyone who waited for it finds it there.
        let task = Task<UIImage?, Never> { [weak self] in
            // A 3:4 picture has to be this long for its short side to fill the circle.
            guard let thumb = await moments.thumbnail(named: name, side: (side * 4 / 3).rounded(.up)) else {
                // A friend's photo that didn't get here is asked for again next time.
                self?.cutting[key] = nil
                return nil
            }
            let disc = await Task.detached(priority: .userInitiated) { Self.cutRound(thumb, side: side, scale: scale) }.value
            self?.discs.keep(disc, of: disc, for: key)
            self?.cutting[key] = nil
            return disc
        }
        cutting[key] = task
        return await task.value
    }

    /// The middle of a picture as a circle. Safe on any thread.
    private nonisolated static func cutRound(_ image: UIImage, side: CGFloat, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            UIBezierPath(ovalIn: bounds).addClip()
            let fill = max(side / image.size.width, side / image.size.height)
            let size = CGSize(width: image.size.width * fill, height: image.size.height * fill)
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
    }

    // MARK: - Marks

    /// The picture of a look. A photo that isn't read yet comes as a blank disc
    /// of the same size; ask again after `prepare`.
    func picture(_ look: PinLook, traits: UITraitCollection) -> Picture {
        let look = isReady(look) ? look : look.waiting
        let key = PictureKey(look: look, isDark: traits.userInterfaceStyle == .dark, text: traits.preferredContentSizeCategory)
        if let picture = pictures[key] { return picture }
        let picture = draw(look, traits: traits)
        pictures.keep(picture, of: picture.image, for: key)
        return picture
    }

    private struct Palette {
        var ink: UIColor
        var ground: UIColor
        var gray: UIColor
        var raised: UIColor
        var accent: UIColor
        private let traits: UITraitCollection

        init(_ traits: UITraitCollection) {
            ink = UIColor.label.resolvedColor(with: traits)
            ground = UIColor.ground.resolvedColor(with: traits)
            gray = UIColor.secondaryInk.resolvedColor(with: traits)
            raised = UIColor.surfaceRaised.resolvedColor(with: traits)
            accent = UIColor.persimmon.resolvedColor(with: traits)
            self.traits = traits
        }

        func color(_ tint: Tint) -> UIColor {
            let color: UIColor = switch tint {
            case .persimmon: .persimmon
            case .honey: .tintHoney
            case .leaf: .tintLeaf
            case .sea: .tintSea
            case .rose: .tintRose
            case .iris: .tintIris
            case .stone: .tintStone
            }
            return color.resolvedColor(with: traits)
        }

        /// What is written on a disc full of the color.
        func ink(on tint: Tint) -> UIColor { tint == .persimmon ? UIColor.onAccent.resolvedColor(with: traits) : ground }
    }

    private func draw(_ look: PinLook, traits: UITraitCollection) -> Picture {
        let colors = Palette(traits)
        let stampFont = Self.stampFont(traits)
        // The disc itself, then what goes around it.
        let core: CGFloat = switch look.mark {
        case .dot: 11
        case .ring: 10
        case .closed(let large): large ? 16 : 11
        case .diamond: 9
        case .quiet(_, let large): large ? 7.5 : 7
        case .glyph: 24
        case .solid: 28
        case .photo(_, let side), .blank(let side): side
        case .count(let count, _): max(26, ("\(count)" as NSString).size(withAttributes: [.font: stampFont]).width + 14)
        case .chosenGlyph: 44
        }
        let halo: CGFloat = switch look.mark {
        case .dot, .ring, .closed: 1.5
        case .quiet: 1
        case .diamond, .solid: 1.5
        case .glyph, .count: 0
        case .photo, .blank, .chosenGlyph: 2
        }
        let ring: CGFloat = look.isChosen ? 3 : look.isFriends && look.photoSide != nil ? 1.5 : 0
        let side = core + 2 * (halo + ring)
        let bleed = Self.bleed
        let canvas = CGRect(x: 0, y: 0, width: side + 2 * bleed, height: side + 2 * bleed)
        let format = UIGraphicsImageRendererFormat(for: traits)
        format.opaque = false

        let image = UIGraphicsImageRenderer(bounds: canvas, format: format).image { renderer in
            let context = renderer.cgContext
            let centre = CGPoint(x: canvas.midX, y: canvas.midY)
            func circle(_ diameter: CGFloat) -> UIBezierPath {
                UIBezierPath(ovalIn: CGRect(x: centre.x - diameter / 2, y: centre.y - diameter / 2, width: diameter, height: diameter))
            }
            /// A square on its corner, as wide as a circle of that diameter.
            func diamond(_ width: CGFloat) -> UIBezierPath {
                let side = width / 2.squareRoot() + 1
                let path = UIBezierPath(roundedRect: CGRect(x: -side / 2, y: -side / 2, width: side, height: side), cornerRadius: 1.5)
                path.apply(CGAffineTransform(translationX: centre.x, y: centre.y).rotated(by: .pi / 4))
                return path
            }
            // What lifts the pin off the map: a soft shadow under anything
            // large enough to carry one.
            let casts = core >= 22
            context.saveGState()
            if casts {
                context.setShadow(offset: CGSize(width: 0, height: 1), blur: 4, color: UIColor.black.withAlphaComponent(0.22).cgColor)
            }
            if look.mark == .diamond {
                context.restoreGState()
                colors.ground.setFill()
                diamond(core + 2 * halo).fill()
            } else if ring > 0 {
                (look.isChosen ? colors.accent : colors.color(.honey)).setFill()
                circle(side).fill()
                context.restoreGState()
                colors.ground.setFill()
                circle(core + 2 * halo).fill()
            } else if halo > 0 || casts {
                colors.ground.setFill()
                circle(core + 2 * halo).fill()
                context.restoreGState()
            } else {
                context.restoreGState()
            }

            switch look.mark {
            case .dot:
                colors.accent.setFill()
                circle(core).fill()
            case .ring:
                colors.color(.sea).setFill()
                circle(core).fill()
                colors.ground.setFill()
                circle(core - 4).fill()
            case .closed:
                colors.gray.setFill()
                circle(core).fill()
                colors.ground.setFill()
                circle(core - 2.5).fill()
            case .diamond:
                colors.color(.honey).setFill()
                diamond(core).fill()
            case .quiet(let tint, _):
                colors.color(tint).withAlphaComponent(0.8).setFill()
                circle(core).fill()
            case .glyph(let symbol, let tint):
                colors.color(tint).withAlphaComponent(0.17).setFill()
                circle(core).fill()
                Self.drawSymbol(symbol, size: 11.5, weight: .medium, color: colors.color(tint), at: centre)
            case .solid(let symbol, let tint):
                colors.color(tint).setFill()
                circle(core).fill()
                Self.drawSymbol(symbol, size: 12.5, weight: .semibold, color: colors.ink(on: tint), at: centre)
            case .chosenGlyph(let symbol, let tint):
                colors.color(tint).withAlphaComponent(0.17).setFill()
                circle(core).fill()
                Self.drawSymbol(symbol, size: 19, weight: .medium, color: colors.color(tint), at: centre)
            case .photo(let name, let photoSide):
                if let disc = discs[DiscKey(name: name, side: Self.discSide(for: photoSide))] {
                    context.interpolationQuality = .high
                    disc.draw(in: CGRect(x: centre.x - core / 2, y: centre.y - core / 2, width: core, height: core))
                }
            case .blank:
                colors.raised.setFill()
                circle(core).fill()
            case .count(let count, let isQuiet):
                if !isQuiet {
                    colors.ink.setFill()
                    circle(core).fill()
                }
                Self.drawNumber(count, font: stampFont, color: isQuiet ? colors.gray : colors.ground, at: centre)
            }

            if let badge = look.badge {
                // The count sits on the corner, ink on ground like the tab's.
                let text = "\(badge)" as NSString
                let width = max(18, text.size(withAttributes: [.font: stampFont]).width + 10)
                let height = max(18, stampFont.lineHeight + 2)
                let box = CGRect(x: min(canvas.maxX - width - 1, centre.x + side / 2 - width * 0.62), y: max(1, centre.y - side / 2 - height * 0.28), width: width, height: height)
                colors.ground.setFill()
                UIBezierPath(roundedRect: box.insetBy(dx: -1.5, dy: -1.5), cornerRadius: (height + 3) / 2).fill()
                colors.ink.setFill()
                UIBezierPath(roundedRect: box, cornerRadius: height / 2).fill()
                Self.drawNumber(badge, font: stampFont, color: colors.ground, at: CGPoint(x: box.midX, y: box.midY))
            }
            if let sticker = look.sticker {
                let spot = CGPoint(x: centre.x + side * 0.35, y: centre.y + side * 0.35)
                func disc(_ diameter: CGFloat) -> UIBezierPath {
                    UIBezierPath(ovalIn: CGRect(x: spot.x - diameter / 2, y: spot.y - diameter / 2, width: diameter, height: diameter))
                }
                colors.ground.setFill()
                disc(19).fill()
                colors.accent.setFill()
                disc(16).fill()
                Self.drawSymbol(sticker.symbol, size: 8, weight: .semibold, color: colors.ink(on: .persimmon), at: spot)
            }
        }
        return Picture(image: image, size: CGSize(width: side, height: side))
    }

    private static func drawSymbol(_ name: String, size: CGFloat, weight: UIImage.SymbolWeight, color: UIColor, at centre: CGPoint) {
        let shape = UIImage.SymbolConfiguration(pointSize: size, weight: weight)
        guard let symbol = (UIImage(systemName: name, withConfiguration: shape) ?? UIImage(systemName: "mappin", withConfiguration: shape))?
            .withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        symbol.draw(at: CGPoint(x: centre.x - symbol.size.width / 2, y: centre.y - symbol.size.height / 2))
    }

    private static func drawNumber(_ number: Int, font: UIFont, color: UIColor, at centre: CGPoint) {
        let text = "\(number)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = text.size(withAttributes: attributes)
        text.draw(at: CGPoint(x: centre.x - size.width / 2, y: centre.y - size.height / 2), withAttributes: attributes)
    }

    // MARK: - Names

    /// One line of name for under a pin, with a rim in the page's colour so it
    /// reads on roads and parks alike.
    func caption(_ name: String, isQuiet: Bool, traits: UITraitCollection) -> Picture {
        let key = CaptionKey(name: name, isQuiet: isQuiet, isDark: traits.userInterfaceStyle == .dark, text: traits.preferredContentSizeCategory)
        if let caption = captions[key] { return caption }
        let colors = Palette(traits)
        let font = isQuiet ? Self.quietFont(traits) : Self.stampFont(traits)
        let rim: CGFloat = 3
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        let text = name as NSString
        let width = min(isQuiet ? Self.quietCaptionWidth : Self.captionWidth, ceil(text.size(withAttributes: [.font: font]).width)) + 2 * rim
        let size = CGSize(width: width, height: ceil(font.lineHeight) + 2 * rim)
        let format = UIGraphicsImageRendererFormat(for: traits)
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let box = CGRect(origin: .zero, size: size).insetBy(dx: rim, dy: rim)
            renderer.cgContext.setLineJoin(.round)
            text.draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [
                .font: font, .paragraphStyle: style, .strokeColor: colors.ground, .strokeWidth: 2 * rim / font.pointSize * 100,
            ], context: nil)
            text.draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [
                .font: font, .paragraphStyle: style, .foregroundColor: isQuiet ? colors.gray : colors.ink,
            ], context: nil)
        }
        let caption = Picture(image: image, size: size)
        captions.keep(caption, of: image, for: key)
        return caption
    }

    /// The widest a name gets before it is cut.
    private static let captionWidth: CGFloat = 132
    private static let quietCaptionWidth: CGFloat = 108

    /// `stamp`: footnote semibold. It grows with the text size, but a map of
    /// names in the largest sizes would be only names.
    private static func stampFont(_ traits: UITraitCollection) -> UIFont {
        UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: TextRole.floor, weight: .semibold), maximumPointSize: 19, compatibleWith: traits)
    }

    private static func quietFont(_ traits: UITraitCollection) -> UIFont {
        UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: TextRole.floor, weight: .medium), maximumPointSize: 19, compatibleWith: traits)
    }
}
