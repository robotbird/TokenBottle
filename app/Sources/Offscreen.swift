import AppKit
import Metal
import QuartzCore

// MARK: - 离屏渲染（无窗口）：给 --snapshot / --bench 用
enum Offscreen {
    struct Result { let texture: MTLTexture; let gpuMS: Double; let cpuMS: Double; let wallMS: Double }

    static var logoTextures: [String: MTLTexture] = [:]
    static func render(device: MTLDevice, pipeline: MTLRenderPipelineState, uniforms: Uniforms, width: Int, height: Int, logo: MTLTexture? = nil) -> Result {
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        td.storageMode = .shared
        let tex = device.makeTexture(descriptor: td)!
        let buf = device.makeBuffer(bytes: [uniforms], length: MemoryLayout<Uniforms>.stride, options: .storageModeShared)!
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = tex
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        rpd.colorAttachments[0].storeAction = .store
        let q = device.makeCommandQueue()!
        let t0 = CACurrentMediaTime()
        let cb = q.makeCommandBuffer()!
        let enc = cb.makeRenderCommandEncoder(descriptor: rpd)!
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBuffer(buf, offset: 0, index: 0)
        enc.setFragmentBuffer(buf, offset: 0, index: 0)
        enc.setFragmentTexture(logo, index: 0)
        enc.setFragmentSamplerState(ShaderSupport.makeLogoSampler(device: device), index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        let t1 = CACurrentMediaTime()
        cb.commit()
        cb.waitUntilCompleted()
        let t2 = CACurrentMediaTime()
        return Result(texture: tex, gpuMS: (cb.gpuEndTime - cb.gpuStartTime) * 1000, cpuMS: (t1 - t0) * 1000, wallMS: (t2 - t0) * 1000)
    }
}

// MARK: - --snapshot <tube|bottle|both> <level> <outPrefix> [time] [tilt] [waveAmp] [bubbles] [vortex] [small|medium|large]
//        输出深色 / 浅色两张 PNG（把预乘结果合成到背景上），便于快速检查着色器效果
enum Snapshot {
    static func run(_ args: [String]) {
        guard let device = MTLCreateSystemDefaultDevice() else { print("no metal device"); exit(1) }
        let which = args.count > 0 ? args[0] : "both"
        var u = Uniforms()
        u.level = args.count > 1 ? Float(args[1])! : 0.72
        let prefix = args.count > 2 ? args[2] : "/tmp/tb-snapshot"
        if args.count > 3 { u.time = Float(args[3])! }
        if args.count > 4 { u.tilt = Float(args[4])! }
        if args.count > 5 { u.waveAmp = Float(args[5])! }
        if args.count > 6 { u.bubbleIntensity = Float(args[6])! }
        if args.count > 7 { u.vortex = Float(args[7])! }
        let tier = args.count > 8 ? (BottleSize(rawValue: ["small", "medium", "large"].firstIndex(of: args[8]) ?? 1) ?? .medium) : .medium
        u.scale = 2

        let (src, url) = try! ShaderSupport.loadSource()
        print("shader:", url.path)
        let lib = try! ShaderSupport.compileLibrary(device: device, source: src)
        let pipe = try! ShaderSupport.makePipeline(device: device, library: lib, pixelFormat: .bgra8Unorm)

        for shape in (which == "both" ? [0, 1] : [which == "tube" ? 0 : 1]) {
            u.shape = Int32(shape)
            u.liquidColor = shape == 0 ? SIMD4<Float>(30.0 / 255, 155.0 / 255, 215.0 / 255, 0.88) : SIMD4<Float>(16.0 / 255, 163.0 / 255, 127.0 / 255, 0.88)   // GLM 青蓝 / Codex 翠绿，和 GUI 一致
            let s = tier.size(for: Int32(shape))
            u.resolution = SIMD2(Float(s.width), Float(s.height))
            // 快照里把 logo 放在默认漂浮位置（液面下方一点，不进瓶颈，不沉底）
            let half: Float = shape == 0 ? 0.072 : 0.082
            let surf = Geom.surfaceY(level: u.level, shape: u.shape)
            let cy = min(max(surf - 0.11, Geom.bottomY(u.shape) + half + 0.03), shape == 0 ? 1 : 0.56 - half - 0.03)
            u.logoRect = u.level <= 0 ? Geom.restingLogo(u.shape, half: half) : SIMD4(0, cy, half, 0.02)
            let logoName = shape == 0 ? "glm" : "gpt"
            if Offscreen.logoTextures[logoName] == nil { Offscreen.logoTextures[logoName] = ShaderSupport.loadLogoTexture(device: device, name: logoName) }
            let r = Offscreen.render(device: device, pipeline: pipe, uniforms: u, width: Int(u.resolution.x * 2), height: Int(u.resolution.y * 2), logo: Offscreen.logoTextures[logoName])
            let name = shape == 0 ? "tube" : "bottle"
            writePNG(r.texture, bg: [0.11, 0.12, 0.14], to: "\(prefix)-\(name)-dark.png")
            writePNG(r.texture, bg: [0.93, 0.94, 0.96], to: "\(prefix)-\(name)-light.png")
            print(String(format: "%@: gpu %.3f ms  cpu %.3f ms", name, r.gpuMS, r.cpuMS))
        }
    }

