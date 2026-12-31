import AppKit
import Metal
import MetalKit
import QuartzCore

// MARK: - 渲染器：MTKViewDelegate，透明 NSPanel 上的 Metal 层
final class Renderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let sim: LiquidSimulation
    var shape: Int32
    var color: SIMD4<Float>
    var flags: Int32 = 0xF
    var frameCap: Int = -1              // -1 自适应；其他为固定 fps
    var maxFPS: Int                      // 屏幕最大刷新率（ProMotion = 120），窗口上屏后设置

    private(set) var pipeline: MTLRenderPipelineState
    private(set) var library: MTLLibrary
    private(set) var shaderURL: URL
    var lastShaderError: String?
    var logoTexture: MTLTexture?          // 漂浮 logo（按厂商），nil 则不画
    let logoSampler: MTLSamplerState
    let logoName: String?

    private var buffers: [MTLBuffer]
    private var bufferIndex = 0
    private let semaphore = DispatchSemaphore(value: 3)
    private var lastTime = CACurrentMediaTime()
    private var time: Float = 0
    private var fpsWindowStart = CACurrentMediaTime()
    private var frames = 0
    private(set) var currentCap = 0

    // 统计（HUD 读取）
    var fps: Double = 0
    var gpuMS: Double = 0
    var cpuMS: Double = 0

    init(view: MTKView, shape: Int32, sim: LiquidSimulation, color: SIMD4<Float>, logoName: String?) throws {
        self.device = view.device!
        self.commandQueue = view.device!.makeCommandQueue()!
        self.shape = shape
        self.sim = sim
        self.color = color
        self.maxFPS = view.window?.screen?.maximumFramesPerSecond ?? 60
        self.buffers = (0..<3).map { _ in view.device!.makeBuffer(length: MemoryLayout<Uniforms>.stride, options: .storageModeShared)! }
        self.logoName = logoName
        logoTexture = logoName.flatMap { ShaderSupport.loadLogoTexture(device: view.device!, name: $0) }
        logoSampler = ShaderSupport.makeLogoSampler(device: view.device!)
        let (src, url) = try ShaderSupport.loadSource()
        self.shaderURL = url
        self.library = try ShaderSupport.compileLibrary(device: view.device!, source: src)
        self.pipeline = try ShaderSupport.makePipeline(device: view.device!, library: library, pixelFormat: view.colorPixelFormat)
        super.init()
        precondition(MemoryLayout<Uniforms>.stride == 128, "Uniforms 布局与 Metal 不一致")
    }

    /// ⌘R：从磁盘重新读着色器并编译，失败则保留旧管线
    @discardableResult
    func reloadShader() -> Bool {
        do {
            let (src, url) = try ShaderSupport.loadSource()
            let lib = try ShaderSupport.compileLibrary(device: device, source: src)
            let pipe = try ShaderSupport.makePipeline(device: device, library: lib, pixelFormat: .bgra8Unorm)
            library = lib
            pipeline = pipe
            shaderURL = url
            lastShaderError = nil
            return true
        } catch {
            lastShaderError = "\(error)"
            return false
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentTimeSafe()
        let dt = Float(min(0.05, max(0.001, now - lastTime)))
        lastTime = now
        time += dt
        sim.step(dt)

        // 帧率分档：空闲 30，有活动时屏幕最大刷新率
        let cap = frameCap >= 0 ? frameCap : (sim.activityHigh ? maxFPS : 30)
        if cap != currentCap {
            view.preferredFramesPerSecond = cap
            currentCap = cap
        }

        guard let drawable = view.currentDrawable, let rpd = view.currentRenderPassDescriptor else { return }
        _ = semaphore.wait(timeout: .distantFuture)
        bufferIndex = (bufferIndex + 1) % 3

        var u = Uniforms()
        ShaderSupport.fill(&u, sim: sim, size: view.bounds.size,
                           scale: Float(view.window?.backingScaleFactor ?? 2),
                           shape: shape, color: color, flags: flags, time: time)
        buffers[bufferIndex].contents().copyMemory(from: &u, byteCount: MemoryLayout<Uniforms>.stride)

        let t0 = CACurrentTimeSafe()
        guard let cb = commandQueue.makeCommandBuffer() else { semaphore.signal(); return }
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rpd) else { semaphore.signal(); return }
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBuffer(buffers[bufferIndex], offset: 0, index: 0)
        enc.setFragmentBuffer(buffers[bufferIndex], offset: 0, index: 0)   // Uniforms 在片元阶段读取
        enc.setFragmentTexture(logoTexture, index: 0)
        enc.setFragmentSamplerState(logoSampler, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()

        // 统计：只计渲染缓冲；present 拆到另一个缓冲，避免把等待垂直同步的时间算进 GPU 开销
        cb.addCompletedHandler { [weak self] cb in
            guard let self else { return }
            let g = (cb.gpuEndTime - cb.gpuStartTime) * 1000
            if g > 0 { self.gpuMS = g }
            self.frames += 1
            let t = CACurrentTimeSafe()
            if t - self.fpsWindowStart >= 1.0 {
                self.fps = Double(self.frames) / (t - self.fpsWindowStart)
                self.frames = 0
                self.fpsWindowStart = t
            }
            self.semaphore.signal()
        }
        cb.commit()
        if let present = commandQueue.makeCommandBuffer() {   // 同一队列按入队顺序执行：先渲染后呈现
            present.present(drawable)
            present.commit()
        }
        cpuMS = (CACurrentTimeSafe() - t0) * 1000
    }
}

