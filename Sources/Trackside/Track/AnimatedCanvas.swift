import AppKit
import QuartzCore
import SwiftUI

/// A canvas that redraws at the rate asked for, and not at all when paused.
///
/// It lives in a hosting view of its own, so a frame doesn't make the rest of the
/// window lay itself out again. `TimelineView(.animation)` does, and wakes at the
/// display's full rate even when it skips frames.
struct AnimatedCanvas: NSViewRepresentable {
    typealias Draw = (GraphicsContext, CGSize) -> Void

    let framesPerSecond: Double
    let isPaused: Bool
    /// Moves on to the given moment, and returns how to draw it.
    let frame: (Date) -> Draw

    func makeNSView(context: Context) -> ClockView { ClockView() }

    func updateNSView(_ view: ClockView, context: Context) {
        view.frameProvider = frame
        view.set(framesPerSecond: framesPerSecond, isPaused: isPaused)
        // Paused, there is no tick to show what has changed.
        if isPaused { view.tick() }
    }

    static func dismantleNSView(_ view: ClockView, coordinator: ()) { view.stop() }

    private struct Picture: View {
        let draw: Draw
        var body: some View { Canvas { context, size in draw(context, size) }.ignoresSafeArea() }
    }

    final class ClockView: NSView {
        var frameProvider: (Date) -> Draw = { _ in { _, _ in } }
        private let canvas = NSHostingView(rootView: Picture { _, _ in })
        private var link: CADisplayLink?
        private var rate = 0.0, isPaused = true

        init() {
            super.init(frame: .zero)
            canvas.sizingOptions = []
            canvas.autoresizingMask = [.width, .height]
            addSubview(canvas)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        /// Clicks and hovering belong to the track underneath.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func set(framesPerSecond: Double, isPaused: Bool) {
            (rate, self.isPaused) = (framesPerSecond, isPaused)
            apply()
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            link = displayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
            apply()
        }

        private func apply() {
            let range = CAFrameRateRange(minimum: Float(rate), maximum: Float(rate), preferred: Float(rate))
            if link?.preferredFrameRateRange != range { link?.preferredFrameRateRange = range }
            if link?.isPaused != isPaused { link?.isPaused = isPaused }
        }

        @objc func tick() { canvas.rootView = Picture(draw: frameProvider(.now)) }
    }
}
