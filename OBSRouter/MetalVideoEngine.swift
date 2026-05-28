import Foundation
import Metal
import CoreVideo
import Combine

class MetalVideoEngine: ObservableObject {
    static let shared = MetalVideoEngine()
    
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    private(set) var canvasTexture: MTLTexture?
    
    private var textureCache: CVMetalTextureCache?
    
    private init() {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Metal not available")
        }
        self.device = device
        self.commandQueue = device.makeCommandQueue()!
        
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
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
