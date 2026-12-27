import DaijinCore
import SwiftUI

/// The stamp of a season, in the ink of the page: the drawn one where there is
/// one, and otherwise lines in the same hand, inside the same uneven ring.
struct SeasonMark: View {
    var season: Season

    var body: some View {
        switch season {
        case .monsoon:
            StampArt.rain.image.resizable().scaledToFit()
        default:
            GeometryReader { box in
                let unit = box.size.width / 100
                let line = StrokeStyle(lineWidth: 2.6 * unit, lineCap: .round, lineJoin: .round)
                ZStack {
                    SeasonLines(season: season).stroke(style: line)
                    SeasonDots(season: season).fill()
                }
            }
            .aspectRatio(1, contentMode: .fit)
        }
    }
}

/// The ring and the drawing in it, as strokes.
private nonisolated struct SeasonLines: Shape {
    var season: Season

    func path(in rect: CGRect) -> Path {
        let drawing = Drawing(season)
        var path = Path()
        // Cut by hand: nearly a circle, and the same one every time.
        path.addLines((0..<72).map { step in
            let turn = Double(step)
            let radius = 47.6 + 0.32 * sin(turn * 2.4) + 0.2 * sin(turn * 5.1 + 1)
            return Drawing.point(radius, at: turn / 72 * 2 * .pi)
        })
        path.closeSubpath()
        for stroke in drawing.strokes { path.addPath(stroke.path) }
        if let smile = drawing.smile {
            path.addPath(Stroke(false, [(smile.x - 2.6, smile.y + 1), (smile.x, smile.y + 1.6), (smile.x + 3, smile.y - 1)]).path)
        }
        return path.applying(Drawing.scale(to: rect))
    }
}

private nonisolated struct SeasonDots: Shape {
    var season: Season

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for dot in Drawing(season).dots { path.addEllipse(in: CGRect(x: dot.x - 1.7, y: dot.y - 1.7, width: 3.4, height: 3.4)) }
        return path.applying(Drawing.scale(to: rect))
    }
}

/// A smooth line through points on a grid of 100 by 100.
private nonisolated struct Stroke {
    var isClosed: Bool
    var points: [CGPoint]

    init(_ isClosed: Bool, _ points: [(Double, Double)]) {
        self.isClosed = isClosed
        self.points = points.map { CGPoint(x: $0.0, y: $0.1) }
    }

    /// Catmull-Rom: through every point, with the direction of its neighbours.
    var path: Path {
        func at(_ index: Int) -> CGPoint {
            isClosed ? points[(index + points.count) % points.count] : points[min(max(index, 0), points.count - 1)]
        }
        var path = Path()
        path.move(to: at(0))
        for index in 0..<(isClosed ? points.count : points.count - 1) {
            let before = at(index - 1), from = at(index), to = at(index + 1), after = at(index + 2)
            path.addCurve(
                to: to,
                control1: CGPoint(x: from.x + (to.x - before.x) / 6, y: from.y + (to.y - before.y) / 6),
                control2: CGPoint(x: to.x - (after.x - from.x) / 6, y: to.y - (after.y - from.y) / 6)
            )
        }
        if isClosed { path.closeSubpath() }
        return path
    }
}

private nonisolated struct Drawing {
    var strokes: [Stroke] = []
    var dots: [CGPoint] = []
    var smile: CGPoint?

    init(strokes: [Stroke], dots: [(Double, Double)], smile: (Double, Double)? = nil) {
        self.strokes = strokes
        self.dots = dots.map { CGPoint(x: $0.0, y: $0.1) }
        self.smile = smile.map { CGPoint(x: $0.0, y: $0.1) }
    }

    init(_ season: Season) {
        self = switch season {
        // Has a drawing of its own.
        case .monsoon: Drawing(strokes: [], dots: [])
        // A kolam: two lines looped round nine dots.
        case .margazhi: Self.kolam
        // The pot that boils over, a mango, and the flag of the first of November.
        case .pongal:
            Drawing(
                strokes: [
                    Stroke(true, [(38, 47), (30, 55), (28, 64), (33, 73), (43, 78), (57, 78), (67, 73), (72, 64), (70, 55), (62, 47), (50, 46)]),
                    Stroke(true, [(35, 41), (50, 40), (65, 41), (66, 44), (64, 47), (50, 46.5), (36, 47), (34, 44)]),
                    Stroke(false, [(36, 40), (33, 34), (38, 29), (43, 31), (46, 24), (54, 24), (57, 31), (62, 29), (67, 34), (64, 40)]),
                    Stroke(false, [(64, 47), (67, 52), (65, 58), (61.5, 55), (60, 49)]),
                    Stroke(false, [(40, 20), (38.5, 17)]),
                    Stroke(false, [(50, 17), (50, 13.5)]),
                    Stroke(false, [(60, 20), (61.5, 17)]),
                ],
                dots: [(44, 63), (56, 63)], smile: (50, 66)
            )
        case .mango:
            Drawing(
                strokes: [
                    Stroke(true, [(47, 34), (36, 37), (28, 47), (27, 59), (34, 70), (46, 75), (59, 72), (69, 63), (74, 54), (70, 49), (65, 47), (61, 39), (55, 34.5)]),
                    Stroke(false, [(51, 34), (51.5, 29), (54, 24)]),
                    Stroke(true, [(54, 27), (60, 20), (69, 19), (76, 23), (69, 28.5), (60, 30)]),
                ],
                dots: [(42, 55), (54, 54)], smile: (48, 58)
            )
        case .rajyotsava:
            Drawing(
                strokes: [
                    Stroke(false, [(33, 24), (33.6, 50), (34, 79)]),
                    Stroke(true, [(34, 28), (43, 25.5), (53, 29), (63, 31), (73, 28), (73.4, 39), (73, 51), (63, 54), (53, 52), (43, 48.5), (34, 51), (34, 40)]),
                    Stroke(false, [(34, 39.5), (43, 37), (53, 40.5), (63, 42.5), (73, 39.5)]),
                    Stroke(false, [(27, 80), (34, 79), (41, 80)]),
                ],
                dots: []
            )
        }
    }

    private static var kolam: Drawing {
        func loop(turned: Double) -> Stroke {
            Stroke(true, (0..<32).map { step in
                let angle = Double(step) * .pi / 16
                let point = point(21 + 11 * cos(4 * angle), at: angle + turned)
                return (point.x, point.y)
            })
        }
        let dots = (0..<8).map { point(24, at: Double($0) * .pi / 4) }
        return Drawing(strokes: [loop(turned: 0), loop(turned: .pi / 4)], dots: [(50, 50)] + dots.map { ($0.x, $0.y) })
    }

    /// So far from the middle, in this direction.
    static func point(_ radius: Double, at angle: Double) -> CGPoint { CGPoint(x: 50 + radius * cos(angle), y: 50 + radius * sin(angle)) }

    static func scale(to rect: CGRect) -> CGAffineTransform {
        CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 100, y: rect.width / 100)
    }
}
