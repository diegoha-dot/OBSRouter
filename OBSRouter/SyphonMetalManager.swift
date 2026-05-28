import Foundation
import Metal
import Syphon

class SyphonMetalManager {
    static let shared = SyphonMetalManager()
    
    private var server: SyphonMetalServer?
    private let device = MetalVideoEngine.shared.device
    private let commandQueue = MetalVideoEngine.shared.commandQueue
    
    var isEnabled: Bool = false {
        didSet {
            if isEnabled {
                startServer()
            } else {
                stopServer()
            }
        }
    }
    
    private init() {
        setupFrameObserver()
    }
    
    private func setupFrameObserver() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onNewFrame),
            name: NSNotification.Name("ForceUpdateProgram"),
            object: nil
        )
    }
    
    @objc private func onNewFrame() {
        guard isEnabled, let server = server else { return }
        guard let canvasTexture = MetalVideoEngine.shared.canvasTexture else { return }
        
        let width = canvasTexture.width
        let height = canvasTexture.height
        
        // Crear commandBuffer
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        
        // Publicar con el parámetro corregido: "on:" en lugar de "onCommandBuffer:"
        server.publishFrameTexture(
            canvasTexture,
            on: commandBuffer,
            imageRegion: NSMakeRect(0, 0, CGFloat(width), CGFloat(height)),
            flipped: false
        )
        
        commandBuffer.commit()
    }
    
    private func startServer() {
        guard server == nil else { return }
        
        server = SyphonMetalServer(name: "OBSSwitcher Output", device: device, options: nil)
        print("✅ Syphon Metal Server activado: OBSSwitcher Output")
    }
    
    private func stopServer() {
        server?.stop()
        server = nil
        print("❌ Syphon Metal Server desactivado")
    }
}
