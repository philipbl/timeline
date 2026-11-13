import SwiftUI
import TimelineCore
import TimelineUI
import UIKit

/// The scrollable, pinch-zoomable timeline. Taps work like clicks on the Mac
/// canvas: an event opens its editor in a popover at the event, an empty day
/// (its label area or date labels) adds an event there.
struct TimelineCanvas<Editor: View>: View {
    let config: TimelineConfig
    let editingEventID: UUID?
    @Binding var editorPresented: Bool
    let onTapEvent: (UUID) -> Void
    let onTapDay: (Day) -> Void
    @ViewBuilder let editor: () -> Editor

    @Environment(\.colorScheme) private var colorScheme
    @State private var zoom: CGFloat = 1
    @State private var gestureBaseZoom: CGFloat?

    var body: some View {
        let dark = colorScheme == .dark
        let renderer = TimelineRenderer(config: config, layout: .continuous)
        let canvas = renderer.canvasSize

        GeometryReader { geo in
            let displayWidth = max(geo.size.width - 48, 200) * zoom
            let scale = displayWidth / canvas.width

            ScrollView([.horizontal, .vertical]) {
                Color.clear
                    .frame(width: displayWidth, height: canvas.height * scale)
                    .contentShape(Rectangle())
                    .background(TiledCanvas(config: config, dark: dark))
                    .onTapGesture { location in
                        // View points are top-left; the renderer's bottom-left
                        let point = CGPoint(
                            x: location.x / scale, y: canvas.height - location.y / scale)
                        if let hit = renderer.eventHit(at: point) {
                            onTapEvent(hit.id)
                        } else if let day = renderer.dayColumn(at: point) {
                            onTapDay(day)
                        }
                    }
                    .popover(
                        isPresented: $editorPresented,
                        attachmentAnchor: .rect(.rect(
                            anchor(renderer, scale: scale, canvasHeight: canvas.height))),
                        content: editor)
                    .padding(24)
                    // Top-aligned; leftover height collects at the bottom
                    .frame(
                        minWidth: geo.size.width, minHeight: geo.size.height,
                        alignment: .top)
            }
        }
        .background(Color(hex: dark ? "#1B1B20" : "#FAFAFC"))
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    if gestureBaseZoom == nil { gestureBaseZoom = zoom }
                    zoom = min(max((gestureBaseZoom ?? 1) * value.magnification, 0.25), 3)
                }
                .onEnded { _ in gestureBaseZoom = nil })
    }

    /// The renderer's editor anchor in this view's top-left coordinates.
    private func anchor(
        _ renderer: TimelineRenderer, scale: CGFloat, canvasHeight: CGFloat
    ) -> CGRect {
        guard let id = editingEventID, let r = renderer.editorAnchor(for: id)
        else { return .zero }
        return CGRect(
            x: r.minX * scale, y: (canvasHeight - r.maxY) * scale,
            width: 1, height: max(r.height * scale, 1))
    }
}

/// Draws the renderer's vectors into a CATiledLayer, so only the tiles on
/// screen are rasterized and memory tracks the screen, not the canvas (a
/// whole-canvas bitmap reached hundreds of MB on the Mac).
private struct TiledCanvas: UIViewRepresentable {
    let config: TimelineConfig
    let dark: Bool

    func makeUIView(context: Context) -> TiledView { TiledView() }

    func updateUIView(_ view: TiledView, context: Context) {
        view.show(config: config, dark: dark)
    }

    final class TiledView: UIView {
        override class var layerClass: AnyClass { NoFadeTiledLayer.self }

        // CATiledLayer draws tiles on background threads: what they read
        // sits behind the lock.
        private let lock = NSLock()
        private var renderer: TimelineRenderer?
        private var background: CGColor?
        private var size: CGSize = .zero

        private var shown: (config: TimelineConfig, dark: Bool)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false  // SwiftUI takes the taps
            (layer as? CATiledLayer)?.tileSize = CGSize(width: 512, height: 512)
        }

        required init?(coder: NSCoder) { fatalError() }

        /// Redraws only when the drawing changes, not on every SwiftUI
        /// update (opening the editor, say).
        func show(config: TimelineConfig, dark: Bool) {
            if let shown, shown.config == config, shown.dark == dark { return }
            shown = (config, dark)
            let renderer = TimelineRenderer(
                config: config, layout: .continuous,
                theme: dark ? .dark : .light, showToday: true)
            let background = TimelineRenderer.cg(dark ? "#1B1B20" : "#FAFAFC")
            lock.withLock {
                self.renderer = renderer
                self.background = background
            }
            setNeedsDisplay()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let newSize = bounds.size
            let changed = lock.withLock {
                defer { size = newSize }
                return size != newSize
            }
            if changed { setNeedsDisplay() }  // zoomed
        }

        override func draw(_ rect: CGRect) {
            let (renderer, background, size) = lock.withLock {
                (self.renderer, self.background, self.size)
            }
            guard let renderer, let ctx = UIGraphicsGetCurrentContext(), size.width > 0
            else { return }
            if let background {
                ctx.setFillColor(background)
                ctx.fill(rect)
            }
            // Flip to the renderer's bottom-left origin
            let scale = size.width / renderer.canvasSize.width
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: scale, y: -scale)
            renderer.drawPage(0, in: ctx)
        }
    }

    /// Tiles appear at once instead of fading in on every redraw.
    final class NoFadeTiledLayer: CATiledLayer {
        override class func fadeDuration() -> CFTimeInterval { 0 }
    }
}
