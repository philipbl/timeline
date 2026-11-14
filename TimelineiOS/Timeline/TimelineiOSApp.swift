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
        } backgroundAccessoryView: { geometry in
            LaunchTimeline(title: geometry.titleViewFrame)
        }
    }
}

/// A little timeline drawn across the top of the opening screen: an axis
/// with dots and bars like the app icon's.
private struct LaunchTimeline: View {
    let title: CGRect

    var body: some View {
        Canvas { context, size in
            let axisY = max(title.minY - 56, 70)
            let left: CGFloat = 40, right = size.width - 40
            let x = { (fraction: CGFloat) in left + (right - left) * fraction }
            let white = Color.white

            var axis = Path()
            axis.move(to: CGPoint(x: left, y: axisY))
            axis.addLine(to: CGPoint(x: right, y: axisY))
            context.stroke(axis, with: .color(white.opacity(0.45)), lineWidth: 3)
            for i in 0...20 {
                var tick = Path()
                let tx = x(CGFloat(i) / 20)
                tick.move(to: CGPoint(x: tx, y: axisY - 6))
                tick.addLine(to: CGPoint(x: tx, y: axisY + 6))
                context.stroke(tick, with: .color(white.opacity(0.3)), lineWidth: 1.5)
            }

            // (start, end or nil for a dot, color, leader height)
            let events: [(CGFloat, CGFloat?, String, CGFloat)] = [
                (0.08, nil, "#FFB340", 26), (0.2, 0.42, "#FF6B6B", 18),
                (0.5, nil, "#4DE0A8", 34), (0.6, 0.85, "#FFB340", 14),
                (0.92, nil, "#FF8FC0", 24),
            ]
            for (start, end, hex, height) in events {
                let color = Color(hex: hex)
                if let end {
                    let bar = Path(
                        roundedRect: CGRect(
                            x: x(start), y: axisY - 14, width: x(end) - x(start), height: 8),
                        cornerRadius: 4)
                    context.fill(bar, with: .color(color))
                } else {
                    var leader = Path()
                    leader.move(to: CGPoint(x: x(start), y: axisY))
                    leader.addLine(to: CGPoint(x: x(start), y: axisY - height))
                    context.stroke(leader, with: .color(white.opacity(0.6)), lineWidth: 1.5)
                    let dot = Path(ellipseIn: CGRect(
                        x: x(start) - 8, y: axisY - 8, width: 16, height: 16))
                    context.fill(dot, with: .color(color))
                    context.stroke(dot, with: .color(white), lineWidth: 2.5)
                }
            }
        }
        .allowsHitTesting(false)
    }
}
