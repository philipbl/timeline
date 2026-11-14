import SwiftUI
import TimelineUI

@main
struct TimelineiOSApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: { TimelineDocument() }) { file in
            DocumentView(document: file.document, fileURL: file.fileURL)
        }
        .commands { DocumentCommands() }

        // The document browser's opening screen, in the app icon's colors
        // (the system picks the title's color)
        DocumentGroupLaunchScene("Timeline") {
            NewDocumentButton("New Timeline")
        } background: {
            LinearGradient(
                colors: [Color(hex: "#1E7CF0"), Color(hex: "#8E4BD6")],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        } backgroundAccessoryView: { _ in
            LaunchTimeline()
        }
    }
}

/// A little timeline across the top of the opening screen, drawn like a
/// real one: unevenly spaced events, bars stacking up from the axis, and
/// each leader rising to a label (a few short "words" in the event's
/// color).
private struct LaunchTimeline: View {
    private enum Mark {
        /// A dot at `x`, labelled at `level` (0 lowest).
        case dot(x: CGFloat, level: Int, words: [CGFloat])
        /// A bar from `start` to `end`, `stack` rows up from the axis,
        /// labelled at `labelX` (none if `words` is empty).
        case bar(start: CGFloat, end: CGFloat, stack: Int, labelX: CGFloat, level: Int, words: [CGFloat])
    }

    // Positions are fractions of the axis; word widths are points
    private let marks: [(Mark, String)] = [
        (.dot(x: 0.09, level: 0, words: [22, 15]), "#FFB340"),
        (.bar(start: 0.17, end: 0.44, stack: 0, labelX: 0.21, level: 1, words: [28, 22]), "#FF6B6B"),
        (.bar(start: 0.26, end: 0.37, stack: 1, labelX: 0, level: 0, words: []), "#4DE0A8"),
        (.dot(x: 0.56, level: 2, words: [16, 26, 12]), "#FF8FC0"),
        (.bar(start: 0.64, end: 0.83, stack: 0, labelX: 0.70, level: 0, words: [24, 17]), "#FFD166"),
        (.dot(x: 0.91, level: 1, words: [24]), "#4DE0A8"),
    ]

    var body: some View {
        Canvas { context, size in
            // Near the top (the canvas starts below the status bar), over
            // the title; the launch geometry's title frame covers the
            // whole title block, so it's no help placing this
            let axisY: CGFloat = 82
            let left: CGFloat = 32, right = size.width - 32
            let x = { (fraction: CGFloat) in left + (right - left) * fraction }
            let widthScale = min(max(size.width / 500, 1), 1.6)
            let white = Color.white

            var axis = Path()
            axis.move(to: CGPoint(x: left, y: axisY))
            axis.addLine(to: CGPoint(x: right, y: axisY))
            context.stroke(axis, with: .color(white.opacity(0.45)), lineWidth: 3)
            let days = max(Int((right - left) / 34), 6)
            for i in 0...days {
                var tick = Path()
                let tx = left + (right - left) * CGFloat(i) / CGFloat(days)
                tick.move(to: CGPoint(x: tx, y: axisY - 5))
                tick.addLine(to: CGPoint(x: tx, y: axisY + 5))
                context.stroke(tick, with: .color(white.opacity(0.28)), lineWidth: 1.5)
            }

            // A leader from `top` up to a label of word-shaped strokes
            // centered on `cx`
            func label(at cx: CGFloat, from top: CGFloat, level: Int, words: [CGFloat], color: Color) {
                guard !words.isEmpty else { return }
                let widths = words.map { $0 * widthScale }
                let gap: CGFloat = 4
                let total = widths.reduce(0, +) + gap * CGFloat(widths.count - 1)
                let baseline = axisY - 24 - CGFloat(level) * 15
                var leader = Path()
                leader.move(to: CGPoint(x: cx, y: top))
                leader.addLine(to: CGPoint(x: cx, y: baseline + 3))
                context.stroke(leader, with: .color(color.opacity(0.7)), lineWidth: 1.25)
                var wx = min(max(cx - total / 2, left), right - total)
                for width in widths {
                    context.fill(
                        Path(roundedRect: CGRect(x: wx, y: baseline - 5, width: width, height: 5),
                             cornerRadius: 2.5),
                        with: .color(color))
                    wx += width + gap
                }
            }

            for (mark, hex) in marks {
                let color = Color(hex: hex)
                switch mark {
                case let .bar(start, end, stack, labelX, level, words):
                    let barY = axisY - 9 - CGFloat(stack) * 10
                    label(at: x(labelX), from: barY - 3.5, level: level, words: words, color: color)
                    context.fill(
                        Path(roundedRect: CGRect(
                            x: x(start), y: barY - 3.5, width: x(end) - x(start), height: 7),
                             cornerRadius: 3.5),
                        with: .color(color))
                case let .dot(dx, level, words):
                    label(at: x(dx), from: axisY - 8, level: level, words: words, color: color)
                    let dot = Path(ellipseIn: CGRect(x: x(dx) - 8, y: axisY - 8, width: 16, height: 16))
                    context.fill(dot, with: .color(color))
                    context.stroke(dot, with: .color(white), lineWidth: 2.5)
                }
            }
        }
        .allowsHitTesting(false)
    }
}
