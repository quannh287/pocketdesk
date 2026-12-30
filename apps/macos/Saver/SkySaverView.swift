import ScreenSaver
import SwiftUI

/// The solar system, or the black hole with the ship crossing over it again and again. Reads nothing from the app.
final class SkySaverView: ScreenSaverView {
    #if SOLAR_SYSTEM
    private static let hole = false
    #else
    private static let hole = true
    #endif
    /// Seconds the ship takes from one end of the disk to the other.
    private static let crossing = 180.0
    private var sky: NSView?

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        // macOS keeps the host process and its views alive after the screen saver ends, and does not call stopAnimation.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(end), name: .init("com.apple.screensaver.willstop"), object: nil)
    }

    required init?(coder: NSCoder) { super.init(coder: coder) }

    override func startAnimation() {
        super.startAnimation()
        guard sky == nil else { return }
        let start = Date.now
        let host = NSHostingView(rootView: GeometryReader { geo in
            SkyView(parts: [.sky, .system, .events], size: min(geo.size.width * 0.7, geo.size.height * 0.59), hole: Self.hole,
                    ship: { (Date.now.timeIntervalSince(start) / Self.crossing).truncatingRemainder(dividingBy: 1) }, inSaver: true)
        }.background(.black).ignoresSafeArea())
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        sky = host
    }

    override func stopAnimation() {
        super.stopAnimation()
        end()
    }

    @objc private func end() {
        sky?.removeFromSuperview()
        sky = nil
    }

    // The sky keeps its own frame rate.
    override func animateOneFrame() {}
}
