import AppKit
import Metal
import MetalKit
import QuartzCore

// MARK: - 与 Liquid.metal 中 Uniforms 完全同布局（96 字节）
struct Uniforms {
    var liquidColor    = SIMD4<Float>(0.118, 0.608, 0.843, 0.88)
    var airColor       = SIMD4<Float>(1, 1, 1, 1)
    var resolution     = SIMD2<Float>(150, 360)
    var pad0           = SIMD2<Float>(0, 0)
    var time: Float    = 0
    var level: Float   = 0.7
    var tilt: Float    = 0
    var waveAmp: Float = 0.25
    var bubbleIntensity: Float = 0.15
    var vortex: Float  = 0
    var glow: Float    = 0
    var scale: Float   = 2
    var shape: Int32   = 0
    var flags: Int32   = 0xF
    var pad1: Float    = 0
    var pad2: Float    = 0
    var logoRect = SIMD4<Float>(0, 0.5, 0.08, 0)   // cx, cy, 半边长, 旋转
    var logoParams = SIMD4<Float>(1, 0, 0, 1)      // 不透明度, -, -, 显示
}

// MARK: - 着色器加载与管线（GUI 与离屏渲染共用）
enum ShaderSupport {
    static let flagGlass  = Int32(1 << 0)
    static let flagTicks  = Int32(1 << 1)
    static let flagShadow = Int32(1 << 2)
    static let flagLiquid = Int32(1 << 3)

    static func candidateURLs() -> [URL] { candidateURLs("Liquid.metal", in: "Shaders") }

    /// 资源搜索：bundle 内 + 源码目录（直接从 build 目录运行时也能找到）
    static func candidateURLs(_ file: String, in sub: String) -> [URL] {
        var dirs: [String] = []
        if sub == "Shaders", let env = ProcessInfo.processInfo.environment["TB_SHADER_DIR"] { dirs.append(env) }
        if let env = ProcessInfo.processInfo.environment["TB_ASSET_DIR"], sub == "Assets" { dirs.append(env) }
        dirs.append(Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/" + sub).path)
        dirs.append(Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Resources/" + sub).path)
        let cwd = FileManager.default.currentDirectoryPath
        dirs += [cwd + "/app/Sources/" + sub, cwd + "/Sources/" + sub, cwd + "/" + sub,
                 cwd + "/../Sources/" + sub, cwd + "/../" + sub, cwd + "/TokenBottle.app/Contents/Resources/" + sub]
        return dirs.map { URL(fileURLWithPath: $0).appendingPathComponent(file) }
    }

    /// 找到第一个存在的资源文件
    static func find(_ file: String, in sub: String) -> URL? {
        candidateURLs(file, in: sub).first { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: logo 纹理（PNG → 预乘 RGBA8 → MTLTexture）
    static func loadLogoTexture(device: MTLDevice, name: String, side: Int = 512) -> MTLTexture? {
        guard let url = find(name + ".png", in: "Assets"), let img = NSImage(contentsOf: url),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        // 预乘 RGBA，行序从上到下（Metal 纹理原点在左上）
        guard let ctx = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        // CGContext 行序自下而上 → 翻转
        var flipped = [UInt8](repeating: 0, count: pixels.count)
        let row = side * 4
        for y in 0..<side { flipped.replaceSubrange(y*row..<(y+1)*row, with: pixels[(side-1-y)*row..<(side-y)*row]) }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: false)
        td.usage = [.shaderRead]
        td.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: td) else { return nil }
        flipped.withUnsafeBytes { raw in
            tex.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: row)
        }
        return tex
    }

    static func makeLogoSampler(device: MTLDevice) -> MTLSamplerState {
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear; d.magFilter = .linear; d.mipFilter = .linear
        d.sAddressMode = .clampToEdge; d.tAddressMode = .clampToEdge; d.rAddressMode = .clampToEdge
        d.label = "LogoSampler"
        return device.makeSamplerState(descriptor: d)!
    }

    /// 返回 (源码, 路径)。找不到文件时抛错。
    static func loadSource() throws -> (String, URL) {
        for url in candidateURLs() where FileManager.default.fileExists(atPath: url.path) {
            return (try String(contentsOf: url, encoding: .utf8), url)
        }
        throw NSError(domain: "TokenBottle", code: 1, userInfo: [NSLocalizedDescriptionKey: "找不到 Liquid.metal，已尝试：\n" + candidateURLs().map(\.path).joined(separator: "\n")])
    }

    static func compileLibrary(device: MTLDevice, source: String) throws -> MTLLibrary {
        try device.makeLibrary(source: source, options: nil)
    }

    static func makePipeline(device: MTLDevice, library: MTLLibrary, pixelFormat: MTLPixelFormat) throws -> MTLRenderPipelineState {
        let desc = MTLRenderPipelineDescriptor()
        desc.label = "LiquidPipeline"
        desc.vertexFunction = library.makeFunction(name: "vertex_main")
        desc.fragmentFunction = library.makeFunction(name: "fragment_main")
        let att = desc.colorAttachments[0]!
        att.pixelFormat = pixelFormat
        att.isBlendingEnabled = true                      // 预乘 alpha：src + (1 - a) * dst
        att.sourceRGBBlendFactor = .one
        att.sourceAlphaBlendFactor = .one
        att.destinationRGBBlendFactor = .oneMinusSourceAlpha
        att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try device.makeRenderPipelineState(descriptor: desc)
    }

    /// 把模拟状态写入 Uniforms（GUI 与离屏共用）
    static func fill(_ u: inout Uniforms, sim: LiquidSimulation, size: NSSize, scale: Float, shape: Int32, color: SIMD4<Float>, flags: Int32, time: Float) {
        u.liquidColor = color
        u.resolution = SIMD2(Float(size.width), Float(size.height))
        u.scale = scale
        u.time = time
        u.level = sim.level
        u.tilt = sim.tilt
        u.waveAmp = sim.waveAmp
        u.bubbleIntensity = sim.bubbleIntensity
        u.vortex = sim.vortex
        u.glow = sim.glow
        u.shape = shape
        u.flags = flags
        u.logoRect = sim.logoRect(shape, time: time)
        u.logoParams = SIMD4(sim.logoOpacity, 0, 0, sim.logoVisible ? 1 : 0)
    }
}

// MARK: - 容器几何常量（与 Liquid.metal 一致，供 CPU 侧定位）
enum Geom {
    static func wallT(_ shape: Int32) -> Float { shape == 0 ? 0.016 : 0.011 }
    static func bottomY(_ shape: Int32) -> Float { wallT(shape) }
    static func topY(_ shape: Int32) -> Float { shape == 0 ? 0.95 : 0.935 }
    static func restingLogo(_ shape: Int32, half: Float) -> SIMD4<Float> {
        // PNG 四周有透明留白；圆底试管需为图标下方两角留出空间。
        let angle: Float = 16 * .pi / 180
        let inset: Float = shape == 0 ? 0 : 0.009
        let x: Float = shape == 0 ? -0.012 : 0
        return SIMD4(x, bottomY(shape) + half - inset, half, -.pi / 2 - angle)
    }

