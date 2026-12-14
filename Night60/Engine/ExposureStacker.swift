import Foundation
import Metal
import CoreVideo
import CoreGraphics
import UIKit

/// GPU-accelerated 32-bit floating-point frame stacker using Metal.
/// Accumulates long-exposure frames in linear light and produces both live preview
/// updates and the final full-resolution UIImage.
final class ExposureStacker {
    private struct ResolveParams {
        var frameCount: UInt32
        var gain: Float
        var isTrails: UInt32
    }

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let clearPipeline: MTLComputePipelineState
    private let nightPipeline: MTLComputePipelineState
    private let trailsPipeline: MTLComputePipelineState
    private let resolvePipeline: MTLComputePipelineState
    private var textureCache: CVMetalTextureCache?

    private var accumTexture: MTLTexture?
    private var outputTexture: MTLTexture?
    private(set) var frameCount: Int = 0
    private(set) var width: Int = 0
    private(set) var height: Int = 0

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let clearFn = library.makeFunction(name: "clearAccumulation"),
              let nightFn = library.makeFunction(name: "accumulateNight"),
              let trailsFn = library.makeFunction(name: "accumulateTrails"),
              let resolveFn = library.makeFunction(name: "resolveOutput") else {
            return nil
        }

        do {
            self.device = device
            self.commandQueue = commandQueue
            self.clearPipeline = try device.makeComputePipelineState(function: clearFn)
            self.nightPipeline = try device.makeComputePipelineState(function: nightFn)
            self.trailsPipeline = try device.makeComputePipelineState(function: trailsFn)
            self.resolvePipeline = try device.makeComputePipelineState(function: resolveFn)
        } catch {
            print("ExposureStacker: Failed to compile Metal pipelines: \(error)")
            return nil
        }

        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
    }

    /// Resets accumulation state for a new exposure.
    func reset() {
        frameCount = 0
        width = 0
        height = 0
        accumTexture = nil
        outputTexture = nil
    }

    /// Ensures the internal accumulation & output textures match the incoming frame dimensions.
    private func prepareTexturesIfNeeded(width: Int, height: Int) -> Bool {
        if self.width == width, self.height == height, accumTexture != nil, outputTexture != nil {
            return true
        }

        let accumDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba32Float,
            width: width,
            height: height,
            mipmapped: false
        )
        accumDesc.usage = [.shaderRead, .shaderWrite]
        accumDesc.storageMode = .private

        let outDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        outDesc.usage = [.shaderRead, .shaderWrite]
        outDesc.storageMode = .shared

        guard let newAccum = device.makeTexture(descriptor: accumDesc),
              let newOut = device.makeTexture(descriptor: outDesc) else {
            return false
        }

        self.width = width
        self.height = height
        self.accumTexture = newAccum
        self.outputTexture = newOut
        self.frameCount = 0

        // Clear the newly allocated accumulation texture
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return false
        }
        encoder.setComputePipelineState(clearPipeline)
        encoder.setTexture(newAccum, index: 0)
        dispatchThreads(encoder: encoder, pipeline: clearPipeline, width: width, height: height)
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        return true
    }

    /// Adds a camera frame (`kCVPixelFormatType_32BGRA`) to the GPU accumulation buffer.
    /// Returns the updated stacked frame count.
    @discardableResult
    func accumulate(pixelBuffer: CVPixelBuffer, mode: CaptureMode) -> Int {
        guard let textureCache else { return frameCount }

        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        guard prepareTexturesIfNeeded(width: w, height: h),
              let accumTexture else {
            return frameCount
        }

        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            w,
            h,
            0,
            &cvTexture
        )

        guard status == kCVReturnSuccess,
              let cvTex = cvTexture,
              let inputTexture = CVMetalTextureGetTexture(cvTex),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return frameCount
        }

        let pipeline = (mode == .trails) ? trailsPipeline : nightPipeline
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(inputTexture, index: 0)
        encoder.setTexture(accumTexture, index: 1)
        dispatchThreads(encoder: encoder, pipeline: pipeline, width: w, height: h)
        encoder.endEncoding()

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        frameCount += 1
        return frameCount
    }

    /// Resolves the accumulated buffer into a UIImage with the given exposure boost (in EV)
    /// and orientation.
    func resolveImage(
        mode: CaptureMode,
        brightnessBoostEV: Double,
        orientation: UIImage.Orientation
    ) -> UIImage? {
        guard frameCount > 0,
              let accumTexture,
              let outputTexture,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return nil
        }

        let gain = Float(pow(2.0, brightnessBoostEV))
        var params = ResolveParams(
            frameCount: UInt32(frameCount),
            gain: gain,
            isTrails: (mode == .trails) ? 1 : 0
        )

        encoder.setComputePipelineState(resolvePipeline)
        encoder.setTexture(accumTexture, index: 0)
        encoder.setTexture(outputTexture, index: 1)
        encoder.setBytes(&params, length: MemoryLayout<ResolveParams>.stride, index: 0)
        dispatchThreads(encoder: encoder, pipeline: resolvePipeline, width: width, height: height)
        encoder.endEncoding()

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        return makeUIImage(from: outputTexture, orientation: orientation)
    }

    private func dispatchThreads(
        encoder: MTLComputeCommandEncoder,
        pipeline: MTLComputePipelineState,
        width: Int,
        height: Int
    ) {
        let w = pipeline.threadExecutionWidth
        let h = max(1, pipeline.maxTotalThreadsPerThreadgroup / w)
        let threadsPerThreadgroup = MTLSize(width: w, height: h, depth: 1)
        let threadsPerGrid = MTLSize(width: width, height: height, depth: 1)
        encoder.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerThreadgroup)
    }

    private func makeUIImage(from texture: MTLTexture, orientation: UIImage.Orientation) -> UIImage? {
        let w = texture.width
        let h = texture.height
        let bytesPerRow = w * 4
        let totalBytes = bytesPerRow * h

        var pixelData = Data(count: totalBytes)
        pixelData.withUnsafeMutableBytes { ptr in
            guard let baseAddress = ptr.baseAddress else { return }
            texture.getBytes(
                baseAddress,
                bytesPerRow: bytesPerRow,
                from: MTLRegionMake2D(0, 0, w, h),
                mipmapLevel: 0
            )
        }

        guard let provider = CGDataProvider(data: pixelData as CFData) else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )

        guard let cgImage = CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) else {
            return nil
        }

        return UIImage(cgImage: cgImage, scale: 1.0, orientation: orientation)
    }
}
