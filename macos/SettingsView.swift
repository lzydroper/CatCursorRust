import AppKit
import QuartzCore
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255.0,
                  green: Double((hex >> 8) & 0xFF) / 255.0,
                  blue: Double(hex & 0xFF) / 255.0, opacity: 1)
    }
}

enum DemoAction: String, CaseIterable, Identifiable {
    case paw, yarn, roll, softMeow, loudMeow, purr, spin, sleep, loading
    var id: String { rawValue }
    var label: String {
        switch self {
        case .paw: "拍爪"
        case .yarn: "毛线球"
        case .roll: "翻滚"
        case .softMeow: "轻叫"
        case .loudMeow: "大叫"
        case .purr: "呼噜"
        case .spin: "晕倒"
        case .sleep: "打盹"
        case .loading: "发呆"
        }
    }
}

/// Drives the live showcase stage inside the settings window with a second engine
/// anchored at the stage center.
final class StageController: NSObject {
    static let width = 392.0
    static let height = 166.0
    static let stageX = width * 0.5
    static let stageY = height * 0.68

    private let config = ConfigStore.shared
    private let engine: PetEngine
    private let start = CACurrentMediaTime()
    private var last = CACurrentMediaTime()
    private var link: CADisplayLink?
    private weak var view: SpriteView?
    private var pawCycle = 0

    override init() {
        engine = PetEngine(width: StageController.width, height: StageController.height,
                           scaleFactor: 2.0, coat: config.coat.rawValue,
                           sizeScale: config.size.scale, reachScale: config.distance.reachScale,
                           stage: true)
        super.init()
    }

    func attach(_ v: SpriteView) {
        detach()
        view = v
        last = CACurrentMediaTime()
        let l = v.displayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    func detach() {
        link?.invalidate()
        link = nil
        view = nil
    }

    @objc private func tick(_ clock: CADisplayLink) {
        let now = CACurrentMediaTime()
        var dt = now - last
        last = now
        if dt <= 0 || dt > 0.25 { dt = 1.0 / 60.0 }
        dt = min(0.05, max(0.001, dt))
        engine.setConfig(coat: config.coat.rawValue, sizeScale: config.size.scale,
                         reachScale: config.distance.reachScale)
        engine.tickStage(x: StageController.stageX, y: StageController.stageY,
                         nowMs: (now - start) * 1000.0, dt: dt)
        view?.apply(cat: engine.catSprite(), yarn: engine.yarnSprite())
    }

    private func nowMs() -> Double { (CACurrentMediaTime() - start) * 1000.0 }

    func run(_ action: DemoAction) {
        switch action {
        case .paw:
            let clips = [8, 9, 10]  // pawLeft, pawRight, pawBoth
            engine.clearYarn()
            engine.trigger(clip: clips[pawCycle % 3])
            pawCycle += 1
        case .yarn:
            engine.demoYarn(nowMs: nowMs())
        case .roll:
            engine.clearYarn()
            engine.trigger(clip: 15)  // roll
        case .softMeow:
            engine.meow(loud: false)
        case .loudMeow:
            engine.meow(loud: true)
        case .purr:
            engine.clearYarn()
            engine.trigger(clip: 12)  // purr360
        case .spin:
            engine.clearYarn()
            engine.trigger(clip: 11)  // spinFall
        case .sleep:
            engine.clearYarn()
            engine.trigger(clip: 5)  // lieDown
        case .loading:
            engine.clearYarn()
            engine.trigger(clip: 4)  // loading
        }
    }
}

struct StageView: NSViewRepresentable {
    let stage: StageController

    final class Coordinator {
        let stage: StageController
        init(stage: StageController) { self.stage = stage }
    }

    func makeCoordinator() -> Coordinator { Coordinator(stage: stage) }

    func makeNSView(context: Context) -> SpriteView {
        let v = SpriteView(frame: NSRect(x: 0, y: 0, width: StageController.width, height: StageController.height))
        stage.attach(v)
        return v
    }

