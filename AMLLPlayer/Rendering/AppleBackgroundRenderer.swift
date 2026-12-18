import MetalKit

struct ArtworkKernel: Decodable {
    struct Stage: Decodable {
        let factor: Int
        let weights: [Float]

        func paired(horizontal: Bool, down: Bool) -> [SIMD2<Float>] {
            var result: [SIMD2<Float>] = [horizontal ? [1,0] : [0,1],
                [Float(factor),weights[0]*(down ? 2 : 1)], [Float(weights.count/2),0]]
            for i in stride(from: 1, to: weights.count, by: 2) {
                let b: Float = i+1 < weights.count ? weights[i+1] : 0
                let sum = weights[i]+b
                result.append([Float(i)+(down ? 0.5 : 0)+(sum > 0 ? b/sum : 0),sum])
            }
            return result
        }
    }
    let radius: Double
    let alpha: Float
    let stages: [Stage]
    let factor: Int
    let weights: [Float]

    static func plan(_ table: [Self], radius: Double) -> (Self,Self?,Float)? {
        guard radius >= 1, !table.isEmpty else { return nil }
        var lo = 0, hi = table.count-1
        while lo < hi {
            let m = (lo+hi)/2
            if table[m].radius < radius { lo = m+1 } else { hi = m }
        }
        let b = table[lo]
        guard lo > 0, radius < b.radius else { return (b,nil,0) }
        let a = table[lo-1]
        let t = Float((radius-a.radius)/(b.radius-a.radius))
        guard a.factor == b.factor, a.stages.map(\.factor) == b.stages.map(\.factor) else { return (a,b,t) }
        func mix(_ x: [Float], _ y: [Float]) -> [Float] {
            (0..<max(x.count,y.count)).map { i in
                let l: Float = i < x.count ? x[i] : 0
                let r: Float = i < y.count ? y[i] : 0
                return l+(r-l)*t
            }
        }
        let stages = zip(a.stages,b.stages).map { Stage(factor: $0.factor, weights: mix($0.weights,$1.weights)) }
        return (Self(radius: radius, alpha: a.alpha+(b.alpha-a.alpha)*t, stages: stages, factor: b.factor, weights: mix(a.weights,b.weights)),nil,0)
    }
}

