import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let config = ConfigStore.shared
    private let overlay = OverlayController()
    private var status: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var settingsModel: SettingsModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image =
            NSImage(systemSymbolName: "cat.fill", accessibilityDescription: "猫猫光标")
            ?? NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "猫猫光标")
        status.button?.toolTip = "猫猫光标"
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu

        overlay.onPerf = { [weak self] fps, worst in
            self?.status.button?.toolTip = String(format: "猫猫动画 · fps %.1f 最长帧间隔 (ms) %.1f", fps, worst)
        }
        overlay.onState = { [weak self] in
            self?.settingsModel?.sync()
        }
        overlay.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        overlay.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - Status bar menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, _ key: String = "", _ tag: Int = 0,
                 _ state: Bool = false) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            i.tag = tag
            i.state = state ? .on : .off
            menu.addItem(i)
        }

        add(overlay.userPaused ? "恢复猫猫光标" : "暂停并恢复系统光标", #selector(togglePause))
        if overlay.isFullscreenPaused && !overlay.userPaused {
            let info = NSMenuItem(title: "全屏应用中，已自动暂停", action: nil, keyEquivalent: "")
            info.isEnabled = false
            menu.addItem(info)
        }
        menu.addItem(.separator())

        let petsMenu = NSMenu()
        for pet in PetCoat.allCases {
            let i = NSMenuItem(title: pet.label, action: #selector(pickCoat(_:)), keyEquivalent: "")
            i.target = self
            i.tag = pet.rawValue
            i.state = config.coat == pet ? .on : .off
            petsMenu.addItem(i)
        }
        let petsItem = NSMenuItem(title: "宠物", action: nil, keyEquivalent: "")
        petsItem.submenu = petsMenu
        menu.addItem(petsItem)

        let sizesMenu = NSMenu()
        for size in PetSize.allCases {
            let i = NSMenuItem(title: size.label, action: #selector(pickSize(_:)), keyEquivalent: "")
            i.target = self
            i.tag = size.rawValue
            i.state = config.size == size ? .on : .off
            sizesMenu.addItem(i)
        }
        let sizesItem = NSMenuItem(title: "尺寸", action: nil, keyEquivalent: "")
        sizesItem.submenu = sizesMenu
        menu.addItem(sizesItem)

        let distMenu = NSMenu()
        for dist in FollowDistance.allCases {
            let i = NSMenuItem(title: dist.label, action: #selector(pickDistance(_:)), keyEquivalent: "")
            i.target = self
            i.tag = dist.rawValue
            i.state = config.distance == dist ? .on : .off
            distMenu.addItem(i)
        }
        let distItem = NSMenuItem(title: "距离", action: nil, keyEquivalent: "")
        distItem.submenu = distMenu
        menu.addItem(distItem)

        menu.addItem(.separator())
        add("保留原指针", #selector(toggleKeepSystemCursor), "", 0, config.keepSystemCursor)
        add("全屏自动暂停", #selector(toggleAutoPauseFullscreen), "", 0, config.autoPauseFullscreen)
        add("开机自动启动", #selector(toggleLaunchAtLogin), "", 0, LoginItem.isRegistered)
        menu.addItem(.separator())
        add("打开设置中心…", #selector(openSettings), ",")
        add("退出猫猫光标", #selector(quit), "q")
    }

    @objc private func togglePause() { overlay.toggleUserPaused() }

    @objc private func pickCoat(_ item: NSMenuItem) {
        config.coat = PetCoat(rawValue: item.tag) ?? .black
    }

    @objc private func pickSize(_ item: NSMenuItem) {
        config.size = PetSize(rawValue: item.tag) ?? .medium
    }

    @objc private func pickDistance(_ item: NSMenuItem) {
        config.distance = FollowDistance(rawValue: item.tag) ?? .medium
    }

    @objc private func toggleKeepSystemCursor() { config.keepSystemCursor.toggle() }

    @objc private func toggleAutoPauseFullscreen() { config.autoPauseFullscreen.toggle() }

    @objc private func toggleLaunchAtLogin() {
        do {
            try LoginItem.setEnabled(!LoginItem.isRegistered)
        } catch {
            NSLog("CatCursor: login item failed: %@", error.localizedDescription)
            let alert = NSAlert()
            alert.messageText = "无法设置开机自动启动"
            alert.informativeText = error.localizedDescription
                + "\n可在「系统设置 → 通用 → 登录项」中手动添加猫猫光标。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn { LoginItem.openSystemSettings() }
        }
        settingsModel?.sync()
    }

    @objc private func openSettings() { showSettings() }

    @objc private func quit() { NSApp.terminate(nil) }

    func showSettings() {
        if settingsWindow == nil {
            let model = SettingsModel(overlay: overlay)
            settingsModel = model
            let hosting = NSHostingView(rootView: SettingsView(model: model))
            let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 786),
                               styleMask: [.titled, .closable, .miniaturizable],
                               backing: .buffered, defer: false)
            win.title = "猫猫光标"
            win.isReleasedWhenClosed = false
            win.titlebarAppearsTransparent = true
            win.backgroundColor = NSColor(srgbRed: 0.984, green: 0.969, blue: 0.941, alpha: 1)
            win.isMovableByWindowBackground = true
            win.contentView = hosting
            win.setContentSize(NSSize(width: 640, height: 786))
            win.center()
            settingsWindow = win
        }
        settingsModel?.sync()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
