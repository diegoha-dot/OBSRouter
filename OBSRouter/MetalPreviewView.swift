import Cocoa
import MetalKit

class MetalPreviewView: MTKView, MTKViewDelegate {
    private var currentTexture: MTLTexture?
    private var renderPipelineState: MTLRenderPipelineState?
    
    override init(frame frameRect: CGRect, device: MTLDevice?) {
        super.init(frame: frameRect, device: device ?? MetalVideoEngine.shared.device)
        setup()
    }
    
    required init(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }
    
    private func setup() {
        delegate = self
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        framebufferOnly = false
        enableSetNeedsDisplay = true
        
        setupPipeline()
    }
    
    private func setupPipeline() {
        guard let device = device,
              let library = device.makeDefaultLibrary(),
              let vertexFunc = library.makeFunction(name: "vertex_main"),
              let fragmentFunc = library.makeFunction(name: "fragment_main") else { return }
        
        let pipelineDesc = MTLRenderPipelineDescriptor()
        pipelineDesc.vertexFunction = vertexFunc
        pipelineDesc.fragmentFunction = fragmentFunc
        pipelineDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
        
        renderPipelineState = try? device.makeRenderPipelineState(descriptor: pipelineDesc)
    }
    
    func updateTexture(_ texture: MTLTexture) {
        currentTexture = texture
        DispatchQueue.main.async {
            self.draw()
        }
    }
    
    func clearTexture() {
        currentTexture = nil
        DispatchQueue.main.async {
            self.draw()
        }
    }
    
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    
    func draw(in view: MTKView) {
        guard let drawable = currentDrawable,
              let pipelineState = renderPipelineState,
              let commandBuffer = MetalVideoEngine.shared.commandQueue.makeCommandBuffer(),
              let renderPassDescriptor = currentRenderPassDescriptor else {
            return
        }
        
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            return
        }
        
        encoder.setRenderPipelineState(pipelineState)
        
        if let texture = currentTexture {
            encoder.setFragmentTexture(texture, index: 0)
        }
        
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
