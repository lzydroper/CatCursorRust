import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import QuartzCore

// Private WindowServer hooks, same approach as the Swift/WebKit release:
// let a background (LSUIElement) app hide the system cursor and query its visibility.
private func enableBackgroundCursor() -> Bool {
    let handle = dlopen(nil, 0)
    guard let get = dlsym(handle, "CGSMainConnectionID"),
        let set = dlsym(handle, "CGSSetConnectionProperty")
    else { return false }
    let id = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)()
    let property = unsafeBitCast(
        set, to: (@convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32).self)
    return property(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
}

private func cursorVisibilityFn() -> (@convention(c) () -> Bool)? {
    let handle = dlopen(nil, 0)
    guard let sym = dlsym(handle, "CGCursorIsVisible") else { return nil }
    return unsafeBitCast(sym, to: (@convention(c) () -> Bool).self)
}

/// Owns the desktop overlay window, the laser dot, the global input monitors, the
/// cursor policy and the Rust simulation engine.
final class OverlayController: NSObject {
    let config = ConfigStore.shared
    let panel: NSPanel
    let spriteView: SpriteView
    let dotPanel: NSPanel
    let engine: PetEngine
    let epoch = CACurrentMediaTime()

    /// Called on the main thread when pause / fullscreen state changes.
    var onState: (() -> Void)?
    /// Called roughly every 3 seconds with (fps, worst frame interval in ms).
    var onPerf: ((Double, Double) -> Void)?

    private(set) var userPaused = false
    private(set) var fsPaused = false
    private(set) var fps: Double = 0
    private(set) var worstMs: Double = 0
    var isFullscreenPaused: Bool { fsPaused }

    private var link: CADisplayLink?
    private var monitors: [Any] = []
    private var eventTap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var screenFrame: NSRect
    private var screenScale: Double
    private var lastTick: CFTimeInterval
    private var lastFsCheck: CFTimeInterval = 0
    private var nextCursorCheck: CFTimeInterval = 0
    private var coveredSince: CFTimeInterval?
    private var occluded = false
    private var simLive = false
    private var drawn = false
    private var dragging = false
    private var hidden = false  // system cursor hidden by us
    private let supportsHide: Bool
    private let cursorVisible: (@convention(c) () -> Bool)?
    private var fpsWindowStart: CFTimeInterval = 0
    private var fpsFrames = 0
    private var fpsWorst: CFTimeInterval = 0

    override init() {
        let screen = NSScreen.main
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let sf = Double(screen?.backingScaleFactor ?? 2.0)
        let c = ConfigStore.shared
        screenFrame = frame
        screenScale = sf
        lastTick = CACurrentMediaTime()
        supportsHide = enableBackgroundCursor()
        cursorVisible = cursorVisibilityFn()

        panel = OverlayController.makePanel(frame: frame, level: Int(CGWindowLevelForKey(.cursorWindow)) - 1)
        spriteView = SpriteView(frame: NSRect(origin: .zero, size: frame.size))
        panel.contentView = spriteView

        let dotRect = NSRect(x: 0, y: 0, width: 24, height: 24)
        dotPanel = OverlayController.makePanel(frame: dotRect, level: Int(CGWindowLevelForKey(.cursorWindow)))
        dotPanel.contentView = LaserDotView(frame: dotRect)

        engine = PetEngine(width: Double(frame.width), height: Double(frame.height), scaleFactor: sf,
                           coat: c.coat.rawValue, sizeScale: c.size.scale,
                           reachScale: c.distance.reachScale, stage: false)
        super.init()
    }

    private static func makePanel(frame: NSRect, level: Int) -> NSPanel {
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.level = .init(rawValue: level)
        p.animationBehavior = .none
        p.isReleasedWhenClosed = false
        return p
    }

    // MARK: Lifecycle

