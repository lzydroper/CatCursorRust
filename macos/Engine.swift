import Foundation
import CoreGraphics
import QuartzCore
import ServiceManagement

// MARK: - Clock

enum EngineClock {
    static let boot = CACurrentMediaTime()
    @inline(__always) static func nowMs() -> Double { (CACurrentMediaTime() - boot) * 1000.0 }
}

// MARK: - Models

enum PetCoat: Int, CaseIterable, Identifiable {
    case black, orange, dog, pug, dachshund, hamster, rabbit
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .black: "黑猫"
        case .orange: "橘猫"
        case .dog: "小棕狗"
        case .pug: "巴哥犬"
        case .dachshund: "腊肠犬"
        case .hamster: "小仓鼠"
        case .rabbit: "小灰兔"
        }
    }
    /// (轻声, 大声) bubble captions shown by the renderer.
    var voiceLabels: (String, String) {
        switch self {
        case .black, .orange: ("轻喵", "大声喵！")
        case .dog, .dachshund: ("轻汪", "大声汪！")
        case .pug: ("轻吠", "大声吠！")
        case .hamster: ("轻吱", "大声吱！")
        case .rabbit: ("轻跺", "大声跺！")
        }
    }
    var emoji: String {
        switch self {
        case .black: "🐈‍⬛"
        case .orange: "🐈"
        case .dog: "🐕"
        case .pug: "🐶"
        case .dachshund: "🌭"
        case .hamster: "🐹"
        case .rabbit: "🐇"
        }
    }
}

enum PetSize: Int, CaseIterable, Identifiable {
    case small = 55, medium = 78, large = 116
    var id: Int { rawValue }
    var scale: Double { Double(rawValue) / 100.0 }
    var label: String {
        switch self {
        case .small: "小"
        case .medium: "中"
        case .large: "大"
        }
    }
}

enum FollowDistance: Int, CaseIterable, Identifiable {
    case close, medium, far
    var id: Int { rawValue }
    var reachScale: Double {
        switch self {
        case .close: 1.0
        case .medium: 1.6
        case .far: 2.2
        }
    }
    var label: String {
        switch self {
        case .close: "紧贴"
        case .medium: "适中"
        case .far: "较远"
        }
    }
}

// MARK: - Preferences (UserDefaults)

final class ConfigStore {
    static let shared = ConfigStore()
    private let d = UserDefaults.standard

    var coat: PetCoat {
        get { PetCoat(rawValue: d.integer(forKey: "coat")) ?? .black }
        set { d.set(newValue.rawValue, forKey: "coat") }
    }
    var size: PetSize {
        get { PetSize(rawValue: d.object(forKey: "size") as? Int ?? 78) ?? .medium }
        set { d.set(newValue.rawValue, forKey: "size") }
    }
    var distance: FollowDistance {
        get { FollowDistance(rawValue: d.object(forKey: "distance") as? Int ?? 1) ?? .medium }
        set { d.set(newValue.rawValue, forKey: "distance") }
    }
    var keepSystemCursor: Bool {
        get { d.object(forKey: "keepSystemCursor") as? Bool ?? false }
        set { d.set(newValue, forKey: "keepSystemCursor") }
    }
    var autoPauseFullscreen: Bool {
        get { d.object(forKey: "autoPauseFullscreen") as? Bool ?? true }
        set { d.set(newValue, forKey: "autoPauseFullscreen") }
    }
}

// MARK: - Launch at login (SMAppService)

enum LoginItem {
    /// Registered with the system as a login item (may still need user approval).
    static var isRegistered: Bool {
        let s = SMAppService.mainApp.status
        return s == .enabled || s == .requiresApproval
    }

    /// Registered but waiting for the user to allow it in System Settings → Login Items.
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static var statusText: String {
        switch SMAppService.mainApp.status {
        case .enabled: "已开启"
        case .requiresApproval: "待系统允许"
        case .notFound: "不可用"
        case .notRegistered: "已关闭"
        @unknown default: "未知"
        }
    }

    static func setEnabled(_ on: Bool) throws {
        if on {
            if !isRegistered { try SMAppService.mainApp.register() }
        } else {
            if SMAppService.mainApp.status != .notRegistered { try SMAppService.mainApp.unregister() }
        }
    }

    static func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

// MARK: - Engine wrapper

struct PetSprite {
    let image: CGImage
    let rect: CGRect
}

final class PetEngine {
    private let raw: OpaquePointer

    init(width: Double, height: Double, scaleFactor: Double, coat: Int, sizeScale: Double,
         reachScale: Double, stage: Bool) {
        raw = cc_engine_new(width, height, scaleFactor, UInt32(coat), sizeScale, reachScale,
                            stage ? 1 : 0)
    }

    deinit { cc_engine_free(raw) }

    func setBounds(width: Double, height: Double, scaleFactor: Double) {
        cc_engine_set_bounds(raw, width, height, scaleFactor)
    }

    func setConfig(coat: Int, sizeScale: Double, reachScale: Double) {
        cc_engine_set_config(raw, UInt32(coat), sizeScale, reachScale)
    }

    func reset() { cc_engine_reset(raw) }

    func press(side: Int, x: Double, y: Double, nowMs: Double) {
        cc_engine_press(raw, UInt32(side), x, y, nowMs)
    }

    func scroll(dx: Double, dy: Double, x: Double, y: Double, nowMs: Double) {
        cc_engine_scroll(raw, dx, dy, x, y, nowMs)
    }

    func meow(loud: Bool) { cc_engine_meow(raw, loud ? 1 : 0) }

    /// `clip` indexes ClipId::ALL; see macos/catcursor.h.
    func trigger(clip: Int) { cc_engine_trigger(raw, UInt32(clip)) }

    func clearYarn() { cc_engine_clear_yarn(raw) }
    func demoYarn(nowMs: Double) { cc_engine_demo_yarn(raw, nowMs) }

    @discardableResult
    func tick(x: Double, y: Double, leftDown: Bool, nowMs: Double, dt: Double) -> UInt32 {
        cc_engine_tick(raw, x, y, leftDown ? 1 : 0, nowMs, dt)
    }

    @discardableResult
    func tickStage(x: Double, y: Double, nowMs: Double, dt: Double) -> UInt32 {
        cc_engine_tick_stage(raw, x, y, nowMs, dt)
    }

    var flags: UInt32 { cc_engine_flags(raw) }
    var drawn: Bool { flags & 1 != 0 }
    var dragging: Bool { flags & 2 != 0 }

    func catSprite() -> PetSprite? { sprite(cc_engine_cat_sprite) }
    func yarnSprite() -> PetSprite? { sprite(cc_engine_yarn_sprite) }

    private func sprite(
        _ fetch: (OpaquePointer, UnsafeMutablePointer<Double>?, UnsafeMutablePointer<UInt32>?,
                  UnsafeMutablePointer<UInt32>?) -> UnsafePointer<UInt8>?
    ) -> PetSprite? {
        var rect = [Double](repeating: 0, count: 4)
        var w: UInt32 = 0
        var h: UInt32 = 0
        guard let ptr = fetch(raw, &rect, &w, &h), w > 0, h > 0 else { return nil }
        let data = Data(bytes: ptr, count: Int(w) * Int(h) * 4)
        guard
            let provider = CGDataProvider(data: data as CFData),
            let image = CGImage(
                width: Int(w), height: Int(h), bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: Int(w) * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true,
                intent: .defaultIntent)
        else { return nil }
        return PetSprite(image: image, rect: CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3]))
    }
}
