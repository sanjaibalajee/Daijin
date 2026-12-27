import DaijinCore
import SwiftUI

/// A stamp as a small line drawing in ink, in the hand of the brush-pen cat:
/// a paw print for a first visit, a tally of five for a regular. Never an emoji.
struct StampMark: View {
    var kind: Stamp.Kind
    @ScaledMetric(relativeTo: .title2) private var side: CGFloat = 26

    var body: some View {
        Group {
            switch kind {
            case .firstVisit: Paw()
            case .regular: Tally()
            }
        }
        .frame(width: side, height: side)
        // Pressed on by hand, so never quite straight.
        .rotationEffect(.degrees(kind == .firstVisit ? -10 : 4))
        .foregroundStyle((kind == .firstVisit ? StampArt.first : .regular).ink.color)
        .accessibilityElement()
        .accessibilityLabel(kind == .firstVisit ? "First visit stamp" : "Regular stamp, five visits")
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("stamp-\(kind.rawValue)")
    }
}

/// One pad and four toes, each a single closed stroke.
private struct Paw: View {
    var body: some View {
        GeometryReader { box in
            let unit = box.size.width / 26
            PawShape().stroke(style: StrokeStyle(lineWidth: 1.7 * unit, lineCap: .round, lineJoin: .round))
        }
    }
}

private nonisolated struct PawShape: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 26
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        var path = Path()
        path.move(to: point(13, 12.5))
        path.addCurve(to: point(19.6, 19.6), control1: point(16.6, 12.3), control2: point(20.6, 16.4))
        path.addCurve(to: point(13, 21.4), control1: point(18.8, 22.6), control2: point(15.4, 21.2))
        path.addCurve(to: point(6.4, 19.6), control1: point(10.6, 21.2), control2: point(7.2, 22.6))
        path.addCurve(to: point(13, 12.5), control1: point(5.4, 16.4), control2: point(9.4, 12.3))
        path.closeSubpath()
        // Toes: two tall ones in the middle, two lower at the sides.
        let toes: [(x: CGFloat, y: CGFloat, turn: Double)] = [(4.6, 11.4, -24), (9.6, 6.6, -8), (16.4, 6.6, 8), (21.4, 11.4, 24)]
        for toe in toes {
            let middle = point(toe.x, toe.y)
            path.addPath(
                Path(ellipseIn: CGRect(x: -1.9 * unit, y: -2.6 * unit, width: 3.8 * unit, height: 5.2 * unit))
                    .applying(CGAffineTransform(rotationAngle: toe.turn * .pi / 180))
                    .applying(CGAffineTransform(translationX: middle.x, y: middle.y))
            )
        }
        return path
    }
}

/// Four strokes and one across them, as counted on a wall.
private struct Tally: View {
    var body: some View {
        GeometryReader { box in
            let unit = box.size.width / 26
            TallyShape().stroke(style: StrokeStyle(lineWidth: 1.9 * unit, lineCap: .round, lineJoin: .round))
        }
    }
}

private nonisolated struct TallyShape: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 26
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        // Drawn by hand: no two strokes stand quite alike.
        let strokes: [(top: CGPoint, foot: CGPoint)] = [
            (point(5.2, 5.4), point(4.6, 20.8)),
            (point(10.2, 4.8), point(10.0, 21.2)),
            (point(15.4, 5.2), point(15.6, 20.6)),
            (point(20.4, 4.6), point(21.0, 21.0)),
        ]
        var path = Path()
        for stroke in strokes {
            path.move(to: stroke.top)
            path.addLine(to: stroke.foot)
        }
        path.move(to: point(1.8, 17.4))
        path.addQuadCurve(to: point(24.4, 8.4), control: point(14, 14.2))
        return path
    }
}
