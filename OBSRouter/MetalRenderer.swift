import Foundation
import Metal
import MetalPerformanceShaders
import CoreVideo
import CoreImage

final class MetalRenderer {
    static let shared = MetalRenderer()
    
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    private let ciContext: CIContext
    
    private let canvasWidth: Int
    private let canvasHeight: Int
    
    private var textureCache: CVMetalTextureCache?
    private var mpsImageScale: MPSImageBilinearScale?
    
    private var crossfadePipelineState: MTLComputePipelineState?
    
    init(canvasWidth: Int = 1920, canvasHeight: Int = 1080) {
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Metal no disponible en este sistema")
        }
        self.device = device
        
        guard let queue = device.makeCommandQueue() else {
            fatalError("No se pudo crear Metal Command Queue")
        }
        self.commandQueue = queue
        
        self.ciContext = CIContext(mtlDevice: device, options: [
            .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
            .highQualityDownsample: false,
            .outputPremultiplied: false,
            .cacheIntermediates: false
        ])
        
        var textureCache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
        self.textureCache = textureCache
        
        self.mpsImageScale = MPSImageBilinearScale(device: device)
        
        setupCrossfadePipeline()
    }
    
    private func setupCrossfadePipeline() {
        guard let library = device.makeDefaultLibrary() else {
            // print("❌ No se pudo crear Metal library")
            return
        }
        
        guard let kernel = library.makeFunction(name: "crossfade") else {
            // print("❌ No se encontró la función 'crossfade' en scale.metal")
            return
        }
        
        do {
            crossfadePipelineState = try device.makeComputePipelineState(function: kernel)
            // print("✅ Crossfade pipeline creado")
        } catch {
            // print("❌ Error creando crossfade pipeline: \(error)")
        }
    }
    
    func crossfade(_ from: CVPixelBuffer?, _ to: CVPixelBuffer?, progress: Float) -> CVPixelBuffer? {
        guard let from = from, let to = to else { return from ?? to }
        
        let width = CVPixelBufferGetWidth(from)
        let height = CVPixelBufferGetHeight(from)
        
        guard width == canvasWidth, height == canvasHeight else {
            // print("⚠️ Crossfade: buffers no escalados. Esperando 1920x1080")
            return from
        }
        
        guard let pipeline = crossfadePipelineState,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let textureCache = textureCache else {
            return from
        }
        
        // Crear textura from
        var fromTexRef: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache,
            from, nil, .bgra8Unorm,
            width, height, 0, &fromTexRef)
        
        // Crear textura to
        var toTexRef: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache,
            to, nil, .bgra8Unorm,
            width, height, 0, &toTexRef)
        
        // Crear buffer destino
        let resultBuffer = createPixelBuffer(width: width, height: height)
        var resultTexRef: CVMetalTexture?
        if let resultBuffer = resultBuffer {
            CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault, textureCache,
                resultBuffer, nil, .bgra8Unorm,
                width, height, 0, &resultTexRef)
        }
        
        // ← CORREGIDO: unwrap con guard let
        guard let fromTexture = fromTexRef.flatMap({ CVMetalTextureGetTexture($0) }),
              let toTexture = toTexRef.flatMap({ CVMetalTextureGetTexture($0) }),
              let resultTexture = resultTexRef.flatMap({ CVMetalTextureGetTexture($0) }) else {
            commandBuffer.commit()
            return from
        }
        
        guard let computeEncoder = commandBuffer.makeComputeCommandEncoder() else {
            commandBuffer.commit()
            return from
        }
        
        computeEncoder.setComputePipelineState(pipeline)
        computeEncoder.setTexture(fromTexture, index: 0)
        computeEncoder.setTexture(toTexture, index: 1)
        computeEncoder.setTexture(resultTexture, index: 2)
        
        var blendFactor = progress
        computeEncoder.setBytes(&blendFactor, length: MemoryLayout<Float>.size, index: 0)
        
        let threadGroupSize = MTLSize(width: 16, height: 16, depth: 1)
        let threadGroups = MTLSize(
            width: (width + threadGroupSize.width - 1) / threadGroupSize.width,
            height: (height + threadGroupSize.height - 1) / threadGroupSize.height,
            depth: 1
        )
        
        computeEncoder.dispatchThreadgroups(threadGroups, threadsPerThreadgroup: threadGroupSize)
        computeEncoder.endEncoding()
        
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        
        return resultBuffer
    }
    
    func scalePixelBuffer(_ sourceBuffer: CVPixelBuffer, to destinationBuffer: CVPixelBuffer) {
        let sourceWidth = CVPixelBufferGetWidth(sourceBuffer)
        let sourceHeight = CVPixelBufferGetHeight(sourceBuffer)
        
        if sourceWidth == canvasWidth && sourceHeight == canvasHeight {
            copyPixelBufferGPU(sourceBuffer, to: destinationBuffer)
            return
        }
        
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let textureCache = textureCache,
              let scaler = mpsImageScale else {
            fallbackScale(sourceBuffer, to: destinationBuffer)
            return
        }
        
        var srcTexRef: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache,
            sourceBuffer, nil, .bgra8Unorm,
            sourceWidth, sourceHeight, 0, &srcTexRef)
        
        guard let srcTexRef = srcTexRef,
              let sourceTexture = CVMetalTextureGetTexture(srcTexRef) else {
            commandBuffer.commit()
            return
        }
        
        var dstTexRef: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache,
            destinationBuffer, nil, .bgra8Unorm,
            canvasWidth, canvasHeight, 0, &dstTexRef)
        
        guard let dstTexRef = dstTexRef,
              let destTexture = CVMetalTextureGetTexture(dstTexRef) else {
            commandBuffer.commit()
            return
        }
        
        let scale = max(Double(canvasWidth)/Double(sourceWidth),
                        Double(canvasHeight)/Double(sourceHeight))
        let sw = Int(Double(sourceWidth) * scale)
        let sh = Int(Double(sourceHeight) * scale)
        let ox = (canvasWidth - sw) / 2
        let oy = (canvasHeight - sh) / 2
        
        if ox >= 0, oy >= 0 {
            let tempDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: sw, height: sh,
                mipmapped: false)
            tempDesc.usage = [.shaderRead, .shaderWrite]
            tempDesc.storageMode = .private
            
            if let tempTexture = device.makeTexture(descriptor: tempDesc) {
                scaler.encode(commandBuffer: commandBuffer,
                              sourceTexture: sourceTexture,
                              destinationTexture: tempTexture)
                
                if let blit = commandBuffer.makeBlitCommandEncoder() {
                    blit.copy(from: tempTexture,
                              sourceSlice: 0, sourceLevel: 0,
                              sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                              sourceSize: MTLSize(width: sw, height: sh, depth: 1),
                              to: destTexture,
                              destinationSlice: 0, destinationLevel: 0,
                              destinationOrigin: MTLOrigin(x: ox, y: oy, z: 0))
                    blit.endEncoding()
                }
                commandBuffer.commit()
                return
            }
        }
        
        scaler.encode(commandBuffer: commandBuffer,
                      sourceTexture: sourceTexture,
                      destinationTexture: destTexture)
        commandBuffer.commit()
    }
    
    private func copyPixelBufferGPU(_ source: CVPixelBuffer, to destination: CVPixelBuffer) {
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let textureCache = textureCache else { return }
        
        var srcTexRef: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache,
            source, nil, .bgra8Unorm,
            canvasWidth, canvasHeight, 0, &srcTexRef)
        
        var dstTexRef: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache,
            destination, nil, .bgra8Unorm,
            canvasWidth, canvasHeight, 0, &dstTexRef)
        
        guard let srcTexRef = srcTexRef, let dstTexRef = dstTexRef,
              let srcTex = CVMetalTextureGetTexture(srcTexRef),
              let dstTex = CVMetalTextureGetTexture(dstTexRef),
              let blit = commandBuffer.makeBlitCommandEncoder() else {
            commandBuffer.commit()
            return
        }
        
        blit.copy(from: srcTex,
                  sourceSlice: 0, sourceLevel: 0,
                  sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: canvasWidth, height: canvasHeight, depth: 1),
                  to: dstTex,
                  destinationSlice: 0, destinationLevel: 0,
                  destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        commandBuffer.commit()
    }
    
    private func fallbackScale(_ sourceBuffer: CVPixelBuffer, to destinationBuffer: CVPixelBuffer) {
        let sourceImage = CIImage(cvPixelBuffer: sourceBuffer)
        let scale = max(CGFloat(canvasWidth)/CGFloat(CVPixelBufferGetWidth(sourceBuffer)),
                        CGFloat(canvasHeight)/CGFloat(CVPixelBufferGetHeight(sourceBuffer)))
        let sw = CGFloat(CVPixelBufferGetWidth(sourceBuffer)) * scale
        let sh = CGFloat(CVPixelBufferGetHeight(sourceBuffer)) * scale
        let ox = (CGFloat(canvasWidth) - sw) / 2.0
        let oy = (CGFloat(canvasHeight) - sh) / 2.0
        
        let scaledImage = sourceImage
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: ox, y: oy))
        
        clearPixelBuffer(destinationBuffer)
        
        ciContext.render(scaledImage, to: destinationBuffer,
                        bounds: CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight),
                        colorSpace: CGColorSpaceCreateDeviceRGB())
    }
    
    func createCGImage(from pixelBuffer: CVPixelBuffer) -> CGImage? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        return ciContext.createCGImage(ciImage, from: ciImage.extent)
    }
    
    private func clearPixelBuffer(_ buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        if let ptr = CVPixelBufferGetBaseAddress(buffer) {
            memset(ptr, 0, CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer))
        }
    }
    
    func createPixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferBytesPerRowAlignmentKey: 64
        ]
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                           kCVPixelFormatType_32BGRA, attrs as CFDictionary,
                           &pixelBuffer)
        return pixelBuffer
    }
    func createThumbnail(from pixelBuffer: CVPixelBuffer, maxSize: Int = 320) -> CGImage? {
        let sourceImage = CIImage(cvPixelBuffer: pixelBuffer)
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let scale = min(CGFloat(maxSize) / CGFloat(width), CGFloat(maxSize) / CGFloat(height))
        let scaledImage = sourceImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return ciContext.createCGImage(scaledImage, from: scaledImage.extent)
    }
    func textureFromPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> MTLTexture? {
        guard let cache = textureCache else { return nil }
        
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        
        var metalTexture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, cache,
            pixelBuffer, nil, .bgra8Unorm,
            width, height, 0, &metalTexture)
        
        guard let metalTexture = metalTexture else { return nil }
        return CVMetalTextureGetTexture(metalTexture)
    }
}