    static func writePNG(_ tex: MTLTexture, bg: [Float], to path: String) {
        let w = tex.width, h = tex.height
        var bgra = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&bgra, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: w * 4, bitsPerPixel: 32)!
        let out = rep.bitmapData!
        for i in 0..<(w * h) {
            let a = Float(bgra[i * 4 + 3]) / 255
            for c in 0..<3 {
                let premul = Float(bgra[i * 4 + (2 - c)]) / 255          // BGRA → RGB
                out[i * 4 + c] = UInt8(min(255, max(0, (premul + (1 - a) * bg[c]) * 255)))
            }
            out[i * 4 + 3] = 255
        }
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
        print("wrote", path)
    }
}

// MARK: - --bench [frames]：离屏测着色器成本（最坏情况：气泡 / 波幅拉满）
enum Bench {
    static func run(_ args: [String]) {
        let frames = args.count > 0 ? (Int(args[0]) ?? 300) : 300
        guard let device = MTLCreateSystemDefaultDevice() else { print("no metal device"); exit(1) }
        let (src, _) = try! ShaderSupport.loadSource()
        let lib = try! ShaderSupport.compileLibrary(device: device, source: src)
        let pipe = try! ShaderSupport.makePipeline(device: device, library: lib, pixelFormat: .bgra8Unorm)
        print("GPU:", device.name, "| frames per case:", frames)
        var total: Double = 0
        for shape in [0, 1] {
            var u = Uniforms()
            u.shape = Int32(shape); u.scale = 2
            let s = BottleSize.medium.size(for: Int32(shape))
            u.resolution = SIMD2(Float(s.width), Float(s.height))
            u.level = 0.6; u.bubbleIntensity = 1; u.waveAmp = 1; u.vortex = 0.6
            var gpu: [Double] = [], cpu: [Double] = []
            for i in 0..<frames {
                u.time = Float(i) * 0.016
                let r = Offscreen.render(device: device, pipeline: pipe, uniforms: u, width: Int(u.resolution.x * 2), height: Int(u.resolution.y * 2))
                gpu.append(r.gpuMS); cpu.append(r.cpuMS)
            }
            let g = gpu.sorted(), c = cpu.sorted()
            let avg = g.reduce(0, +) / Double(g.count)
            total += avg
            let name = shape == 0 ? "试管 328x720px" : "酒瓶 380x720px"
            print(String(format: "%@  GPU avg %.3f ms  p50 %.3f  p99 %.3f  | CPU encode avg %.3f ms", name, avg, g[g.count / 2], g[Int(Double(g.count - 1) * 0.99)], c.reduce(0, +) / Double(c.count)))
        }
        print(String(format: "两容器合计 GPU ≈ %.3f ms/帧（预算：单容器 ≤ 0.3 ms）", total))
    }
}
