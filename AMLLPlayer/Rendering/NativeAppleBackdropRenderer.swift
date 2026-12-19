import CoreGraphics
import Foundation
import ImageIO
import MetalKit
import MetalPerformanceShaders

struct NativeAppleBackdropMeshAsset: Decodable, Sendable {
    struct PointSet: Decodable, Sendable {
        let address: String?
        let points: [[Float]]
    }

    struct Pair: Decodable, Sendable {
        let side: Int
        let from: PointSet
        let to: PointSet
    }

    let wide: [Pair]
    let compact: [Pair]

    static let subdivisionLevel = 2

    static func load(from url: URL) throws -> Self {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Self.self, from: data)
    }

    static func subdividedGrid(
        points: [[Float]],
        side: Int,
        levels: Int = subdivisionLevel,
        relaxFolds: Bool = true
    ) -> (side: Int, points: [SIMD2<Float>])? {
        let count = (side + 1) * (side + 1)
        guard side >= 1, points.count == count else { return nil }
        let n = side + 1
        var grid: [[SIMD2<Float>]] = []
        grid.reserveCapacity(n)
        for y in 0..<n {
            var row: [SIMD2<Float>] = []
            row.reserveCapacity(n)
            for x in 0..<n {
                let p = points[y * n + x]
                guard p.count == 2 else { return nil }
                row.append(SIMD2<Float>(p[0], p[1]))
            }
            grid.append(row)
        }

        let levelCount = max(0, levels)
        for _ in 0..<levelCount {
            let h = grid.count
            let w = grid[0].count
            let newH = 2 * h - 1
            let newW = 2 * w - 1
            var out = Array(repeating: Array(repeating: SIMD2<Float>.zero, count: newW), count: newH)

            var face = Array(repeating: Array(repeating: SIMD2<Float>.zero, count: w - 1), count: h - 1)
            for y in 0..<(h - 1) {
                for x in 0..<(w - 1) {
                    let fp = (grid[y][x] + grid[y][x + 1] + grid[y + 1][x] + grid[y + 1][x + 1]) * 0.25
                    face[y][x] = fp
                    out[2 * y + 1][2 * x + 1] = fp
                }
            }

            // Horizontal edge points.
            for y in 0..<h {
                for x in 0..<(w - 1) {
                    if y == 0 || y == h - 1 {
                        out[2 * y][2 * x + 1] = (grid[y][x] + grid[y][x + 1]) * 0.5
                    } else {
                        out[2 * y][2 * x + 1] = (grid[y][x] + grid[y][x + 1] + face[y - 1][x] + face[y][x]) * 0.25
                    }
                }
            }

            // Vertical edge points.
            for y in 0..<(h - 1) {
                for x in 0..<w {
                    if x == 0 || x == w - 1 {
                        out[2 * y + 1][2 * x] = (grid[y][x] + grid[y + 1][x]) * 0.5
                    } else {
                        out[2 * y + 1][2 * x] = (grid[y][x] + grid[y + 1][x] + face[y][x - 1] + face[y][x]) * 0.25
                    }
                }
            }

            // Vertex points.
            for y in 0..<h {
                for x in 0..<w {
                    let isTopOrBottom = (y == 0 || y == h - 1)
                    let isLeftOrRight = (x == 0 || x == w - 1)
                    if isTopOrBottom && isLeftOrRight {
                        out[2 * y][2 * x] = grid[y][x]
                    } else if isTopOrBottom {
                        out[2 * y][2 * x] = (grid[y][x - 1] + 6.0 * grid[y][x] + grid[y][x + 1]) * 0.125
                    } else if isLeftOrRight {
                        out[2 * y][2 * x] = (grid[y - 1][x] + 6.0 * grid[y][x] + grid[y + 1][x]) * 0.125
                    } else {
                        let fAvg = (face[y - 1][x - 1] + face[y - 1][x] + face[y][x - 1] + face[y][x]) * 0.25
                        let rAvg = (grid[y][x - 1] + grid[y][x + 1] + grid[y - 1][x] + grid[y + 1][x] + 4.0 * grid[y][x]) * 0.125
                        out[2 * y][2 * x] = (fAvg + 2.0 * rAvg + grid[y][x]) * 0.25
                    }
                }
            }
            grid = out
        }

        if relaxFolds {
            let h = grid.count
            let w = grid[0].count
            @inline(__always)
            func cross(_ u: SIMD2<Float>, _ v: SIMD2<Float>) -> Float {
                u.x * v.y - u.y * v.x
            }
            for _ in 0..<16 {
                var dirty = Array(repeating: Array(repeating: false, count: w), count: h)
                var hasFold = false
                for y in 0..<(h - 1) {
                    for x in 0..<(w - 1) {
                        let a = grid[y][x]
                        let b = grid[y][x + 1]
                        let c = grid[y + 1][x]
                        let d = grid[y + 1][x + 1]
                        if cross(b - a, c - a) <= 1e-6 || cross(d - b, c - b) <= 1e-6 {
                            hasFold = true
                            for dy in -1...2 {
                                let ny = y + dy
                                guard ny >= 0 && ny < h else { continue }
                                for dx in -1...2 {
                                    let nx = x + dx
                                    guard nx >= 0 && nx < w else { continue }
                                    dirty[ny][nx] = true
                                }
                            }
                        }
                    }
                }
                if !hasFold { break }
                var next = grid
                for y in 0..<h {
                    for x in 0..<w {
                        guard dirty[y][x] else { continue }
                        let isTopOrBottom = (y == 0 || y == h - 1)
                        let isLeftOrRight = (x == 0 || x == w - 1)
                        if isTopOrBottom && isLeftOrRight { continue }
                        let avg: SIMD2<Float>
                        if isTopOrBottom {
                            avg = (grid[y][x - 1] + grid[y][x + 1]) * 0.5
                        } else if isLeftOrRight {
                            avg = (grid[y - 1][x] + grid[y + 1][x]) * 0.5
                        } else {
                            avg = (grid[y - 1][x] + grid[y + 1][x] + grid[y][x - 1] + grid[y][x + 1]) * 0.25
                        }
                        next[y][x] = grid[y][x] * 0.5 + avg * 0.5
                    }
                }
                grid = next
            }
        }

        var flattened: [SIMD2<Float>] = []
        flattened.reserveCapacity(grid.count * grid[0].count)
        for row in grid {
            flattened.append(contentsOf: row)
        }
        return (side: grid.count - 1, points: flattened)
    }

    static func decodeLUT(from url: URL) -> [UInt8]? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == 32,
              image.height == 1024 else {
            return nil
        }
        let width = 32
        let height = 1024
        let bytesPerRow = width * 4
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let space = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: space,
            bitmapInfo: bitmapInfo
        ) ?? CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ), let base = context.data else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Array(UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self), count: height * bytesPerRow))
    }
}

