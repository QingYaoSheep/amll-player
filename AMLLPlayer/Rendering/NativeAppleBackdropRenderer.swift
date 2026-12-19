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

    static func load(from url: URL) throws -> Self {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Self.self, from: data)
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

    private var artwork: (any MTLTexture)?
    private var previousArtwork: (any MTLTexture)?
    private var meshVariant = Int.random(in: 0..<5)
    private var pool: [SIMD3<Int>: any MTLTexture] = [:]
    private var used = Set<SIMD3<Int>>()
    private let slots = DispatchSemaphore(value: 2)
    private var cachedBlurSigma: Float = -1
    private var cachedBlurKernel: MPSImageGaussianBlur?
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
            format: .rgba8Unorm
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

        guard let quadBuffer = Self.makeQuadBuffer(device: device),
              let wideIndices = Self.makeGridIndices(device: device, side: 8),
              let compactIndices = Self.makeGridIndices(device: device, side: 5) else {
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
    }

    func clear() {
        artwork = nil
        previousArtwork = nil
        pool.removeAll()
        cachedBlurKernel = nil
        cachedBlurSigma = -1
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
            guard let blended = target(width: 128, height: 128, format: .rgba8Unorm, slot: 0),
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

        if pool.count > used.count {
            pool = pool.filter { used.contains($0.key) }
        }

        // Pass 3: PinchRenderer (base LUT quad eliminates compact[4] edge gaps, then exact original mesh warp)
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

        let meshBuffer = frame.wide ? wideBuffers[meshVariant] : compactBuffers[meshVariant]
        let indexBuffer = frame.wide ? wideIndices : compactIndices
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
        let count = (pair.side + 1) * (pair.side + 1)
        guard pair.from.points.count == count, pair.to.points.count == count else { return nil }
        var vertices: [Float] = []
        vertices.reserveCapacity(count * 16)
        let n = pair.side + 1
        let denom = Float(pair.side)
        for iy in 0..<n {
            let v = Float(iy) / denom
            for ix in 0..<n {
                let u = Float(ix) / denom
                let k = iy * n + ix
                let fp = pair.from.points[k]
                let tp = pair.to.points[k]
                guard fp.count == 2, tp.count == 2 else { return nil }
                appendVertex(
                    into: &vertices,
                    px: u, py: v,
                    u: u, v: 1.0 - v,
                    fx: 2.0 * fp[0] - 1.0, fy: 2.0 * fp[1] - 1.0,
                    tx: 2.0 * tp[0] - 1.0, ty: 2.0 * tp[1] - 1.0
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
