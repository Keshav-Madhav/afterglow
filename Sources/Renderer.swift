import Metal
import QuartzCore
import simd

/// Must match `Uniforms` in Shaders.metal, field for field.
struct Uniforms {
    var colorA = SIMD4<Float>(repeating: 1), colorB = SIMD4<Float>(repeating: 1)
    var notch = SIMD4<Float>.zero
    var size = SIMD2<Float>(1, 1)
    var scale: Float = 2
    var time: Float = 0
    var head: Float = 0, arc: Float = 0.5, light: Float = 1, volume: Float = 0.7
    var travel: Float = 0.5
    var band: Float = 0
    var bass: Float = 0, swell: Float = 0
    var coverAlpha: Float = 0
    var coverMix: Float = 1
    var aspectOld: Float = 1, aspectNew: Float = 1
    var coverBrightness: Float = 1
    var rimAlpha: Float = 1
    var thickness: Float = 20
    var glow: Float = 0.6
    var parallax: Float = 0.013
    var titleShade: Float = 0
    var opening: Float = 0, openingWide: Float = 0
    var notchOpen: Float = 0
    var lyricShade: Float = 0
}

/// One album cover, ready to draw.
final class Cover {
    let sharp, soft, haze, depth: MTLTexture
    let aspect: Float
    init(sharp: MTLTexture, soft: MTLTexture, haze: MTLTexture, depth: MTLTexture, aspect: Float) {
        self.sharp = sharp; self.soft = soft; self.haze = haze; self.depth = depth; self.aspect = aspect
    }
}

final class Renderer {
    static let format = MTLPixelFormat.bgra8Unorm
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    let blur: MTLComputePipelineState
    private let blank: Cover

    init(shaderSource: String) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw Failure("This Mac has no Metal device.")
        }
        self.device = device
        self.queue = queue
        let library = try device.makeLibrary(source: shaderSource, options: nil)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "fullscreen")
        d.fragmentFunction = library.makeFunction(name: "frame")
        d.colorAttachments[0].pixelFormat = Renderer.format
        pipeline = try device.makeRenderPipelineState(descriptor: d)
        blur = try device.makeComputePipelineState(function: library.makeFunction(name: "blurPass")!)

        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        let black = device.makeTexture(descriptor: t)!
        black.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8](arrayLiteral: 0, 0, 0, 255), bytesPerRow: 4)
        blank = Cover(sharp: black, soft: black, haze: black, depth: black, aspect: 1)
    }

    func encode(_ u: Uniforms, old: Cover?, new: Cover?, into target: MTLTexture, buffer: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var u = u
        let a = old ?? new ?? blank, b = new ?? blank
        u.aspectOld = a.aspect
        u.aspectNew = b.aspect
        e.setRenderPipelineState(pipeline)
        e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        for (i, t) in [a.sharp, a.soft, a.haze, a.depth, b.sharp, b.soft, b.haze, b.depth].enumerated() {
            e.setFragmentTexture(t, index: i)
        }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }
}

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}
