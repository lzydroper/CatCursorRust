import AppKit
import QuartzCore

/// Layer-backed view that blits the cropped pet / yarn sprites rendered by the Rust engine.
/// Sprite rects from the engine use a top-left origin in logical points (like the Windows
/// overlay and the JS canvas); this view converts them to AppKit's bottom-left coordinates.
final class SpriteView: NSView {
    private let catLayer = CALayer()
    private let yarnLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        for (l, z) in [(catLayer, 1.0 as CGFloat), (yarnLayer, 2.0 as CGFloat)] {
            l.anchorPoint = .zero
            l.zPosition = z
            l.masksToBounds = false
            l.contentsGravity = .resize
            l.minificationFilter = .linear
            l.magnificationFilter = .linear
            l.isHidden = true
            layer?.addSublayer(l)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(cat: PetSprite?, yarn: PetSprite?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        blit(catLayer, cat)
        blit(yarnLayer, yarn)
        CATransaction.commit()
    }

    func clear() { apply(cat: nil, yarn: nil) }

    private func blit(_ target: CALayer, _ sprite: PetSprite?) {
        guard let sprite else {
            target.isHidden = true
            target.contents = nil
            return
        }
        let r = sprite.rect
        target.isHidden = false
        target.contents = sprite.image
        // Engine coordinates: top-left origin, y down. AppKit layers: bottom-left origin.
        target.frame = CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height)
        target.contentsScale = window?.backingScaleFactor ?? 2.0
    }
}

/// The red laser pointer dot drawn above every normal window.
final class LaserDotView: NSView {
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let colors = [
            CGColor(srgbRed: 1, green: 0.045, blue: 0.08, alpha: 0.8),
            CGColor(srgbRed: 1, green: 0.045, blue: 0.08, alpha: 0),
        ] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors,
                                 locations: [0, 1]) {
            ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center,
                                   endRadius: min(bounds.width, bounds.height) / 2, options: [])
        }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fillEllipse(in: bounds.insetBy(dx: 7, dy: 7))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.045, blue: 0.08, alpha: 1))
        ctx.fillEllipse(in: bounds.insetBy(dx: 8.5, dy: 8.5))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.85))
        ctx.fillEllipse(in: bounds.insetBy(dx: 11, dy: 11))
    }
}

/// Detects a fullscreen app / game / video in the foreground so the pet can step aside.
enum FullscreenDetector {
    private static let ignoredBundles: Set<String> = [
        "com.apple.dock", "com.apple.controlcenter", "com.apple.systemuiserver",
        "com.apple.WindowManager", "com.apple.notificationcenterui", "com.apple.spotlight",
        "com.apple.loginwindow", "com.apple.ScreenSaver.Engine",
    ]

    static func isActive() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        let pid = front.processIdentifier
        if pid == ProcessInfo.processInfo.processIdentifier { return false }
        if let bid = front.bundleIdentifier, ignoredBundles.contains(bid) { return false }
        guard
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
                as? [[String: Any]],
            let mainHeight = NSScreen.screens.first?.frame.height, mainHeight > 0
        else { return false }
        let screens = NSScreen.screens
        for w in list {
            guard let owner = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, owner == pid,
                  let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue, layer == 0,
                  let alpha = (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha > 0.01,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  let x = (b["X"] as? NSNumber)?.doubleValue, let y = (b["Y"] as? NSNumber)?.doubleValue,
                  let width = (b["Width"] as? NSNumber)?.doubleValue,
                  let height = (b["Height"] as? NSNumber)?.doubleValue, width > 0, height > 0
            else { continue }
            // CGWindow bounds use a global top-left origin; convert to AppKit's bottom-left.
            let win = CGRect(x: x, y: mainHeight - (y + height), width: width, height: height)
            for s in screens {
                let f = s.frame
                if win.width >= f.width - 1 && win.height >= f.height - 1 && win.minX <= f.minX + 0.5
                    && win.minY <= f.minY + 0.5
                {
                    return true
                }
            }
        }
        return false
    }
}
