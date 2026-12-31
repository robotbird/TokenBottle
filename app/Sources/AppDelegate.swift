import AppKit
import Metal

// MARK: - 入口：默认 GUI；--snapshot / --bench / --detect 为命令行无窗口模式
@main
enum Entry {
    static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)   // 重定向到文件时也逐行刷出，便于无头测试
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot") { Snapshot.run(Array(args.dropFirst(i + 1))); return }
        if let i = args.firstIndex(of: "--bench")    { Bench.run(Array(args.dropFirst(i + 1))); return }
        if let i = args.firstIndex(of: "--detect")   { cliDetect(Array(args.dropFirst(i + 1))); return }
        if let i = args.firstIndex(of: "--verify")   { cliVerify(args.dropFirst(i + 1).first ?? ProviderCatalog.zhipu.id); return }
        if args.contains("--keystore-test") { cliKeyStoreTest(); return }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    /// --verify <providerID>：用解析链里的 Key 跑一次「验证并保存」的验证部分（不写文件），打印结果文案
    static func cliVerify(_ id: String) {
        guard let def = ProviderCatalog.def(id) else { print("[verify] 未知厂商：\(id)"); exit(1) }
        guard let r = KeyStore.shared.resolve(for: def) else { print("[verify] \(id): 未配置 Key"); exit(2) }
        let site = SettingsStore.shared.site(for: def.id)
        print("[verify] \(id) · 来源 \(r.source) · 站点 \(site ?? def.defaultSite) · UA \(SettingsStore.shared.userAgent(for: def) ?? "默认")")
        KeyVerifier.verify(def: def, key: r.key, site: site, userAgent: SettingsStore.shared.userAgent(for: def)) { out in
            print("[verify] →", out.summary)
            exit(0)
        }
        RunLoop.main.run()
    }

    /// --keystore-test：Key 文件写入 / 读取 / 权限 / 删除 往返（用假 Key，结束后删除）
    static func cliKeyStoreTest() {
        let id = ProviderCatalog.kimi.id
        let ks = KeyStore.shared
        do {
            try ks.set("sk-test-dummy-1234", for: id)
            let url = ks.fileURL(for: id)
            let perms = (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? 0
            let dirPerms = (try? FileManager.default.attributesOfItem(atPath: url.deletingLastPathComponent().path)[.posixPermissions] as? Int) ?? 0
            let read = ks.stored(for: id) ?? "nil"
            print("[keystore] 写入 \(url.lastPathComponent) → 读回 \(read) · 文件权限 0o\(String(perms, radix: 16)) · 目录 0o\(String(dirPerms, radix: 16))")
            ks.delete(for: id)
            print("[keystore] 删除后 stored=\(ks.stored(for: id) ?? "nil") · 存在=\(FileManager.default.fileExists(atPath: url.path))")
        } catch { print("[keystore] 失败：\(error)"); exit(1) }
        exit(0)
    }

    /// --detect：无窗口跑一次环境检测（两层）并打印 JSON；便于脚本 / CI 与无头验证
    static func cliDetect(_ args: [String]) {
        let verbose = args.contains("--verbose")
        L10n.update(preference: SettingsStore.shared.language)
        SourceDetector.detect { r in
            let out: [String: Any] = [
                "took_ms": Int(r.took * 1000),
                "logSources": r.logSources.map { ["id": $0.id, "state": "\($0.state)", "recentFiles": $0.recentFiles, "baseURLHost": $0.baseURLHost ?? NSNull()] as [String: Any] },
                "vendors": r.vendors.map { ["id": $0.providerID, "state": "\($0.state)", "recentTokens": $0.recentTokens, "keySource": $0.keySource ?? NSNull()] as [String: Any] },
                "prechecked": r.precheckedProviderIDs,
                "anyInstalled": r.anyInstalled,
            ]
            if let d = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
                print(String(data: d, encoding: .utf8)!)
            }
            if verbose {
                for def in ProviderCatalog.all {
                    let r = KeyStore.shared.resolve(for: def)
                    print("[key] \(def.id): \(r.map { "✓ \($0.source) (\($0.key.count) chars)" } ?? "✗ 未配置")")
                }
                print("[route] glm-4.7 → \(ProviderCatalog.route(UsageEvent(kind: .claudeCode, model: "glm-4.7", tokens: 1, time: Date())) ?? "nil")")
                print("[route] deepseek-reasoner → \(ProviderCatalog.route(UsageEvent(kind: .claudeCode, model: "deepseek-reasoner", tokens: 1, time: Date())) ?? "nil")")
                print("[route] gpt-5 (codex) → \(ProviderCatalog.route(UsageEvent(kind: .codex, model: "gpt-5", tokens: 1, time: Date())) ?? "nil")")
                print("[route] kimi-k2 (pi, kimi) → \(ProviderCatalog.route(UsageEvent(kind: .piAgent, model: "kimi-k2", tokens: 1, time: Date(), provider: "kimi")) ?? "nil")")
                print("[route] claude-opus-4 (claudeCode) → \(ProviderCatalog.route(UsageEvent(kind: .claudeCode, model: "claude-opus-4", tokens: 1, time: Date())) ?? "nil")")
                let claude = try! AnthropicOAuthQuota.parse(#"{"five_hour":{"utilization":4.0,"resets_at":"2026-04-16T17:45:00Z"},"seven_day":{"utilization":31.0,"resets_at":"2026-04-20T09:00:00Z"}}"#.data(using: .utf8)!)
                print("[claude parse] 5h \(claude.primary.map { "\($0.usedPercent)%" } ?? "nil") · week \(claude.weekly.map { "\($0.usedPercent)" } ?? "nil") · reset \(claude.primary?.resetsAt.map { "\($0)" } ?? "nil")")
                let claudeNull = try! AnthropicOAuthQuota.parse(#"{"five_hour":null,"seven_day":{"utilization":12}}"#.data(using: .utf8)!)
                print("[claude parse] null five_hour → 5h \(claudeNull.primary == nil ? "nil" : "x") · week \(claudeNull.weekly.map { "\($0.usedPercent)%" } ?? "nil")")
                let cred = OAuthCredentials.parse(json: #"{"claudeAiOauth":{"accessToken":"sk-ant-oat01-test","refreshToken":"r","expiresAt":4102444800000,"subscriptionType":"max"}}"#.data(using: .utf8)!, source: "fixture")
                print("[claude creds] token \(cred?.token.prefix(14) ?? "nil")… · plan \(cred?.subscriptionType ?? "nil") · expires \(cred?.expiresAt.map { "\($0)" } ?? "nil")")
                print("[claude creds] 本机 Keychain / 文件存在：\(OAuthCredentials.exists(service: "Claude Code-credentials", file: NSHomeDirectory() + "/.claude/.credentials.json"))")
                let kimi = try! KimiCodingQuota.parse(#"{"user":{"membership":{"level":"LEVEL_INTERMEDIATE"}},"usage":{"limit":"100","used":"47","remaining":"53","resetTime":"2026-08-05T14:27:53Z"},"limits":[{"window":{"duration":300,"timeUnit":"TIME_UNIT_MINUTE"},"detail":{"limit":"100","used":"5","remaining":"95","resetTime":"2026-08-04T20:27:53Z"}}],"authentication":{"scope":"FEATURE_CODING"}}"#.data(using: .utf8)!)
                print("[kimi parse] old shape → 5h \(kimi.primary.map { "\($0.usedPercent)%" } ?? "nil") · week \(kimi.weekly.map { "\($0.usedPercent)%" } ?? "nil") · plan \(kimi.planName ?? "nil")")
                let kimiNew = try! KimiCodingQuota.parse(#"{"usages":{"limit_5h":{"used_ratio":0.12,"reset_time":"2026-08-04T20:27:53Z"},"limit_7d":{"used_ratio":40,"reset_time":1798614132}}}"#.data(using: .utf8)!)
                print("[kimi parse] new shape → 5h \(kimiNew.primary.map { "\($0.usedPercent)%" } ?? "nil") · week \(kimiNew.weekly.map { "\($0.usedPercent)%" } ?? "nil")")
            }
            exit(0)
        }
        RunLoop.main.run()
    }
}

// MARK: - 调色板（对应 PRD 附录 A；C 键循环切换，用于测试观感）
func rgb(_ r: Int, _ g: Int, _ b: Int, alpha: Float = 0.88) -> SIMD4<Float> {
    SIMD4<Float>(Float(r) / 255, Float(g) / 255, Float(b) / 255, alpha)
}
let palettes: [(name: String, rgba: SIMD4<Float>)] = [
    ("GLM 青蓝",    rgb(30, 155, 215)),
    ("威士忌",      rgb(199, 128, 42)),
    ("红酒",        rgb(123, 30, 58)),
    ("啤酒",        rgb(242, 193, 78)),
    ("Opus 靛紫",   rgb(91, 75, 138)),
    ("Sonnet 珊瑚", rgb(217, 119, 87)),
]

// MARK: - 数字格式化（信息区用）
func fmtTokens(_ t: Float) -> String {
    if t >= 1_000_000 { return String(format: "%.1fM", t / 1_000_000) }
    if t >= 1_000 { return String(format: "%.0fK", t / 1_000) }
    return String(format: "%.0f", t)
}
func fmtCountdown(_ s: TimeInterval) -> String {
    let total = Int(s)
    let h = total / 3600, m = (total % 3600) / 60, sec = total % 60
    if h > 0 { return "\(h)h\(String(format: "%02d", m))m" }
    if m > 0 { return "\(m)m\(String(format: "%02d", sec))s" }
    return "\(sec)s"
}

// MARK: - App 委托：容器按 SettingsStore.containers 动态创建；数据由 DataHub 驱动
final class AppDelegate: NSObject, NSApplicationDelegate {
    var panels: [UUID: LiquidPanel] = [:]       // containerID → 面板
    let hub = DataHub()
    let settings = SettingsStore.shared
    let ui = UIState()
    private var onboardingWindow: OnboardingWindow?
    private var settingsWindow: SettingsWindow?
    private var hudTimer: Timer?
    private var tickTimer: Timer?
    private var colorOverride: Int? = nil
    private var demo = false
    private var demoTimer: Timer?

    var panelList: [LiquidPanel] { settings.sortedContainers.compactMap { panels[$0.id] } }
    private func forEach(_ body: (LiquidPanel) -> Void) { panelList.forEach(body) }
    func channel(for p: LiquidPanel) -> DataHub.Channel? { hub.channels[p.providerID] }

    func applicationDidFinishLaunching(_ notification: Notification) {
        L10n.update(preference: settings.language)
        hub.onRefreshed = { [weak self] _ in self?.updateHUDs() }
        hub.onDropped = { e, pid in
            guard DataHub.logEvents else { return }
            print("[event] \(e.kindName) \(e.model) \(e.tokens) tok → \(pid ?? "无匹配厂商")（已丢弃）")
        }
        applyContainers()
        hub.start()
        applyDisplaySettings()
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged(_:)), name: SettingsStore.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyStoreChanged(_:)), name: KeyStore.changed, object: nil)

        hudTimer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.updateHUDs() }
        RunLoop.main.add(hudTimer!, forMode: .common)
        tickTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.ui.tick += 1 }   // 设置页状态卡心跳
        RunLoop.main.add(tickTimer!, forMode: .common)

        if !settings.onboardingCompleted {
            showOnboarding()
        } else if settings.containers.isEmpty {
            detectThen { [weak self] r in self?.precheck(r) }
        }
        // 测试钩子（正常使用不受影响）：TB_OPEN=settings 启动即开设置；TB_AUTO_FINISH=skip|done 2 s 后自动结束引导
        let env = ProcessInfo.processInfo.environment
        if env["TB_OPEN"] == "settings" { showSettings() }
        if let f = env["TB_AUTO_FINISH"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.finishOnboarding(f != "skip")
                self?.onboardingWindow?.close()
                if env["TB_OPEN"] == "settings" { self?.showSettings() }
            }
        }
        for p in panelList { print("[panel] \(p.def.displayName) key=\(hub.channels[p.providerID]?.keySource ?? "未配置")") }
        if ProcessInfo.processInfo.environment["TB_DEMO"] != nil { toggleDemo() }   // 无头测试：自动演示
    }

    // MARK: 容器 → 面板（增删 / 形状 / 显隐 / 位置）
    func applyContainers() {
        let want = settings.sortedContainers
        let tier = BottleSize(rawValue: settings.sizeTier) ?? .medium
        for (id, p) in panels where !want.contains(where: { $0.id == id }) {
            p.hideUsage(); p.orderOut(nil); p.close()
            panels.removeValue(forKey: id)
        }
        for (i, c) in want.enumerated() {
            if let p = panels[c.id] {
                if p.renderer.shape != c.shape { p.setShape(c.shape, tier: tier) }
                setVisible(c.visible, p)
                continue
            }
            let p: LiquidPanel
            do { p = try LiquidPanel(containerID: c.id, providerID: c.providerID, tier: tier) } catch { NSAlert(error: error).runModal(); continue }
            wire(p)
            panels[c.id] = p
            if let pt = settings.panelPosition(c.id), let s = Self.screen(matching: pt) {
                p.place(at: NSPoint(x: pt.x, y: pt.y), on: s)
            } else {
                let slot = defaultSlot(i, size: p.frame.size)
                p.place(at: slot.origin, on: slot.screen)
            }
            p.renderer.maxFPS = p.screen?.maximumFramesPerSecond ?? 60
            setVisible(c.visible, p)
        }
        hub.syncContainers(want.map(\.providerID), pollNow: false)
        for c in want { if let p = panels[c.id], let ch = hub.channels[c.providerID] { ch.sim = p.sim } }
        hub.pollNew()            // sim 已绑定，首次快照能立刻定锚
        updateHUDs()
    }

    private func wire(_ p: LiquidPanel) {
        p.onKey = { [weak self] ev, panel in self?.handle(ev, panel: panel) }
        p.onSizeChange = { [weak self] t in self?.settings.sizeTier = t.rawValue }      // 走设置：记忆 + 广播
        p.onRemove = { [weak self] id in self?.removeContainer(id) }
        p.onSettings = { [weak self] in self?.showSettings() }
        p.onOnboarding = { [weak self] in self?.showOnboarding() }
        p.onMoved = { [weak self] panel in self?.savePosition(panel) }
    }

    private func setVisible(_ v: Bool, _ p: LiquidPanel) {
        if v { p.orderFrontRegardless() } else { p.hideUsage(); p.orderOut(nil) }
    }

    /// 默认槽位：主屏左侧 48 pt 起并排，垂直居中，间距 24 pt
    private func defaultSlot(_ i: Int, size: NSSize) -> (origin: NSPoint, screen: NSScreen) {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        let x = min(vf.minX + 48 + CGFloat(i) * (size.width + 24), max(vf.minX, vf.maxX - size.width))
        let y = vf.midY - size.height / 2
        return (NSPoint(x: x, y: y), screen)
    }

    static func screen(matching pt: CodablePoint) -> NSScreen? {
        NSScreen.screens.first {
            abs($0.frame.minX - pt.sx) < 2 && abs($0.frame.minY - pt.sy) < 2 && abs($0.frame.width - pt.sw) < 2 && abs($0.frame.height - pt.sh) < 2
        }
    }

    private func savePosition(_ p: LiquidPanel) {
        guard let s = p.screen else { return }
        settings.setPanelPosition(p.containerID, CodablePoint(x: p.frame.minX, y: p.frame.minY, sx: s.frame.minX, sy: s.frame.minY, sw: s.frame.width, sh: s.frame.height))
    }

    func removeContainer(_ id: UUID) {
        guard settings.containers.count > 1 else { return }   // 至少保留一支
        settings.removeContainer(id)
    }

    private func resetPositions() {
        settings.panelPositions = [:]
        for (i, p) in panelList.enumerated() { let slot = defaultSlot(i, size: p.frame.size); p.place(at: slot.origin, on: slot.screen) }
    }

    private func setSize(_ tier: BottleSize) { for p in panelList { p.setSize(tier) } }

    private func applyDisplaySettings() {
        forEach {
            $0.hudVisible = settings.hudOnHover
            $0.sim.logoVisible = settings.logoVisible
            $0.sharingType = settings.hideFromScreenCapture ? .none : .readOnly
        }
    }

    // MARK: 设置变更（SwiftUI 侧改动 → AppKit 侧应用）
    @objc private func settingsChanged(_ n: Notification) {
        let key = n.userInfo?["key"] as? String ?? ""
        switch key {
        case SettingsKey.containers: applyContainers()
        case SettingsKey.sizeTier: setSize(BottleSize(rawValue: settings.sizeTier) ?? .medium)
        case SettingsKey.hudOnHover: forEach { $0.hudVisible = settings.hudOnHover }
        case SettingsKey.logoVisible: forEach { $0.sim.logoVisible = settings.logoVisible }
        case SettingsKey.hideFromScreenCapture: forEach { $0.sharingType = settings.hideFromScreenCapture ? .none : .readOnly }
        case SettingsKey.siteByProvider, SettingsKey.pollByProvider, SettingsKey.autoReadKeyFromOtherTools, SettingsKey.uaOverrideByProvider:
            hub.reconfigure(nil)
            if key == SettingsKey.autoReadKeyFromOtherTools { ui.detect() }
        case SettingsKey.oauthGranted:
            hub.reconfigure(nil)   // 授权 / 撤销后重建 OAuth 额度源并立即拉一次
        case SettingsKey.language:
            L10n.update(preference: settings.language)
            updateHUDs()             // SwiftUI 面板因绑定自动重绘；HUD / 右键菜单下次刷新即换语言
            ui.detect()              // 重新生成来源标签
        case SettingsKey.localSources: hub.logs.applySources(settings.localSources)
        default: break   // panelPositions 等：状态，不需动作
        }
    }

    @objc private func keyStoreChanged(_ n: Notification) {
        hub.reconfigure(n.userInfo?["providerID"] as? String)
        ui.detect()   // 来源标签变了
    }

    // MARK: 引导
    func showOnboarding() {
        if onboardingWindow == nil {
            onboardingWindow = OnboardingWindow(settings: settings, ui: ui, hub: hub) { [weak self] skipped in self?.finishOnboarding(skipped) }
        }
        onboardingWindow?.show(startStep: startStep)
        if ui.report == nil { detectThen { [weak self] r in self?.precheck(r) } }
    }

    /// 测试钩子：TB_START_STEP=2|3 直接从某一步开始（仅影响引导窗口的初始步）
    private var startStep: Int { Int(ProcessInfo.processInfo.environment["TB_START_STEP"] ?? "") ?? 1 }

    private func detectThen(_ body: @escaping (DetectionReport) -> Void) {
        ui.detecting = true
        SourceDetector.detect { [weak self] r in
            self?.ui.report = r
            self?.ui.detecting = false
            body(r)
        }
    }

    /// 首次启动且还没有容器：按检测结果预勾选（已在用的厂商各一支）；一个都没有则等跳过时给默认
    private func precheck(_ r: DetectionReport) {
        guard settings.containers.isEmpty, !settings.onboardingCompleted else { return }
        for pid in r.precheckedProviderIDs { _ = settings.addContainer(for: pid) }   // applyContainers → pollNew 会立即拉一次
    }

    private func finishOnboarding(_ skipped: Bool) {
        settings.ensureDefaultContainers()
        settings.onboardingCompleted = true
        applyContainers()
        for p in panelList { p.orderFrontRegardless(); p.celebrate() }
        hub.reconfigure(nil)
    }

    // MARK: 设置窗口
    func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindow(settings: settings, ui: ui, hub: hub, actions: .init(
                removeContainer: { [weak self] id in self?.removeContainer(id) },
                resetPositions: { [weak self] in self?.resetPositions() },
                reopenOnboarding: { [weak self] in self?.settingsWindow?.close(); self?.showOnboarding() },
                resetAll: { [weak self] in self?.resetAll() }))
        }
        settingsWindow?.show()
        if ui.report == nil { ui.detect() }
    }

    private func resetAll() {
        settingsWindow?.close()
        settings.resetAll()      // 逐项广播：容器清空 → 面板释放
        ui.report = nil
        showOnboarding()         // 重新检测 → 预勾选
    }

    // MARK: 快捷键
    private func handle(_ event: NSEvent, panel: LiquidPanel) {
        guard let chars = event.charactersIgnoringModifiers, let key = chars.first else { return }
        if event.modifierFlags.contains(.command) {
            switch key {
            case "r": reloadShaders(panel)
            case "g": hub.reconfigure(nil)                // 立即刷新全部
            case "d": forEach { $0.devStatsVisible.toggle() }   // 开发统计，默认隐藏
            case "1": settings.sizeTier = BottleSize.small.rawValue
            case "2": settings.sizeTier = BottleSize.medium.rawValue
            case "3": settings.sizeTier = BottleSize.large.rawValue
            case ",": showSettings()
            case "q": NSApp.terminate(nil)
            default: break
            }
            return
        }
        // 正常使用不响应单字母调试键，避免输入时误隐藏液体或改变额度。
        guard ProcessInfo.processInfo.environment["TB_DEBUG_KEYS"] == "1" else { return }
        switch key {
        case " ": forEach { $0.sim.consume(Float.random(in: 0.02...0.06)) }     // 模拟排放（测试动画）
        case "b": forEach { $0.sim.consume(Float.random(in: 0.12...0.2)) }
        case "r": forEach { $0.sim.refill() }
        case "d": toggleDemo()
        case "1": if panelList.count > 0 { toggleVisible(panelList[0]) }
        case "2": if panelList.count > 1 { toggleVisible(panelList[1]) }
        case "3": forEach { $0.orderFrontRegardless() }
        case "f": forEach { $0.renderer.frameCap = nextCap(after: $0.renderer.frameCap) }
        case "i": settings.hudOnHover.toggle()
        case "c":
            colorOverride = ((colorOverride ?? -1) + 1) % palettes.count
            if colorOverride == palettes.count - 1 { colorOverride = nil }      // 转一圈回到真实配色
            forEach { $0.renderer.color = colorOverride.map { palettes[$0].rgba } ?? $0.def.color }
        case "[": forEach { $0.sim.sloshGain *= 0.8 }
        case "]": forEach { $0.sim.sloshGain *= 1.25 }
        case "g": forEach { $0.renderer.flags ^= ShaderSupport.flagGlass }
        case "l": forEach { $0.renderer.flags ^= ShaderSupport.flagLiquid }
        case "t": forEach { $0.renderer.flags ^= ShaderSupport.flagTicks }
        case "s": forEach { $0.renderer.flags ^= ShaderSupport.flagShadow }
        case "p": settings.hideFromScreenCapture.toggle()
        case "o": settings.logoVisible.toggle()
        default: break
        }
    }

    private func toggleVisible(_ p: LiquidPanel) {
        settings.updateContainer(p.containerID) { $0.visible.toggle() }
    }

    private func nextCap(after cap: Int) -> Int {
        switch cap {
        case -1: return 30
        case 30: return 60
        case 60: return 120
        default: return -1
        }
    }

    func reloadShaders(_ panel: LiquidPanel) {
        for p in panelList {
            let ok = p.renderer.reloadShader()
            if !ok {
                p.hud.stringValue = L10n.t("着色器编译失败（保留旧版本）：\n", en: "Shader compile failed (keeping previous):\n") + (p.renderer.lastShaderError ?? "") + "\n" + L10n.t("⌘R 重试", en: "⌘R to retry")
            }
        }
    }

    private func toggleDemo() {
        demo.toggle()
        if demo {
            demoTimer = Timer(timeInterval: 0.7, repeats: true) { [weak self] _ in
                guard let self else { return }
                for p in self.panelList {
                    if Bool.random() { p.sim.consume(Float.random(in: 0.005...0.04)) }
                    if Int.random(in: 0..<12) == 0 { p.sim.consume(Float.random(in: 0.06...0.12)) }
                    if p.sim.targetLevel < 0.05 { p.sim.refill() }
                }
            }
            RunLoop.main.add(demoTimer!, forMode: .common)
        } else {
            demoTimer?.invalidate(); demoTimer = nil
        }
    }

    // MARK: 信息区（产品态：厂商 + 用量）
    private func updateHUDs() {
        for p in panelList {
            updateInfo(p)
            if p.devStatsVisible { updateDevStats(p) }
        }
        if AppDelegate.logStats { logStats() }
    }

    private func updateInfo(_ p: LiquidPanel) {
        let ch = channel(for: p)
        let s = p.sim
        let r = p.renderer
        let pct = Int((s.level * 100).rounded())
        let live = ch?.isLive ?? false
        let waiting = live && ch?.primary == nil           // 刚重置，等下一份快照
        let cd = ch?.primary?.resetsAt.map { $0.timeIntervalSinceNow } ?? s.resetCountdown
        let offline = ch?.lastError != nil

        // 颜色：液体色提亮，保证深色液也能读
        let c = r.color
        func lift(_ v: Float) -> CGFloat { CGFloat(min(1, v + (1 - v) * 0.35 + 0.08)) }
        let tint = NSColor(calibratedRed: lift(c.x), green: lift(c.y), blue: lift(c.z), alpha: 1)

        let para = NSMutableParagraphStyle(); para.lineSpacing = 1.5
        let mono = NSFont.monospacedSystemFont(ofSize: 9, weight: .regular)
        let bold = NSFont.monospacedSystemFont(ofSize: 9, weight: .semibold)
        let head: [NSAttributedString.Key: Any] = [.font: bold, .foregroundColor: tint, .paragraphStyle: para]
        let body: [NSAttributedString.Key: Any] = [.font: mono, .foregroundColor: NSColor.white.withAlphaComponent(0.92), .paragraphStyle: para]
        let dim: [NSAttributedString.Key: Any] = [.font: mono, .foregroundColor: NSColor.white.withAlphaComponent(0.5), .paragraphStyle: para]
        let warn: [NSAttributedString.Key: Any] = [.font: mono, .foregroundColor: NSColor.systemOrange.withAlphaComponent(0.9), .paragraphStyle: para]

        let text = NSMutableAttributedString()
        text.append(NSAttributedString(string: ch?.displayName ?? p.def.displayName, attributes: head))
        if offline { text.append(NSAttributedString(string: " · " + L10n.t("离线", en: "Offline"), attributes: warn)) }
        else if !live {
            if ch?.needsKey == true && ch?.isConfigured == false { text.append(NSAttributedString(string: " · " + (ch?.def.key.isOAuth == true ? L10n.t("需授权 · 右键设置", en: "Needs access · right-click → Settings") : L10n.t("需要 Key · 右键设置", en: "Key needed · right-click → Settings")), attributes: dim)) }
            else { text.append(NSAttributedString(string: " · " + L10n.t("模拟", en: "Demo"), attributes: dim)) }
        }
        else if demo { text.append(NSAttributedString(string: " · ● " + L10n.t("演示", en: "demo"), attributes: dim)) }
        text.append(NSAttributedString(string: "\n" + L10n.t("剩余 \(pct)%", en: "\(pct)% left"), attributes: body))
        text.append(NSAttributedString(string: waiting ? " · " + L10n.t("重置 —", en: "reset —") : " · " + L10n.t("重置 \(fmtCountdown(cd))", en: "resets in \(fmtCountdown(cd))"), attributes: dim))
        text.append(NSAttributedString(string: "\n", attributes: body))
        if let w = ch?.plan?.weekly { text.append(NSAttributedString(string: L10n.t("周剩余 \(Int(max(0, min(100, 100 - w.usedPercent)).rounded()))%", en: "week \(Int(max(0, min(100, 100 - w.usedPercent)).rounded()))% left") + (LogSource.anyInstalled ? " · " : ""), attributes: dim)) }
        if LogSource.anyInstalled { text.append(NSAttributedString(string: hub.backfillDone ? L10n.t("今日 \(fmtTokens(Float(ch?.todayTokens ?? 0)))", en: "\(fmtTokens(Float(ch?.todayTokens ?? 0))) today") : L10n.t("统计中…", en: "Counting…"), attributes: dim)) }
        p.hud.attributedStringValue = text
    }

    // 开发统计（⌘D）：fps / GPU / CPU / 档位
    private func updateDevStats(_ p: LiquidPanel) {
        let r = p.renderer
        let capText = r.frameCap >= 0 ? "固定\(r.currentCap)" : (r.currentCap == 30 ? "空闲" : "活跃")
        p.devStats.stringValue = String(format: "%4.0ffps  GPU %.2fms  CPU %.2fms  %@  晃动 %.4f",
                                        r.fps, r.gpuMS, r.cpuMS, capText, p.sim.sloshGain)
    }

    // MARK: 无头日志（TB_LOG_STATS=1）
    private static let logStats = ProcessInfo.processInfo.environment["TB_LOG_STATS"] != nil
    private var logTick = 0
    private func logStats() {
        logTick += 1
        guard logTick % 4 == 0 else { return }
        for p in panelList {
            let r = p.renderer
            let ch = channel(for: p)
            let extra = ch?.primary.map { String(format: "  primary %.0f%% used, reset in %.0f min", $0.usedPercent, ($0.resetsAt?.timeIntervalSinceNow ?? 0) / 60) } ?? "  primary n/a"
            print(String(format: "[%@] fps %.1f  gpu %.3f ms  cpu %.3f ms  cap %d  level %.3f  today %@  files %d%@",
                         p.providerID, r.fps, r.gpuMS, r.cpuMS, r.currentCap, p.sim.level,
                         fmtTokens(Float(ch?.todayTokens ?? 0)), hub.logs.scannedFiles, extra + "  visible=\(p.isVisible)"))
        }
    }
}
