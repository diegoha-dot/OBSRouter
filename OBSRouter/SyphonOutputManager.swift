import Foundation
import Metal
import CoreVideo
import Syphon

final class SyphonOutputManager {
    private var server: SyphonMetalServer?
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private var name: String
    private var isRunning: Bool = false
    private var publishTexture: MTLTexture?
    
    init(name: String, device: MTLDevice, commandQueue: MTLCommandQueue) {
        self.name = name
        self.device = device
        self.commandQueue = commandQueue
    }
    
    func start() -> Bool {
        guard !isRunning else { return true }
        
        server = SyphonMetalServer(name: name, device: device, options: nil)
        guard let server else {
            print("❌ Error iniciando Syphon: \(name)")
            return false
        }
        
        isRunning = true
        print("✅ Syphon iniciado: \(server.name ?? name)")
        return true
    }
    
    func send(texture sourceTexture: MTLTexture) {
        guard isRunning, let server else { return }
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        guard let textureToPublish = textureForPublishing(matching: sourceTexture) else { return }
        
        if let blitEncoder = commandBuffer.makeBlitCommandEncoder() {
            blitEncoder.copy(
                from: sourceTexture,
                sourceSlice: 0,
                sourceLevel: 0,
                sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                sourceSize: MTLSize(width: sourceTexture.width, height: sourceTexture.height, depth: 1),
                to: textureToPublish,
                destinationSlice: 0,
                destinationLevel: 0,
                destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
            )
            blitEncoder.endEncoding()
        }
        
        server.publishFrameTexture(
            textureToPublish,
            on: commandBuffer,
            imageRegion: NSRect(x: 0, y: 0, width: sourceTexture.width, height: sourceTexture.height),
            flipped: false
        )
        
        commandBuffer.commit()
    }
    
    func stop() {
        guard isRunning else { return }
        server?.stop()
        server = nil
        publishTexture = nil
        isRunning = false
        print("🛑 Syphon detenido: \(name)")
    }
    
    func updateName(_ newName: String) {
        name = newName
        server?.name = newName
        print("📝 Syphon nombre actualizado a: \(newName)")
    }
    
    private func textureForPublishing(matching sourceTexture: MTLTexture) -> MTLTexture? {
        if let publishTexture,
           publishTexture.width == sourceTexture.width,
           publishTexture.height == sourceTexture.height,
           publishTexture.pixelFormat == sourceTexture.pixelFormat {
            return publishTexture
        }
        
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: sourceTexture.pixelFormat,
            width: sourceTexture.width,
            height: sourceTexture.height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        
        publishTexture = device.makeTexture(descriptor: descriptor)
        publishTexture?.label = "Syphon publish texture - \(name)"
        return publishTexture
    }
}