    func updateNSView(_ nsView: SpriteView, context: Context) {}

    static func dismantleNSView(_ nsView: SpriteView, coordinator: Coordinator) {
        coordinator.stage.detach()
    }
}

final class SettingsModel: ObservableObject {
    private let config = ConfigStore.shared
    private weak var overlay: OverlayController?
    let stage: StageController

    @Published var coat: PetCoat {
        didSet { if coat != config.coat { config.coat = coat } }
    }
    @Published var size: PetSize {
        didSet { if size != config.size { config.size = size } }
    }
    @Published var distance: FollowDistance {
        didSet { if distance != config.distance { config.distance = distance } }
    }
    @Published var keepSystemCursor: Bool {
        didSet { if keepSystemCursor != config.keepSystemCursor { config.keepSystemCursor = keepSystemCursor } }
    }
    @Published var autoPauseFullscreen: Bool {
        didSet { if autoPauseFullscreen != config.autoPauseFullscreen { config.autoPauseFullscreen = autoPauseFullscreen } }
    }
    @Published var enabled = true
    @Published var launchAtLogin = false
    @Published var loginNote: String?
    @Published var statusText = "运行中"
    @Published var perfText = ""
    @Published var lastDemo: DemoAction?

    init(overlay: OverlayController) {
        self.overlay = overlay
        stage = StageController()
        coat = config.coat
        size = config.size
        distance = config.distance
        keepSystemCursor = config.keepSystemCursor
        autoPauseFullscreen = config.autoPauseFullscreen
        launchAtLogin = LoginItem.isRegistered
        sync()
    }

    func sync() {
        guard let o = overlay else { return }
        let wantEnabled = !o.userPaused
        if enabled != wantEnabled { enabled = wantEnabled }
        let text = o.userPaused ? "已关闭" : (o.isFullscreenPaused ? "全屏暂停" : "运行中")
        if statusText != text { statusText = text }
        let perf = o.fps > 0 ? String(format: "%.0f FPS", o.fps) : ""
        if perfText != perf { perfText = perf }
        let registered = LoginItem.isRegistered
        if launchAtLogin != registered { launchAtLogin = registered }
        loginNote = LoginItem.needsApproval ? "已登记，请在 系统设置 → 通用 → 登录项 中允许" : nil
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            try LoginItem.setEnabled(on)
        } catch {
            loginNote = "设置失败：\(error.localizedDescription)"
            launchAtLogin = LoginItem.isRegistered
            return
        }
        launchAtLogin = LoginItem.isRegistered
        loginNote = LoginItem.needsApproval ? "已登记，请在 系统设置 → 通用 → 登录项 中允许" : nil
    }

    func setEnabled(_ on: Bool) {
        overlay?.setUserPaused(!on)
        sync()
    }

    func perform(_ action: DemoAction) {
        lastDemo = action
        stage.run(action)
    }

    func demoLabel(_ action: DemoAction) -> String {
        switch action {
        case .softMeow: coat.voiceLabels.0
        case .loudMeow: coat.voiceLabels.1
        default: action.label
        }
    }
}

// MARK: - SwiftUI