@inline(__always) func CACurrentTimeSafe() -> Double { CACurrentMediaTime() }

// MARK: - 容器尺寸三档：相对「中」等比缩放；着色器按窗口高度归一化，各档观感一致
enum BottleSize: Int {
    case small, medium, large

    var title: String { [L10n.t("小", en: "Small"), L10n.t("中", en: "Medium"), L10n.t("大", en: "Large")][rawValue] }
    var scale: CGFloat { [0.75, 1.0, 1.4][rawValue] }

    /// 「中」档窗口尺寸（pt）：试管 / 酒瓶同高
    static func baseSize(for shape: Int32) -> NSSize { shape == 0 ? NSSize(width: 164, height: 360) : NSSize(width: 190, height: 360) }
    func size(for shape: Int32) -> NSSize {
        let b = BottleSize.baseSize(for: shape)
        return NSSize(width: (b.width * scale).rounded(), height: (b.height * scale).rounded())
    }
}

// MARK: - 透明、不抢焦点的悬浮面板：一个容器 = 一家厂商的一种账户
final class LiquidPanel: NSPanel, NSWindowDelegate {
    let containerID: UUID
    let providerID: String
    let def: ProviderDef
    let sim: LiquidSimulation
    let renderer: Renderer
    let mtkView: LiquidMTKView
    let hud: NSTextField          // 底部：厂商 + 用量（产品态）
    let devStats: NSTextField     // 顶部：⌘D 开发统计，默认隐藏
    var onKey: ((NSEvent, LiquidPanel) -> Void)?
    var onSizeChange: ((BottleSize) -> Void)?
    var onRemove: ((UUID) -> Void)?
    var onSettings: (() -> Void)?
    var onOnboarding: (() -> Void)?
    var onMoved: ((LiquidPanel) -> Void)?
    private(set) var tier: BottleSize
    private var usagePanel: NSPanel!
    private var usageEnabled = true
    private var moveDebounce: DispatchWorkItem?

    private var dragStartScreen = NSPoint.zero
    private var windowStartOrigin = NSPoint.zero
    private var lastEventTime: TimeInterval = 0
    private var lastVelocity: CGFloat = 0