    static func surfaceY(level: Float, shape: Int32) -> Float {
        bottomY(shape) + 0.012 + (topY(shape) - bottomY(shape) - 0.012) * max(0, min(1, level))
    }
}

// MARK: - 液体物理（CPU，逐帧）
//
// level：弹簧逼近目标（略欠阻尼，有"咕咚"回落感）
// tilt ：低阻尼单摆，受窗口拖拽加速度激励 → 晃动
// waveAmp / bubbleIntensity / vortex：事件激励后指数衰减
final class LiquidSimulation {
    private(set) var level: Float
    var targetLevel: Float
    private var levelVel: Float = 0
    private(set) var tilt: Float = 0
    private var tiltVel: Float = 0
    private(set) var waveAmp: Float = 0.25
    private(set) var bubbleIntensity: Float = 0.15
    private(set) var vortex: Float = 0
    private(set) var glow: Float = 0

    private(set) var accel: Float = 0         // 平滑后的窗口加速度 pt/s²
    private(set) var activity: Float = 0      // 用于帧率分档

    // 漂浮 logo：欠阻尼弹簧跟随液面（滞后下沉 / 回弹上浮），随液面倾斜，空闲时轻微起伏
    private(set) var logoY: Float = 0.45
    private var logoVel: Float = 0
    private(set) var logoOpacity: Float = 1
    var logoVisible = true
    var isDragging = false

    // 可调参数（快捷键 [ ] 调 sloshGain）
    var sloshGain: Float = 0.0045
    var idleBubbles: Float = 0.15
    let levelOmega: Float = 9.0, levelZeta: Float = 0.78
    let tiltOmega: Float = 6.0, tiltZeta: Float = 0.07

    // 模拟模式的窗口（有真实额度快照时不用）：窗口起点、时长
    var windowLength: TimeInterval = 5 * 3600
    var windowStart: Date

    init(level: Float) {
        self.level = level
        self.targetLevel = level
        windowStart = Date().addingTimeInterval(-1 * 3600 - 47 * 60)   // 模拟：窗口 1h47m 前开始
    }