@MainActor final class AppleBackgroundRenderer {
    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let mesh, small, large: any MTLBuffer
    private let layers, filter, present: any MTLRenderPipelineState
    private let table: [ArtworkKernel]
    private static let sessionVariant = Int.random(in: 0..<5)
    private struct Cover {
        let texture: any MTLTexture
        let black: Float
        let palette: ArtworkPalette
    }
    private var artwork: Cover?
    private var previous: Cover?
    private var pool: [SIMD3<Int>: any MTLTexture] = [:]
    private var used = Set<SIMD3<Int>>()
    private let slots = DispatchSemaphore(value: 2)
    private var cachedRadius = -1.0
    private var plan: (ArtworkKernel,ArtworkKernel?,Float)?
    private(set) var failed = false
    var frame = AppleBackgroundFrame()

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let lib = device.makeDefaultLibrary(),
              let url = Bundle.main.url(forResource: "BlossomMeshes", withExtension: "bin"),
              let data = try? Data(contentsOf: url), data.count == 5*(41*41+65*65)*24,
              let mesh = data.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: data.count) }),
              let weights = Bundle.main.url(forResource: "BlossomBlur", withExtension: "json"),
              let table = try? JSONDecoder().decode([ArtworkKernel].self,from: Data(contentsOf: weights)),
              table.count == 821 else { return nil }
        func indices(_ n: Int) -> (any MTLBuffer)? {
            var result: [UInt16] = []
            for y in 0..<(n-1) {
                for x in 0..<(n-1) {
                    let i = UInt16(y*n+x), j = i+UInt16(n)
                    result += [i,i+1,j,i+1,j+1,j]
                }
            }
            return device.makeBuffer(bytes: result,length: result.count*2)
        }
        func pipeline(_ vertex: String, _ fragment: String) -> (any MTLRenderPipelineState)? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: vertex)
            d.fragmentFunction = lib.makeFunction(name: fragment)
            d.colorAttachments[0].pixelFormat = fragment == "artworkPresent" ? .bgra8Unorm : .rgba16Float
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let small = indices(41), let large = indices(65),
              let layers = pipeline("artworkGrid","artworkLayers"),
              let filter = pipeline("artworkQuad","artworkFilter"),
              let present = pipeline("artworkQuad","artworkPresent") else { return nil }
        self.device = device
        self.queue = queue
        self.mesh = mesh
        self.small = small
        self.large = large
        self.layers = layers
        self.filter = filter
        self.present = present
        self.table = table
    }

    func clear() {
        artwork = nil
        previous = nil
        pool.removeAll()
    }

    func install(_ pixels: [UInt8], black: Float, palette: ArtworkPalette) {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,width: 128,height: 128,mipmapped: true)
        guard let texture = device.makeTexture(descriptor: desc) else { failed = true; return }
        texture.replace(region: MTLRegionMake2D(0,0,128,128),mipmapLevel: 0,withBytes: pixels,bytesPerRow: 512)
        // The refined texture uses level 3 (16×16). Generate once on the same
        // queue as the draw so the first sample never sees an uninitialized mip.
        guard let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() else {
            failed = true
            return
        }
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        cmd.commit()
        // A new song can arrive before the previous crossfade has finished.
        // Carry the displayed colors forward without retaining a third cover.
        if let current = artwork, let old = previous {
            let visible = old.palette.mixed(with: current.palette, fraction: Float(frame.blend))
            previous = Cover(texture: current.texture, black: current.black, palette: visible)
        } else {
            previous = artwork
        }
        artwork = Cover(texture: texture, black: black, palette: palette)
        frame.blend = previous == nil ? 1 : 0
    }

    private func target(_ w: Int, _ h: Int, _ slot: Int) -> (any MTLTexture)? {
        let key = SIMD3(w,h,slot)
        used.insert(key)
        if let t = pool[key] { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,width: w,height: h,mipmapped: false)
        d.storageMode = .private
        d.usage = [.renderTarget,.shaderRead]
        pool[key] = device.makeTexture(descriptor: d)
        return pool[key]
    }

    private func encoder(_ command: any MTLCommandBuffer, _ texture: any MTLTexture,
                         _ pipeline: any MTLRenderPipelineState) -> (any MTLRenderCommandEncoder)? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let e = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        e.setRenderPipelineState(pipeline)
        return e
    }

    private func blurred(_ source: any MTLTexture, kernel: ArtworkKernel, output: Int,
                         command: any MTLCommandBuffer) -> (any MTLTexture)? {
        var current = source
        func apply(_ w: Int, _ h: Int, _ args: [SIMD2<Float>], _ slot: Int) -> Bool {
            guard let next = target(w,h,slot), let e = encoder(command,next,filter) else { return false }
            e.setFragmentTexture(current,index: 0)
            e.setFragmentBytes(args,length: args.count*8,index: 0)
            e.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: 3)
            e.endEncoding()
            current = next
            return true
        }
        for stage in kernel.stages {
            for horizontal in [true,false] {
                let f = stage.factor
                let w = horizontal ? (current.width+f-1)/f : current.width
                let h = horizontal ? current.height : (current.height+f-1)/f
                guard apply(w,h,stage.paired(horizontal: horizontal,down: true),horizontal ? 1 : 2) else { return nil }
            }
        }
        let core = ArtworkKernel.Stage(factor: 1,weights: kernel.weights)
        guard apply(current.width,current.height,core.paired(horizontal: true,down: false),1),
              apply(current.width,current.height,core.paired(horizontal: false,down: false),kernel.factor == 1 ? output : 2) else { return nil }
        // One separable upsample using the total downsample factor, not one per stage.
        if kernel.factor > 1 {
            let params = SIMD2<Float>(-Float(kernel.factor),kernel.alpha)
            guard apply(source.width,current.height,[[1,0],params],1),
                  apply(source.width,source.height,[[0,1],params],output) else { return nil }
        }
        return current
    }

    func draw(_ view: MTKView, settings c: AppleMusicBackgroundConfiguration) {
        guard let drawable = view.currentDrawable else { return }
        render(to: drawable.texture, settings: c, drawable: drawable)
    }

    @discardableResult
    func render(to destination: any MTLTexture, settings c: AppleMusicBackgroundConfiguration,
                drawable: (any CAMetalDrawable)? = nil) -> (any MTLCommandBuffer)? {
        guard let artwork, !failed, slots.wait(timeout: .now()) == .success else { return nil }
        var submitted = false
        defer { if !submitted { slots.signal() } }
        guard let cmd = queue.makeCommandBuffer() else { return nil }
        let w = Double(destination.width), h = Double(destination.height)
        let wide = w/h >= 1.3
        let resolution = min(w/(wide ? 1366 : 645),h/(wide ? 1024 : 1398))
        let scale = max(1,(resolution*20).rounded()/20)
        used.removeAll(keepingCapacity: true)
        guard let raw = target(max(24,Int((w*0.5/scale).rounded())),max(24,Int((h*0.5/scale).rounded())),0),
              let e = encoder(cmd,raw,layers) else { failed = true; return nil }
        let old = previous ?? artwork
        let black = old.black + (artwork.black - old.black) * Float(frame.blend)
        let colors = old.palette.mixed(with: artwork.palette, fraction: Float(frame.blend))
        let params: [SIMD4<Float>] = [
            [Float(w),Float(h),Float(frame.time/60),Float(frame.blend)],
            [Float(frame.phase),Float(frame.lyric*c.distortion),Float(frame.zoom),Float(frame.refinement)],
            [black,Float(frame.contrast),Float(frame.saturation),wide ? 65 : 41],
            [Float(frame.pulse.x), Float(frame.pulse.y), 0, 0],
            SIMD4(colors.primary, 0), SIMD4(colors.secondary, 0), SIMD4(colors.accent, 0), SIMD4(colors.shadow, 0)
        ]
        let index = wide ? large : small
        let offset = wide ? 5*41*41+Self.sessionVariant*65*65 : Self.sessionVariant*41*41
        e.setVertexBuffer(mesh,offset: offset*24,index: 0)
        e.setVertexBytes(params,length: params.count * MemoryLayout<SIMD4<Float>>.stride,index: 1)
        e.setFragmentBytes(params,length: params.count * MemoryLayout<SIMD4<Float>>.stride,index: 1)
        e.setFragmentTexture(old.texture,index: 0)
        e.setFragmentTexture(artwork.texture,index: 1)
        e.drawIndexedPrimitives(type: .triangle,indexCount: index.length/2,indexType: .uint16,indexBuffer: index,indexBufferOffset: 0)
        e.endEncoding()
        if frame.blend > 0.9999 { previous = nil }
        let radius = min(308,frame.blur*c.blur*scale*(1 - 0.2 * frame.refinement))
        if cachedRadius != radius {
            plan = ArtworkKernel.plan(table,radius: radius)
            cachedRadius = radius
        }
        var first = raw, second = raw, fraction: Float = 0
        if let (a,b,t) = plan {
            guard let lower = blurred(raw,kernel: a,output: 3,command: cmd) else { failed = true; return nil }
            first = lower
            second = lower
            if let b {
                guard let upper = blurred(raw,kernel: b,output: 4,command: cmd) else { failed = true; return nil }
                second = upper
                fraction = t
            }
        }
        if pool.count > used.count { pool = pool.filter { used.contains($0.key) } }
        guard let screen = encoder(cmd,destination,present) else { failed = true; return nil }
        screen.setFragmentTexture(first,index: 0)
        screen.setFragmentTexture(second,index: 1)
        var output = SIMD2<Float>(fraction,Float(c.brightness))
        screen.setFragmentBytes(&output,length: 8,index: 0)
        screen.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: 3)
        screen.endEncoding()
        if let drawable { cmd.present(drawable) }
        cmd.addCompletedHandler { [weak self, slots] result in
            slots.signal()
            if result.status == .error { Task { @MainActor in self?.failed = true } }
        }
        submitted = true
        cmd.commit()
        return cmd
    }
}