    init(containerID: UUID, providerID: String, tier: BottleSize = .medium) throws {
        self.containerID = containerID
        self.providerID = providerID
        self.tier = tier
        guard let def = ProviderCatalog.def(providerID) else {
            throw NSError(domain: "TokenBottle", code: 3, userInfo: [NSLocalizedDescriptionKey: L10n.t("未知厂商：", en: "Unknown vendor: ") + providerID])
        }
        self.def = def
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw NSError(domain: "TokenBottle", code: 2, userInfo: [NSLocalizedDescriptionKey: L10n.t("没有 Metal 设备", en: "No Metal device")])
        }
        let shape = def.defaultShape
        let size = tier.size(for: shape)
        let sim = LiquidSimulation(level: 0.72)
        let view = LiquidMTKView(frame: NSRect(origin: .zero, size: size), device: device)
        view.colorPixelFormat = .bgra8Unorm
        view.layer?.isOpaque = false
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.preferredFramesPerSecond = 30
        view.enableSetNeedsDisplay = false
        let renderer = try Renderer(view: view, shape: shape, sim: sim, color: def.color, logoName: def.logoAsset)
        self.sim = sim
        self.renderer = renderer
        self.mtkView = view

        func pill(_ text: String, _ fontSize: CGFloat, _ height: CGFloat, _ y: CGFloat, _ alignment: NSTextAlignment) -> NSTextField {
            let f = NSTextField(wrappingLabelWithString: text)
            f.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            f.textColor = .white
            f.alignment = alignment
            f.wantsLayer = true
            f.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.5).cgColor
            f.layer?.cornerRadius = 6
            f.layer?.masksToBounds = true
            f.frame = NSRect(x: 6, y: y, width: size.width - 12, height: height)
            return f
        }
        // 底部信息区：3 行
        hud = pill("", 9, size.height * 0.17 - 8, 4, .left)
        // 开发统计（⌘D）
        devStats = pill("", 8.5, 14, size.height - 20, .left)
        devStats.textColor = NSColor.systemYellow
        devStats.isHidden = true

        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        delegate = self
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        acceptsMouseMovedEvents = true
        becomesKeyOnlyIfNeeded = false

        contentView = view
        view.addSubview(devStats)
        view.delegate = renderer

        // 独立、不接收鼠标的浮层，避免被容器窗口裁剪或触发悬停闪烁。
        usagePanel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 204, height: 62),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        usagePanel.isOpaque = false
        usagePanel.backgroundColor = .clear
        usagePanel.hasShadow = true
        usagePanel.ignoresMouseEvents = true
        usagePanel.hidesOnDeactivate = false
        usagePanel.isReleasedWhenClosed = false
        usagePanel.level = .floating
        usagePanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hud.frame = NSRect(x: 0, y: 0, width: 204, height: 62)
        hud.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        usagePanel.contentView?.addSubview(hud)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // 拖拽：自己搬窗口，顺便算加速度喂给液体
    override func mouseDown(with event: NSEvent) {
        dragStartScreen = screenPoint(event)
        windowStartOrigin = frame.origin
        lastEventTime = event.timestamp
        lastVelocity = 0
        hideUsage()
        sim.isDragging = true
        sim.push(accel: 0)
    }

    override func mouseDragged(with event: NSEvent) {
        let loc = screenPoint(event)
        let dx = loc.x - dragStartScreen.x, dy = loc.y - dragStartScreen.y
        let newOrigin = NSPoint(x: windowStartOrigin.x + dx, y: windowStartOrigin.y + dy)
        let dtp = max(1e-3, event.timestamp - lastEventTime)
        let vx = (newOrigin.x - frame.origin.x) / dtp
        let ax = (vx - lastVelocity) / dtp
        sim.push(accel: Float(max(-60000, min(60000, ax))))
        lastVelocity = vx
        lastEventTime = event.timestamp
        setFrameOrigin(newOrigin)
    }

    override func mouseUp(with event: NSEvent) {
        sim.isDragging = false
    }

    override func keyDown(with event: NSEvent) {
        onKey?(event, self)
    }

    private func screenPoint(_ event: NSEvent) -> NSPoint {
        convertToScreen(NSRect(origin: event.locationInWindow, size: .zero)).origin
    }

    // 被完全遮挡 / 隐藏时停渲染，省电
    func windowDidChangeOcclusionState(_ notification: Notification) {
        mtkView.isPaused = !occlusionState.contains(.visible)
    }

    // 拖动结束后 500 ms 保存位置（防抖）
    func windowDidMove(_ notification: Notification) {
        moveDebounce?.cancel()
        let item = DispatchWorkItem { [weak self] in guard let self else { return }; self.onMoved?(self) }
        moveDebounce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    var hudVisible: Bool {
        get { usageEnabled }
        set {
            usageEnabled = newValue
            if !newValue { hideUsage() }
        }
    }

    func showUsage() {
        guard usageEnabled else { return }
        let mouse = NSEvent.mouseLocation
        let bounds = NSScreen.screens.first { $0.frame.contains(mouse) }?.visibleFrame ?? frame
        let size = usagePanel.frame.size
        var x = mouse.x + 16
        var y = mouse.y - size.height - 16
        if x + size.width > bounds.maxX { x = mouse.x - size.width - 16 }
        if y < bounds.minY { y = mouse.y + 20 }
        x = max(bounds.minX, min(x, bounds.maxX - size.width))
        y = max(bounds.minY, min(y, bounds.maxY - size.height))
        usagePanel.setFrameOrigin(NSPoint(x: x, y: y))
        if usagePanel.parent == nil { addChildWindow(usagePanel, ordered: .above) }
        usagePanel.orderFrontRegardless()
    }

    func hideUsage() {
        removeChildWindow(usagePanel)
        usagePanel.orderOut(nil)
    }

    override func orderOut(_ sender: Any?) {
        hideUsage()
        super.orderOut(sender)
    }

    var devStatsVisible: Bool {
        get { !devStats.isHidden }
        set { devStats.isHidden = !newValue }
    }

    // MARK: 右键菜单
    func contextMenu() -> NSMenu {
        hideUsage()
        let menu = NSMenu()
        let container = NSMenuItem(title: L10n.t("更换瓶子", en: "Change vessel"), action: nil, keyEquivalent: "")
        let choices = NSMenu()
        for (index, title) in [L10n.t("试管", en: "Tube"), L10n.t("酒瓶", en: "Bottle")].enumerated() {
            let item = NSMenuItem(title: title, action: #selector(changeContainer(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = renderer.shape == Int32(index) ? .on : .off
            choices.addItem(item)
        }
        container.submenu = choices
        menu.addItem(container)
        let sizing = NSMenuItem(title: L10n.t("大小", en: "Size"), action: nil, keyEquivalent: "")
        let sizes = NSMenu()
        for t in [BottleSize.small, .medium, .large] {
            let item = NSMenuItem(title: t.title, action: #selector(changeSize(_:)), keyEquivalent: "")
            item.target = self
            item.tag = t.rawValue
            item.state = tier == t ? .on : .off
            sizes.addItem(item)
        }
        sizing.submenu = sizes
        menu.addItem(sizing)
        menu.addItem(.separator())
        let settings = NSMenuItem(title: L10n.t("设置…", en: "Settings…"), action: #selector(openSettings(_:)), keyEquivalent: ",")
        settings.keyEquivalentModifierMask = [.command]
        settings.target = self
        menu.addItem(settings)
        let onboarding = NSMenuItem(title: L10n.t("重新引导…", en: "Rerun onboarding…"), action: #selector(openOnboarding(_:)), keyEquivalent: "")
        onboarding.target = self
        menu.addItem(onboarding)
        let remove = NSMenuItem(title: L10n.t("移除此容器", en: "Remove this container"), action: #selector(removeContainer(_:)), keyEquivalent: "")
        remove.target = self
        menu.addItem(remove)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: L10n.t("退出 TokenBottle", en: "Quit TokenBottle"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        menu.addItem(quit)
        return menu
    }

    @objc private func changeContainer(_ sender: NSMenuItem) {
        renderer.shape = Int32(sender.tag)
        // 保留窗口、数据源、logo 和液体模拟状态，仅切换容器几何。
    }

    @objc private func changeSize(_ sender: NSMenuItem) {
        guard let t = BottleSize(rawValue: sender.tag) else { return }
        onSizeChange?(t)                                   // 所有容器一起切换，由 AppDelegate 统一处理并记忆
    }

    @objc private func openSettings(_ sender: NSMenuItem) { onSettings?() }
    @objc private func openOnboarding(_ sender: NSMenuItem) { onOnboarding?() }
    @objc private func removeContainer(_ sender: NSMenuItem) { onRemove?(containerID) }

    /// 切换尺寸档：底边不动、左右对称放大，像立在原地变大
    func setSize(_ tier: BottleSize) {
        self.tier = tier
        let s = tier.size(for: renderer.shape)
        placeBottomLeft(at: NSPoint(x: frame.midX - s.width / 2, y: frame.minY), size: s)
    }

    /// 换形状：几何 + 尺寸一起换（试管 / 酒瓶宽度不同），底边不动
    func setShape(_ shape: Int32, tier: BottleSize) {
        guard renderer.shape != shape else { return }
        renderer.shape = shape
        self.tier = tier
        let s = tier.size(for: shape)
        placeBottomLeft(at: NSPoint(x: frame.midX - s.width / 2, y: frame.minY), size: s)
    }

    /// 「你好」：播放回填动效但不改液位目标（完成引导时）
    func celebrate() {
        sim.celebrate()
    }

    /// 以左下角定位窗口（尺寸可变），并收进当前屏幕可见范围
    func placeBottomLeft(at p: NSPoint, size: NSSize? = nil) {
        hideUsage()
        let s = size ?? frame.size
        var o = p
        if let vf = screen?.visibleFrame {
            o.x = min(max(o.x, vf.minX), max(vf.minX, vf.maxX - s.width))
            o.y = min(max(o.y, vf.minY), max(vf.minY, vf.maxY - s.height))
        }
        setFrame(NSRect(origin: o, size: s), display: true)
        devStats.frame = NSRect(x: 6, y: s.height - 20, width: s.width - 12, height: 14)
    }

    /// 定位到指定屏幕的可见范围内（位置恢复 / 默认布局用）
    func place(at origin: NSPoint, on target: NSScreen) {
        hideUsage()
        let s = frame.size
        let vf = target.visibleFrame
        let o = NSPoint(x: min(max(origin.x, vf.minX), max(vf.minX, vf.maxX - s.width)),
                        y: min(max(origin.y, vf.minY), max(vf.minY, vf.maxY - s.height)))
        setFrame(NSRect(origin: o, size: s), display: true)
    }
}

// MTKView 转发拖拽事件，使用原生右键菜单。
final class LiquidMTKView: MTKView {
    private var hoverTracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(rect: .zero,
                                 options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                 owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseEntered(with event: NSEvent) { (window as? LiquidPanel)?.showUsage() }
    override func mouseMoved(with event: NSEvent) { (window as? LiquidPanel)?.showUsage() }
    override func mouseExited(with event: NSEvent) { (window as? LiquidPanel)?.hideUsage() }

    override func menu(for event: NSEvent) -> NSMenu? {
        (window as? LiquidPanel)?.contextMenu()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.mouseDown(with: event) }
    override func mouseDragged(with event: NSEvent) { window?.mouseDragged(with: event) }
    override func mouseUp(with event: NSEvent) { window?.mouseUp(with: event) }

}