@MainActor
final class NativeAppleBackdropRenderer {
    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let quadBuffer: any MTLBuffer
    private let wideBuffers: [any MTLBuffer]
    private let compactBuffers: [any MTLBuffer]
    private let wideIndices: any MTLBuffer
    private let compactIndices: any MTLBuffer
    private let lutTexture: any MTLTexture
    private let blendPipeline: any MTLRenderPipelineState
    private let rotationPipeline: any MTLRenderPipelineState
    private let pinchBasePipeline: any MTLRenderPipelineState
    private let pinchMeshPipeline: any MTLRenderPipelineState
    private let pinchOffscreenBasePipeline: any MTLRenderPipelineState
    private let pinchOffscreenMeshPipeline: any MTLRenderPipelineState
    private let blitPipeline: any MTLRenderPipelineState

    private var artwork: (any MTLTexture)?
    private var previousArtwork: (any MTLTexture)?
    private var meshVariant = Int.random(in: 0..<5)
    private var pool: [SIMD3<Int>: any MTLTexture] = [:]
    private var used = Set<SIMD3<Int>>()
    private let slots = DispatchSemaphore(value: 2)
    private var cachedBlurSigma: Float = -1
    private var cachedBlurKernel: MPSImageGaussianBlur?
    private var cachedPostBlurSigma: Float = -1
    private var cachedPostBlurKernel: MPSImageGaussianBlur?
    private(set) var failed = false
    var frame = NativeAppleBackdropFrame()

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let meshURL = Bundle.main.url(forResource: "AppleMusicNativeMeshes", withExtension: "json"),
              let meshAsset = try? NativeAppleBackdropMeshAsset.load(from: meshURL),
              meshAsset.wide.count == 5,
              meshAsset.compact.count == 5,
              let lutURL = Bundle.main.url(forResource: "AppleMusicNativeLUT", withExtension: "png"),
              let lutBytes = NativeAppleBackdropMeshAsset.decodeLUT(from: lutURL) else {
            return nil
        }