private let ink = Color(hex: 0x3A2F28)
private let subtext = Color(hex: 0x8C7F72)
private let amber = Color(hex: 0xE9B53A)
private let amberSoft = Color(hex: 0xFDE9B4)
private let cardBorder = Color(hex: 0xEDE5D9)
private let cream = Color(hex: 0xFBF7F1)

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            stageCard
            demoGrid
            petsSection
            pickers
            toggles
        }
        .padding(22)
        .frame(width: 640, height: 786)
        .background(cream)
        .preferredColorScheme(.light)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("猫猫光标").font(.system(size: 23, weight: .heavy, design: .rounded)).foregroundStyle(ink)
                Text("七只桌面小宠物，追着鼠标跑").font(.system(size: 12, design: .rounded)).foregroundStyle(subtext)
            }
            Spacer()
            if !model.perfText.isEmpty {
                Text(model.perfText).font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(subtext)
            }
            statusPill
        }
    }

    private var statusPill: some View {
        let running = model.statusText == "运行中"
        let paused = model.statusText == "全屏暂停"
        let bg: Color = running ? Color(hex: 0xE4F4E6) : (paused ? Color(hex: 0xFDEBD3) : Color(hex: 0xECE8E2))
        let fg: Color = running ? Color(hex: 0x2F8F4E) : (paused ? Color(hex: 0xB86B1B) : subtext)
        return HStack(spacing: 5) {
            Circle().fill(fg).frame(width: 6, height: 6)
            Text(model.statusText).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(fg)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(bg))
    }

    private var stageCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(hex: 0xFBF8F3))
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(cardBorder, lineWidth: 1)
            VStack {
                Spacer()
                Ellipse().fill(Color.black.opacity(0.055)).frame(width: 150, height: 16).padding(.bottom, 22)
            }
            StageView(stage: model.stage).frame(width: StageController.width, height: StageController.height)
        }
        .frame(height: 190)
    }

    private var demoGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
            ForEach(DemoAction.allCases) { action in
                let active = model.lastDemo == action
                Button(action: { model.perform(action) }) {
                    Text(model.demoLabel(action))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(active ? amberSoft : Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(active ? amber : cardBorder, lineWidth: 1))
                        .foregroundStyle(ink)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var petsSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("宠物").font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(subtext)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(PetCoat.allCases) { pet in
                    let selected = model.coat == pet
                    Button(action: { model.coat = pet }) {
                        HStack(spacing: 5) {
                            Text(pet.emoji).font(.system(size: 15))
                            Text(pet.label).font(.system(size: 12, weight: .semibold, design: .rounded)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? amberSoft : Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? amber : cardBorder, lineWidth: 1))
                        .foregroundStyle(ink)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var pickers: some View {
        HStack(spacing: 16) {
            PillPicker(title: "尺寸", labels: PetSize.allCases.map(\.label),
                       selected: PetSize.allCases.firstIndex(of: model.size) ?? 1) { i in
                model.size = PetSize.allCases[i]
            }
            PillPicker(title: "距离", labels: FollowDistance.allCases.map(\.label),
                       selected: FollowDistance.allCases.firstIndex(of: model.distance) ?? 1) { i in
                model.distance = FollowDistance.allCases[i]
            }
            Spacer(minLength: 0)
        }
    }

    private var toggles: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("桌面宠物").font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(subtext)
            toggleRow("启用桌面宠物", "关闭后隐藏桌宠并恢复系统指针",
                      Binding(get: { model.enabled }, set: { model.setEnabled($0) }))
            toggleRow("保留原指针", "不显示红色激光点，小宠物直接追随系统箭头", $model.keepSystemCursor)
            toggleRow("全屏自动暂停", "全屏游戏、视频或演示时自动静默让位", $model.autoPauseFullscreen)
            toggleRow("开机自动启动", model.loginNote ?? "登录 Mac 后自动启动猫猫光标",
                      Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
        }
    }

    private func toggleRow(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(ink)
                Text(detail).font(.system(size: 11, design: .rounded)).foregroundStyle(subtext)
            }
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch).tint(amber)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.75)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
    }
}

struct PillPicker: View {
    let title: String
    let labels: [String]
    let selected: Int
    let onPick: (Int) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(subtext)
            HStack(spacing: 2) {
                ForEach(labels.indices, id: \.self) { i in
                    Button(action: { onPick(i) }) {
                        Text(labels[i])
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(i == selected ? amberSoft : Color.clear))
                            .foregroundStyle(i == selected ? ink : subtext)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(cardBorder, lineWidth: 1))
        }
    }
}
