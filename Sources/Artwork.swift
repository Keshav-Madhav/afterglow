import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import Metal
import MetalKit
import Vision

/// Turns cover art into textures. Everything happens on this Mac.
final class ArtworkLoader {
    private let renderer: Renderer
    private let context: CIContext
    private let space = CGColorSpace(name: CGColorSpace.displayP3)!

    init(renderer: Renderer) {
        self.renderer = renderer
        context = CIContext(mtlDevice: renderer.device)
    }

    /// Slow (a few hundred ms). Call it off the main thread.
    func load(_ data: Data) -> (cover: Cover, palette: Palette)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let raw = CGImageSourceCreateImageAtIndex(source, 0, nil), raw.width > 8, raw.height > 8 else { return nil }
        return load(raw)
    }

    func load(_ raw: CGImage) -> (cover: Cover, palette: Palette)? {
        // Players hand out covers of 300-1200 px. Enlarge small ones once, properly, instead of
        // letting the GPU stretch them on every frame.
        var image = CIImage(cgImage: raw)
        let height = CGFloat(raw.height)
        let target = min(2048, max(height, 1600))
        if target != height {
            let f = CIFilter.bicubicScaleTransform()      // Lanczos draws dark halos around hard edges
            f.inputImage = image.clampedToExtent()
            f.scale = Float(target / height)
            f.aspectRatio = 1
            f.parameterB = 0.2
            f.parameterC = 0.4
            let box = CGRect(x: 0, y: 0, width: (CGFloat(raw.width) * target / height).rounded(), height: target)
            image = (f.outputImage ?? image).cropped(to: box)
            if height < 250 {                               // a thumbnail: soft is better than blocky
                image = image.clampedToExtent().applyingGaussianBlur(sigma: target / height * 0.45).cropped(to: box)
            }
        }
        guard let big = context.createCGImage(image, from: image.extent, format: .BGRA8, colorSpace: space) else { return nil }
        let options: [MTKTextureLoader.Option: Any] = [
            .SRGB: false, .generateMipmaps: true, .origin: MTKTextureLoader.Origin.topLeft,
            .textureUsage: MTLTextureUsage.shaderRead.rawValue, .textureStorageMode: MTLStorageMode.private.rawValue,
        ]
        guard let sharp = try? MTKTextureLoader(device: renderer.device).newTexture(cgImage: big, options: options),
              let soft = blurred(sharp, height: 512, sigma: 6),
              let haze = blurred(sharp, height: 192, sigma: 10),
              let depth = depthMap(raw) else { return nil }
        context.clearCaches()
        let cover = Cover(sharp: sharp, soft: soft, haze: haze, depth: depth, aspect: Float(big.width) / Float(big.height))
        return (cover, Palette(image: raw))
    }

    private func blurred(_ src: MTLTexture, height: Int, sigma: Float) -> MTLTexture? {
        let width = max(1, src.width * height / src.height)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        guard let half = renderer.device.makeTexture(descriptor: d), let out = renderer.device.makeTexture(descriptor: d),
              let buffer = renderer.queue.makeCommandBuffer(), let e = buffer.makeComputeCommandEncoder() else { return nil }
        e.setComputePipelineState(renderer.blur)
        let mip = max(0, log2(Float(src.height) / Float(height)))
        for (from, to, params) in [(src, half, SIMD4<Float>(1, 0, sigma, mip)), (half, out, SIMD4<Float>(0, 1, sigma, 0))] {
            var p = params
            e.setTexture(from, index: 0)
            e.setTexture(to, index: 1)
            e.setBytes(&p, length: MemoryLayout.size(ofValue: p), index: 0)
            e.dispatchThreads(MTLSize(width: width, height: height, depth: 1),
                              threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        }
        e.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        return out
    }

    /// White = near. The subject is found with Apple's on-device Vision model; a cover without a
    /// clear subject gets a soft bulge in the middle instead.
    private func depthMap(_ image: CGImage) -> MTLTexture? {
        let h = 256, w = max(1, image.width * h / image.height)
        // (set one by one: Swift 6.2, as in Xcode 26, can't see the gradient's properties through a `with` helper)
        let gradient = CIFilter.radialGradient()
        gradient.center = CGPoint(x: w / 2, y: h / 2)
        gradient.radius0 = 0
        gradient.radius1 = Float(h) * 0.62
        gradient.color0 = .white
        gradient.color1 = .black
        var map = gradient.outputImage!
        let box = CGRect(x: 0, y: 0, width: w, height: h)

        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        if (try? handler.perform([request])) != nil, let found = request.results?.first,
           let mask = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler) {
            var m = CIImage(cvPixelBuffer: mask)
            m = m.transformed(by: CGAffineTransform(scaleX: box.width / m.extent.width, y: box.height / m.extent.height))
            let grey = CIFilter.colorMatrix()          // the mask has one channel; copy it to all three
            grey.inputImage = m
            grey.rVector = CIVector(x: 1, y: 0, z: 0, w: 0)
            grey.gVector = CIVector(x: 1, y: 0, z: 0, w: 0)
            grey.bVector = CIVector(x: 1, y: 0, z: 0, w: 0)
            // Blurred on purpose: a soft edge bends the picture instead of tearing it.
            map = (grey.outputImage ?? m).clampedToExtent().applyingGaussianBlur(sigma: 15)
        }
        guard let cg = context.createCGImage(map.cropped(to: box), from: box, format: .BGRA8,
                                             colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!) else { return nil }
        return try? MTKTextureLoader(device: renderer.device).newTexture(cgImage: cg, options: [
            .SRGB: false, .origin: MTKTextureLoader.Origin.topLeft])
    }
}