    func start() {
        panel.orderFrontRegardless()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            self?.handle(e)
        }) {
            monitors.append(global)
        }
        // Hardware media keys (NX_SYSDEFINED, type 14) never reach normal key monitors, so
        // listen for them with an event tap when Accessibility already allows it; otherwise
        // fall back to a plain system-defined global monitor.
        let sysDefinedMask: CGEventMask = 1 << 14
        if let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                       options: .defaultTap, eventsOfInterest: sysDefinedMask,
                                       callback: OverlayController.systemDefinedTapCallback,
                                       userInfo: Unmanaged.passUnretained(self).toOpaque()) {
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            eventTap = tap
            tapSource = source
        } else if let keys = NSEvent.addGlobalMonitorForEvents(matching: [.systemDefined], handler: { [weak self] e in
            self?.handleSystemDefined(e)
        }) {
            monitors.append(keys)
        }
        let clock = panel.displayLink(target: self, selector: #selector(refresh(_:)))
        clock.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        clock.add(to: .main, forMode: .common)
        link = clock
    }

    func shutdown() {
        link?.invalidate()
        link = nil
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            eventTap = nil
        }
        if let source = tapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            tapSource = nil
        }
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        stopSimulation()
        if hidden {
            CGDisplayShowCursor(0)
            hidden = false
        }
        dotPanel.orderOut(nil)
        panel.orderOut(nil)
    }

    // MARK: Controls

    func toggleUserPaused() { setUserPaused(!userPaused) }

    func setUserPaused(_ paused: Bool) {
        guard userPaused != paused else { return }
        userPaused = paused
        if !paused { lastFsCheck = 0 }
        stopSimulation()
        onState?()
    }

    // MARK: Input

    private func overlayPoint(_ global: CGPoint) -> CGPoint {
        CGPoint(x: global.x - screenFrame.minX, y: screenFrame.maxY - global.y)
    }

    private func handle(_ e: NSEvent) {
        guard !userPaused, !fsPaused, !occluded else { return }
        let global = NSEvent.mouseLocation
        guard screenFrame.contains(global) else { return }
        let p = overlayPoint(global)
        let now = (CACurrentMediaTime() - epoch) * 1000.0
        switch e.type {
        case .leftMouseDown: engine.press(side: 0, x: Double(p.x), y: Double(p.y), nowMs: now)
        case .rightMouseDown: engine.press(side: 1, x: Double(p.x), y: Double(p.y), nowMs: now)
        case .otherMouseDown: engine.press(side: 2, x: Double(p.x), y: Double(p.y), nowMs: now)
        case .scrollWheel:
            engine.scroll(dx: Double(e.scrollingDeltaX), dy: -Double(e.scrollingDeltaY),
                          x: Double(p.x), y: Double(p.y), nowMs: now)
        default: break
        }
    }

    private static let systemDefinedTapCallback: CGEventTapCallBack = { _, _, event, refcon in
        if let refcon, let ns = NSEvent(cgEvent: event) {
            let owner = Unmanaged<OverlayController>.fromOpaque(refcon).takeUnretainedValue()
            owner.handleSystemDefined(ns)
        }
        return Unmanaged.passUnretained(event)
    }

    /// Volume keys arrive as `systemDefined` events: volume up => loud cry, volume down / mute => soft cry.
    fileprivate func handleSystemDefined(_ e: NSEvent) {
        guard !userPaused, !fsPaused, !occluded else { return }
        guard e.type == .systemDefined, e.subtype.rawValue == 8 else { return }
        let data = e.data1
        let keyCode = (data & 0xFFFF0000) >> 16
        let flags = data & 0x0000FFFF
        guard (flags & 0xFF00) == 0x0A00 else { return }  // key-down only
        switch keyCode {
        case 0: engine.meow(loud: true)     // NX_KEYTYPE_SOUND_UP
        case 1, 7: engine.meow(loud: false) // NX_KEYTYPE_SOUND_DOWN / NX_KEYTYPE_MUTE
        default: break
        }
    }

    // MARK: Frame loop

    private func stopSimulation() {
        guard simLive || drawn || dragging else { return }
        simLive = false
        drawn = false
        dragging = false
        engine.reset()
        spriteView.clear()
    }

    @objc private func refresh(_ clock: CADisplayLink) {
        let now = CACurrentMediaTime()
        var dt = now - lastTick
        lastTick = now
        if dt <= 0 || dt > 0.25 { dt = 1.0 / 60.0 }
        dt = min(0.05, max(0.001, dt))

        // System UI such as Control Center's edit mode or Mission Control hides every window
        // owned by other apps, including this cursor-level overlay. While that lasts, the
        // system cursor must stay visible so the user can still interact.
        let onscreen = panel.occlusionState.contains(.visible)
        if occluded {
            if onscreen {
                occluded = false
                coveredSince = nil
            } else {
                stopSimulation()
                updateCursor(now: now, live: false)
                return
            }
        } else if !onscreen {
            let since = coveredSince ?? now
            coveredSince = since
            if now - since >= 0.1 {
                occluded = true
                stopSimulation()
                updateCursor(now: now, live: false)
                return
            }
        } else {
            coveredSince = nil
        }

        // Fullscreen game / video / presentation detection (~4 Hz).
        if now - lastFsCheck >= 0.25 {
            lastFsCheck = now
            let want = config.autoPauseFullscreen && !userPaused && FullscreenDetector.isActive()
            if want != fsPaused {
                fsPaused = want
                stopSimulation()
                onState?()
            }
        }

        guard !userPaused, !fsPaused else {
            stopSimulation()
            updateCursor(now: now, live: false)
            return
        }

        let global = NSEvent.mouseLocation
        let frame = NSScreen.screens.first(where: { $0.frame.contains(global) })?.frame
            ?? NSScreen.main?.frame ?? screenFrame
        if frame != screenFrame {
            screenFrame = frame
            screenScale = Double(NSScreen.screens.first(where: { $0.frame == frame })?.backingScaleFactor ?? 2.0)
            panel.setFrame(frame, display: true)
            spriteView.frame = NSRect(origin: .zero, size: frame.size)
            engine.setBounds(width: Double(frame.width), height: Double(frame.height), scaleFactor: screenScale)
        }

        engine.setConfig(coat: config.coat.rawValue, sizeScale: config.size.scale,
                         reachScale: config.distance.reachScale)
        let p = overlayPoint(global)
        let leftDown = NSEvent.pressedMouseButtons & 1 != 0
        let flags = engine.tick(x: Double(p.x), y: Double(p.y), leftDown: leftDown,
                                nowMs: (now - epoch) * 1000.0, dt: dt)
        simLive = true
        drawn = flags & 1 != 0
        dragging = flags & 2 != 0
        spriteView.apply(cat: engine.catSprite(), yarn: engine.yarnSprite())
        updateCursor(now: now, live: drawn)

        if fpsWindowStart == 0 { fpsWindowStart = now }
        fpsFrames += 1
        fpsWorst = max(fpsWorst, dt * 1000.0)
        if now - fpsWindowStart >= 3.0 {
            fps = Double(fpsFrames) / (now - fpsWindowStart)
            worstMs = fpsWorst
            fpsWindowStart = now
            fpsFrames = 0
            fpsWorst = 0
            onPerf?(fps, worstMs)
        }
    }

    /// Hides the system cursor behind a visible pet (or the laser dot when the pet is
    /// hidden during a yarn drag). Falls back to the real pointer whenever the pet is
    /// paused, the user prefers the system pointer, or the overlay is covered.
    private func updateCursor(now: CFTimeInterval, live: Bool) {
        let keep = config.keepSystemCursor
        let wantHide = live && !keep && supportsHide
        if wantHide {
            if !hidden { hidden = CGDisplayHideCursor(0) == .success }
            if hidden && now >= nextCursorCheck {
                nextCursorCheck = now + 0.008
                if cursorVisible?() == true {
                    CGDisplayShowCursor(0)
                    hidden = CGDisplayHideCursor(0) == .success
                }
            }
        } else if hidden {
            CGDisplayShowCursor(0)
            hidden = false
        }
        let showDot = wantHide && !dragging
        if showDot {
            let global = NSEvent.mouseLocation
            dotPanel.setFrameOrigin(NSPoint(x: global.x - 12, y: global.y - 12))
            if !dotPanel.isVisible { dotPanel.orderFrontRegardless() }
        } else if dotPanel.isVisible {
            dotPanel.orderOut(nil)
        }
    }
}