        let vertexDescriptor = Self.makeVertexDescriptor()
        func makePipeline(vertex: String, fragment: String, format: MTLPixelFormat) -> (any MTLRenderPipelineState)? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.vertexDescriptor = vertexDescriptor
            descriptor.colorAttachments[0].pixelFormat = format
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }

        guard let blendPipeline = makePipeline(
            vertex: "nativeAppleBackdropIdentityVertex",
            fragment: "nativeAppleBackdropBlendedFragment",
            format: .rgba16Float
        ), let rotationPipeline = makePipeline(
            vertex: "nativeAppleBackdropRotationVertex",
            fragment: "nativeAppleBackdropRotationFragment",
            format: .rgba16Float
        ), let pinchBasePipeline = makePipeline(
            vertex: "nativeAppleBackdropIdentityVertex",
            fragment: "nativeAppleBackdropPinchFragment",
            format: .bgra8Unorm
        ), let pinchMeshPipeline = makePipeline(
            vertex: "nativeAppleBackdropPinchVertex",
            fragment: "nativeAppleBackdropPinchFragment",
            format: .bgra8Unorm
        ), let pinchOffscreenBasePipeline = makePipeline(
            vertex: "nativeAppleBackdropIdentityVertex",
            fragment: "nativeAppleBackdropPinchFragment",
            format: .rgba16Float
        ), let pinchOffscreenMeshPipeline = makePipeline(
            vertex: "nativeAppleBackdropPinchVertex",
            fragment: "nativeAppleBackdropPinchFragment",
            format: .rgba16Float
        ), let blitPipeline = makePipeline(
            vertex: "nativeAppleBackdropIdentityVertex",
            fragment: "nativeAppleBackdropTexturedFragment",
            format: .bgra8Unorm
        ) else {
            return nil
        }

        let lutDescriptor = MTLTextureDescriptor()
        lutDescriptor.textureType = .type3D
        lutDescriptor.pixelFormat = .rgba8Unorm
        lutDescriptor.width = 32
        lutDescriptor.height = 32
        lutDescriptor.depth = 32
        lutDescriptor.usage = .shaderRead
        lutDescriptor.storageMode = .shared
        guard let lutTexture = device.makeTexture(descriptor: lutDescriptor) else { return nil }
        lutBytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            lutTexture.replace(
                region: MTLRegionMake3D(0, 0, 0, 32, 32, 32),
                mipmapLevel: 0,
                slice: 0,
                withBytes: base,
                bytesPerRow: 32 * 4,
                bytesPerImage: 32 * 32 * 4
            )
        }

        let wideSide = 8 << NativeAppleBackdropMeshAsset.subdivisionLevel
        let compactSide = 5 << NativeAppleBackdropMeshAsset.subdivisionLevel
        guard let quadBuffer = Self.makeQuadBuffer(device: device),
              let wideIndices = Self.makeGridIndices(device: device, side: wideSide),
              let compactIndices = Self.makeGridIndices(device: device, side: compactSide) else {
            return nil
        }

        var wideBuffers: [any MTLBuffer] = []
        for pair in meshAsset.wide {
            guard pair.side == 8, let buf = Self.makeMeshBuffer(device: device, pair: pair) else { return nil }
            wideBuffers.append(buf)
        }

        var compactBuffers: [any MTLBuffer] = []
        for pair in meshAsset.compact {
            guard pair.side == 5, let buf = Self.makeMeshBuffer(device: device, pair: pair) else { return nil }
            compactBuffers.append(buf)
        }

        self.device = device
        self.queue = queue
        self.quadBuffer = quadBuffer
        self.wideBuffers = wideBuffers
        self.compactBuffers = compactBuffers
        self.wideIndices = wideIndices
        self.compactIndices = compactIndices
        self.lutTexture = lutTexture
        self.blendPipeline = blendPipeline
        self.rotationPipeline = rotationPipeline
        self.pinchBasePipeline = pinchBasePipeline
        self.pinchMeshPipeline = pinchMeshPipeline
        self.pinchOffscreenBasePipeline = pinchOffscreenBasePipeline
        self.pinchOffscreenMeshPipeline = pinchOffscreenMeshPipeline
        self.blitPipeline = blitPipeline
    }

    func clear() {
        artwork = nil
        previousArtwork = nil
        pool.removeAll()
        cachedBlurKernel = nil
        cachedBlurSigma = -1
        cachedPostBlurKernel = nil
        cachedPostBlurSigma = -1
    }

    func install(_ pixels: [UInt8]) {
        guard pixels.count == 128 * 128 * 4 else { return }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: 128,
            height: 128,
            mipmapped: false
        )
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            failed = true
            return
        }
        pixels.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            texture.replace(
                region: MTLRegionMake2D(0, 0, 128, 128),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: 512
            )
        }
        let hadPrevious = artwork != nil
        previousArtwork = artwork
        artwork = texture
        if hadPrevious {
            frame.beginCrossfade()
            let next = Int.random(in: 0..<4)
            meshVariant = next >= meshVariant ? next + 1 : next
        } else {
            frame.transition = 1
        }
    }

    private func target(width: Int, height: Int, format: MTLPixelFormat, slot: Int) -> (any MTLTexture)? {
        let w = max(16, width)
        let h = max(16, height)
        let key = SIMD3(w, h, slot)
        used.insert(key)
        if let existing = pool[key], existing.pixelFormat == format {
            return existing
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format,
            width: w,
            height: h,
            mipmapped: false
        )
        descriptor.storageMode = .private
        descriptor.usage = format == .rgba16Float ? [.renderTarget, .shaderRead, .shaderWrite] : [.renderTarget, .shaderRead]
        let created = device.makeTexture(descriptor: descriptor)
        pool[key] = created
        return created
    }

    private func makeEncoder(
        command: any MTLCommandBuffer,
        texture: any MTLTexture,
        pipeline: any MTLRenderPipelineState
    ) -> (any MTLRenderCommandEncoder)? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        return encoder
    }

    private func blurKernel(for sigma: Float) -> MPSImageGaussianBlur? {
        guard sigma >= 0.5 else { return nil }
        let quantized = (sigma * 4.0).rounded() / 4.0
        if quantized == cachedBlurSigma, let cachedBlurKernel {
            return cachedBlurKernel
        }
        let kernel = MPSImageGaussianBlur(device: device, sigma: quantized)
        kernel.edgeMode = .clamp
        cachedBlurSigma = quantized
        cachedBlurKernel = kernel
        return kernel
    }

    private func postBlurKernel(for sigma: Float) -> MPSImageGaussianBlur? {
        guard sigma >= 0.5 else { return nil }
        let quantized = (sigma * 4.0).rounded() / 4.0
        if quantized == cachedPostBlurSigma, let cachedPostBlurKernel {
            return cachedPostBlurKernel
        }
        let kernel = MPSImageGaussianBlur(device: device, sigma: quantized)
        kernel.edgeMode = .clamp
        cachedPostBlurSigma = quantized
        cachedPostBlurKernel = kernel
        return kernel
    }

    func draw(_ view: MTKView, suppressBlur: Bool = false) {
        guard let drawable = view.currentDrawable else { return }
        _ = render(to: drawable.texture, suppressBlur: suppressBlur, drawable: drawable)
    }

    @discardableResult
    func render(
        to destination: any MTLTexture,
        suppressBlur: Bool = false,
        drawable: (any CAMetalDrawable)? = nil
    ) -> (any MTLCommandBuffer)? {
        guard let artwork, !failed, slots.wait(timeout: .now()) == .success else { return nil }
        var submitted = false
        defer { if !submitted { slots.signal() } }
        guard let command = queue.makeCommandBuffer() else { return nil }

        used.removeAll(keepingCapacity: true)
        var uniforms = frame.encodeUniforms()

        // Pass 1: TextureBlender (only active during 0.8s cover crossfade)
        let sourceTexture: any MTLTexture
        if let previousArtwork, frame.textureTransitionMix < 0.999 {
            guard let blended = target(width: 128, height: 128, format: .rgba16Float, slot: 0),
                  let encoder = makeEncoder(command: command, texture: blended, pipeline: blendPipeline) else {
                failed = true
                return nil
            }
            encoder.setVertexBuffer(quadBuffer, offset: 0, index: 0)
            uniforms.withUnsafeBytes { raw in
                encoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 1)
            }
            encoder.setFragmentTexture(artwork, index: 0)
            encoder.setFragmentTexture(previousArtwork, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            encoder.endEncoding()
            sourceTexture = blended
        } else {
            previousArtwork = nil
            sourceTexture = artwork
        }

        // Pass 2: RotatingArtworkRenderer (4x downsampled 3-instance cover rotation + spectrum FX)
        let downW = max(16, Int((Double(destination.width) / Double(NativeAppleBackdropFrame.downsampleFactor)).rounded()))
        let downH = max(16, Int((Double(destination.height) / Double(NativeAppleBackdropFrame.downsampleFactor)).rounded()))
        guard let rotated = target(width: downW, height: downH, format: .rgba16Float, slot: 1),
              let rotEncoder = makeEncoder(command: command, texture: rotated, pipeline: rotationPipeline) else {
            failed = true
            return nil
        }
        rotEncoder.setVertexBuffer(quadBuffer, offset: 0, index: 0)
        uniforms.withUnsafeBytes { raw in
            rotEncoder.setVertexBytes(raw.baseAddress!, length: raw.count, index: 1)
            rotEncoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 1)
        }
        rotEncoder.setFragmentTexture(sourceTexture, index: 0)
        rotEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: 3)
        rotEncoder.endEncoding()

        // Gaussian blur (sigma = blurRadius * displayScale / 4)
        var finalSource: any MTLTexture = rotated
        if !suppressBlur, let kernel = blurKernel(for: frame.sigma),
           let blurred = target(width: downW, height: downH, format: .rgba16Float, slot: 2) {
            kernel.encode(commandBuffer: command, sourceTexture: rotated, destinationTexture: blurred)
            finalSource = blurred
        }

        // Pass 3 & 4: PinchRenderer (subdivided mesh warp with optional half-res soft post-blur + blit)
        let meshBuffer = frame.wide ? wideBuffers[meshVariant] : compactBuffers[meshVariant]
        let indexBuffer = frame.wide ? wideIndices : compactIndices

        if !suppressBlur, let postKernel = postBlurKernel(for: frame.postPinchSigma) {
            let pinchW = max(16, (destination.width + 1) / 2)
            let pinchH = max(16, (destination.height + 1) / 2)
            guard let pinchRaw = target(width: pinchW, height: pinchH, format: .rgba16Float, slot: 3),
                  let pinchSoft = target(width: pinchW, height: pinchH, format: .rgba16Float, slot: 4),
                  let pinchEncoder = makeEncoder(command: command, texture: pinchRaw, pipeline: pinchOffscreenBasePipeline) else {
                failed = true
                return nil
            }
            pinchEncoder.setVertexBuffer(quadBuffer, offset: 0, index: 0)
            uniforms.withUnsafeBytes { raw in
                pinchEncoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 1)
            }
            pinchEncoder.setFragmentTexture(finalSource, index: 0)
            pinchEncoder.setFragmentTexture(lutTexture, index: 1)
            pinchEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)

            pinchEncoder.setRenderPipelineState(pinchOffscreenMeshPipeline)
            pinchEncoder.setVertexBuffer(meshBuffer, offset: 0, index: 0)
            uniforms.withUnsafeBytes { raw in
                pinchEncoder.setVertexBytes(raw.baseAddress!, length: raw.count, index: 1)
            }
            pinchEncoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: indexBuffer.length / MemoryLayout<UInt16>.stride,
                indexType: .uint16,
                indexBuffer: indexBuffer,
                indexBufferOffset: 0
            )
            pinchEncoder.endEncoding()

            postKernel.encode(commandBuffer: command, sourceTexture: pinchRaw, destinationTexture: pinchSoft)

            guard let blitEncoder = makeEncoder(command: command, texture: destination, pipeline: blitPipeline) else {
                failed = true
                return nil
            }
            blitEncoder.setVertexBuffer(quadBuffer, offset: 0, index: 0)
            blitEncoder.setFragmentTexture(pinchSoft, index: 0)
            blitEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            blitEncoder.endEncoding()
        } else {
            guard let outEncoder = makeEncoder(command: command, texture: destination, pipeline: pinchBasePipeline) else {
                failed = true
                return nil
            }
            outEncoder.setVertexBuffer(quadBuffer, offset: 0, index: 0)
            uniforms.withUnsafeBytes { raw in
                outEncoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 1)
            }
            outEncoder.setFragmentTexture(finalSource, index: 0)
            outEncoder.setFragmentTexture(lutTexture, index: 1)
            outEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)

            outEncoder.setRenderPipelineState(pinchMeshPipeline)
            outEncoder.setVertexBuffer(meshBuffer, offset: 0, index: 0)
            uniforms.withUnsafeBytes { raw in
                outEncoder.setVertexBytes(raw.baseAddress!, length: raw.count, index: 1)
            }
            outEncoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: indexBuffer.length / MemoryLayout<UInt16>.stride,
                indexType: .uint16,
                indexBuffer: indexBuffer,
                indexBufferOffset: 0
            )
            outEncoder.endEncoding()
        }

        if pool.count > used.count {
            pool = pool.filter { used.contains($0.key) }
        }

        if let drawable { command.present(drawable) }
        command.addCompletedHandler { [weak self, slots] result in
            slots.signal()
            if result.status == .error {
                Task { @MainActor in self?.failed = true }
            }
        }
        submitted = true
        command.commit()
        return command
    }

    private static func makeVertexDescriptor() -> MTLVertexDescriptor {
        let descriptor = MTLVertexDescriptor()
        descriptor.attributes[0].format = .float4
        descriptor.attributes[0].offset = 0
        descriptor.attributes[0].bufferIndex = 0

        descriptor.attributes[1].format = .float2
        descriptor.attributes[1].offset = 16
        descriptor.attributes[1].bufferIndex = 0

        descriptor.attributes[2].format = .float4
        descriptor.attributes[2].offset = 32
        descriptor.attributes[2].bufferIndex = 0

        descriptor.attributes[3].format = .float4
        descriptor.attributes[3].offset = 48
        descriptor.attributes[3].bufferIndex = 0

        descriptor.layouts[0].stride = 64
        descriptor.layouts[0].stepFunction = .perVertex
        return descriptor
    }

    private static func appendVertex(
        into array: inout [Float],
        px: Float, py: Float,
        u: Float, v: Float,
        fx: Float, fy: Float,
        tx: Float, ty: Float
    ) {
        array.append(contentsOf: [px, py, 0, 1, u, v, 0, 0, fx, fy, 0, 1, tx, ty, 0, 1])
    }

    private static func makeQuadBuffer(device: any MTLDevice) -> (any MTLBuffer)? {
        var vertices: [Float] = []
        vertices.reserveCapacity(6 * 16)
        // Triangle 1: BL, BR, TL; Triangle 2: BR, TR, TL (Metal NDC +Y up, UV +V down).
        appendVertex(into: &vertices, px: -1, py: -1, u: 0, v: 1, fx: -1, fy: -1, tx: -1, ty: -1)
        appendVertex(into: &vertices, px:  1, py: -1, u: 1, v: 1, fx:  1, fy: -1, tx:  1, ty: -1)
        appendVertex(into: &vertices, px: -1, py:  1, u: 0, v: 0, fx: -1, fy:  1, tx: -1, ty:  1)

        appendVertex(into: &vertices, px:  1, py: -1, u: 1, v: 1, fx:  1, fy: -1, tx:  1, ty: -1)
        appendVertex(into: &vertices, px:  1, py:  1, u: 1, v: 0, fx:  1, fy:  1, tx:  1, ty:  1)
        appendVertex(into: &vertices, px: -1, py:  1, u: 0, v: 0, fx: -1, fy:  1, tx: -1, ty:  1)
        return device.makeBuffer(bytes: vertices, length: vertices.count * MemoryLayout<Float>.stride)
    }

    private static func makeMeshBuffer(device: any MTLDevice, pair: NativeAppleBackdropMeshAsset.Pair) -> (any MTLBuffer)? {
        guard let fromSub = NativeAppleBackdropMeshAsset.subdividedGrid(
            points: pair.from.points,
            side: pair.side,
            levels: NativeAppleBackdropMeshAsset.subdivisionLevel,
            relaxFolds: true
        ), let toSub = NativeAppleBackdropMeshAsset.subdividedGrid(
            points: pair.to.points,
            side: pair.side,
            levels: NativeAppleBackdropMeshAsset.subdivisionLevel,
            relaxFolds: true
        ), fromSub.side == toSub.side else {
            return nil
        }
        let subSide = fromSub.side
        let n = subSide + 1
        let denom = Float(subSide)
        var vertices: [Float] = []
        vertices.reserveCapacity(n * n * 16)
        for iy in 0..<n {
            let v = Float(iy) / denom
            for ix in 0..<n {
                let u = Float(ix) / denom
                let k = iy * n + ix
                let fp = fromSub.points[k]
                let tp = toSub.points[k]
                appendVertex(
                    into: &vertices,
                    px: u, py: v,
                    u: u, v: 1.0 - v,
                    fx: 2.0 * fp.x - 1.0, fy: 2.0 * fp.y - 1.0,
                    tx: 2.0 * tp.x - 1.0, ty: 2.0 * tp.y - 1.0
                )
            }
        }
        return device.makeBuffer(bytes: vertices, length: vertices.count * MemoryLayout<Float>.stride)
    }

    private static func makeGridIndices(device: any MTLDevice, side: Int) -> (any MTLBuffer)? {
        let n = side + 1
        var indices: [UInt16] = []
        indices.reserveCapacity(side * side * 6)
        for y in 0..<side {
            for x in 0..<side {
                let i = UInt16(y * n + x)
                let j = i + UInt16(n)
                indices.append(contentsOf: [i, i + 1, j, i + 1, j + 1, j])
            }
        }
        return device.makeBuffer(bytes: indices, length: indices.count * MemoryLayout<UInt16>.stride)
    }
}