    var resetCountdown: TimeInterval { max(0, windowLength - Date().timeIntervalSince(windowStart)) }

    /// 接口定锚（PRD 3.4）：液位向权威值做弹簧校正；refill=true 时播放回填动效
    func anchor(level: Float, resetAt: Date?, refill: Bool = false) {
        targetLevel = max(0, min(1, level))
        if refill {
            windowStart = Date()
            waveAmp = 1.2
            bubbleIntensity = 1
            vortex = 0
            activity = max(activity, 1.5)
        } else {
            activity = max(activity, 0.3)
        }
    }

    /// 本地日志事件：按估计容量折算成液位增量
    func consume(tokens: Int, capacity: Float) {
        consume(Float(tokens) / max(1, capacity))
    }

    /// 漂浮 logo 的位置 / 旋转（单位同容器），由渲染器逐帧调用
    func logoRect(_ shape: Int32, time: Float) -> SIMD4<Float> {
        let half: Float = shape == 0 ? 0.072 : 0.082
        if level <= 0 && targetLevel == 0 {
            let rect = Geom.restingLogo(shape, half: half)
            logoY = rect.y
            logoVel = 0
            return rect
        }
        let surf = Geom.surfaceY(level: level, shape: shape)
        var target = surf - 0.11                                      // 漂在液面下方一点
        target = max(target, Geom.bottomY(shape) + half + 0.03)       // 快空了就沉到底
        if shape == 1 { target = min(target, 0.56 - half - 0.03) }    // 酒瓶：留在瓶身内，不进瓶颈
        let w: Float = 5.0, z: Float = 0.45                           // 欠阻尼：有惯性、会回弹
        logoVel += (w * w * (target - logoY) - 2 * z * w * logoVel) * lastDT
        logoY += logoVel * lastDT
        let bob = 0.008 * sin(time * 1.1)                             // 空闲起伏
        let sway = 0.004 * sin(time * 0.9 + 1.0)
        let angle = tilt * 0.8 + 0.05 * sin(time * 0.7) - max(-0.25, min(0.25, accel * 0.00003))
        let wantOpacity: Float = 1                                  // 低额度或空瓶也保留品牌标识
        logoOpacity += (wantOpacity - logoOpacity) * min(1, lastDT * 4)
        return SIMD4(sway, logoY + bob, half, angle)
    }
    private var lastDT: Float = 0.016

    var activityHigh: Bool { activity > 0.08 || isDragging }

    func consume(_ fraction: Float) {
        targetLevel = max(0, targetLevel - fraction)
        tiltVel += Float.random(in: -1...1) * fraction * 5
        waveAmp = min(1.2, waveAmp + fraction * 10)
        bubbleIntensity = min(1, bubbleIntensity + fraction * 7)
        vortex = min(1, vortex + fraction * 6)
        activity = max(activity, 0.3 + fraction * 10)
    }

    func refill() {
        targetLevel = 1
        windowStart = Date()                       // 新窗口从此刻开始
        waveAmp = 1.2
        bubbleIntensity = 1
        vortex = 0
        activity = max(activity, 1.5)
    }

    /// 「你好」：只播放回填动效（液面涌动 + 气泡），不改液位目标与窗口
    func celebrate() {
        waveAmp = 1.2
        bubbleIntensity = 1
        vortex = 0
        activity = max(activity, 1.5)
    }

    func push(accel a: Float) { accel = accel * 0.55 + a * 0.45 }

    func step(_ dt: Float) {
        lastDT = dt
        let w = levelOmega, z = levelZeta
        levelVel += (w * w * (targetLevel - level) - 2 * z * w * levelVel) * dt
        level += levelVel * dt
        if level < 0 || (targetLevel == 0 && level < 0.0001) { level = 0; levelVel = 0 }

        let wt = tiltOmega, zt = tiltZeta
        tiltVel += (-wt * wt * tilt - 2 * zt * wt * tiltVel - accel * sloshGain) * dt
        tilt += tiltVel * dt
        tilt = max(-0.9, min(0.9, tilt))

        waveAmp = max(0.25, waveAmp * exp(-dt * 1.8))
        waveAmp = max(waveAmp, min(1.0, abs(tiltVel) * 0.6))
        bubbleIntensity = max(idleBubbles, bubbleIntensity * exp(-dt * 1.6))
        vortex *= exp(-dt * 2.5)
        accel *= exp(-dt * 10)
        activity *= exp(-dt * 1.2)
        glow = level < 0.2 ? (0.2 - level) / 0.2 : 0
    }
}
