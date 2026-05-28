import Foundation
import Metal
import CoreVideo

class NDIOutputManager {
    private let ndi: NDIBridge
    private let name: String
    private var isRunning: Bool = false
    private let frameRate: Int32 = 30
    private let textureCache: CVMetalTextureCache?
    private let commandQueue: MTLCommandQueue?
    
    init(name: String) {
        self.name = name
        self.ndi = NDIBridge()
        
        let device = MetalVideoEngine.shared.device
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        self.textureCache = cache
        self.commandQueue = device.makeCommandQueue()
    }
    
    func start() -> Bool {
        guard !isRunning else { return true }
        
        print("NDIOutputManager.start() - Iniciando NDI para: \(name)")
        
        let success = ndi.start(withName: name, frameRate: Int(frameRate))
        print("NDI start result: \(success)")
        
        if success {
            isRunning = true
            print("✅ NDI iniciado: \(name)")
        } else {
            print("❌ Error iniciando NDI: \(name)")
            print("   Posibles causas:")
            print("   1. libndi.dylib no está cargado")
            print("   2. NDI SDK no está instalado")
            print("   3. El nombre ya está en uso")
        }
        return success
    }
    
    func send(pixelBuffer: CVPixelBuffer) {
        guard isRunning else { return }
        ndi.sendVideo(pixelBuffer)
    }
    
    func send(texture: MTLTexture) {
        guard isRunning else { return }
        guard let pixelBuffer = textureToPixelBuffer(texture) else { return }
        ndi.sendVideo(pixelBuffer)
    }
    
    func stop() {
        guard isRunning else { return }
        ndi.stop()
        isRunning = false
        print("🛑 NDI detenido: \(name)")
    }
    
    func updateName(_ newName: String) {
        print("📝 NDI nombre actualizado a: \(newName)")
        // Nota: Para cambiar el nombre en NDI habría que reiniciar
    }
    
    private func textureToPixelBuffer(_ texture: MTLTexture) -> CVPixelBuffer? {
        let width = texture.width
        let height = texture.height
        
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferBytesPerRowAlignmentKey: 64
        ]
        
        var pixelBuffer: CVPixelBuffer?
        let createStatus = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        
        guard createStatus == kCVReturnSuccess,
              let pixelBuffer,
              let textureCache,
              let commandQueue else {
            return nil
        }
        
        var destinationTextureRef: CVMetalTexture?
        let textureStatus = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            width,
            height,
            0,
            &destinationTextureRef
        )
        
        guard textureStatus == kCVReturnSuccess,
              let destinationTextureRef,
              let destinationTexture = CVMetalTextureGetTexture(destinationTextureRef),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let blitEncoder = commandBuffer.makeBlitCommandEncoder() else {
            return nil
        }
        
        blitEncoder.copy(
            from: texture,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: destinationTexture,
            destinationSlice: 0,
            destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        blitEncoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        
        return pixelBuffer
    }
}
