import CoreImage
import Foundation
import VideoToolbox

/// Makes a small cover four times larger with Apple's on-device super-resolution. Nothing leaves this Mac;
/// macOS fetches Apple's model for it once, the first time it is needed.
enum Upscaler {
    private static let context = CIContext()
    private static var asked = false

    /// Takes a second or two. nil when this Mac can't, or the model is not there yet.
    static func enlarge(_ image: CGImage) -> CGImage? {
        guard #available(macOS 26.0, *), VTSuperResolutionScalerConfiguration.isSupported, (96...1100).contains(image.width), (96...1100).contains(image.height),
              let c = VTSuperResolutionScalerConfiguration(frameWidth: image.width, frameHeight: image.height, scaleFactor: 4, inputType: .image,
                                                           usePrecomputedFlow: false, qualityPrioritization: .normal, revision: VTSuperResolutionScalerConfiguration.defaultRevision)
        else { return nil }
        guard c.configurationModelStatus == .ready else {
            if !asked { asked = true; c.downloadConfigurationModel { _ in } }
            return nil
        }
        func buffer(_ attributes: [String: Any], _ k: Int) -> CVPixelBuffer? {
            let wanted = attributes[kCVPixelBufferPixelFormatTypeKey as String]
            let format = (wanted as? NSNumber) ?? (wanted as? [NSNumber])?.first ?? NSNumber(value: kCVPixelFormatType_64RGBAHalf)
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, image.width * k, image.height * k, format.uint32Value, attributes as CFDictionary, &b)
            return b
        }
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        guard let from = buffer(c.sourcePixelBufferAttributes, 1), let to = buffer(c.destinationPixelBufferAttributes, 4),
              let a = VTFrameProcessorFrame(buffer: from, presentationTimeStamp: .zero), let b = VTFrameProcessorFrame(buffer: to, presentationTimeStamp: .zero),
              let work = VTSuperResolutionScalerParameters(sourceFrame: a, previousFrame: nil, previousOutputFrame: nil, opticalFlow: nil, submissionMode: .random, destinationFrame: b)
        else { return nil }
        context.render(CIImage(cgImage: image), to: from, bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height), colorSpace: space)
        let p = VTFrameProcessor(), done = DispatchSemaphore(value: 0)
        guard (try? p.startSession(configuration: c)) != nil else { return nil }
        defer { p.endSession() }
        var failed = false
        p.process(parameters: work) { _, error in failed = error != nil; done.signal() }
        guard done.wait(timeout: .now() + 20) == .success, !failed else { return nil }
        let big = CIImage(cvPixelBuffer: to, options: [.colorSpace: space])
        return context.createCGImage(big, from: big.extent, format: .RGBA8, colorSpace: space)
    }
}
