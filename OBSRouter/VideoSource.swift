import Foundation
import AVFoundation
import CoreVideo
import Metal
import Combine

enum SourceType {
    case empty
    case webcam
    case captureCard
    case ndi
}

class VideoSource: NSObject, ObservableObject {
    let id: Int
    @Published var name: String
    @Published var type: SourceType = .empty
    @Published var deviceID: String?
    @Published var captureSession: AVCaptureSession?
    @Published var lastPixelBuffer: CVPixelBuffer?
    @Published var currentTexture: MTLTexture?
    @Published var isRunning: Bool = false
    @Published var currentFPS: Double = 0
    
    @Published var ndiSourceName: String?
    
    private var frameCount: Int = 0
    private var lastFPSTime: TimeInterval = 0
    private var textureCache: CVMetalTextureCache?
    
    override init() {
        self.id = 0
        self.name = "Input"
        super.init()
        setupTextureCache()
    }
    
    init(id: Int) {
        self.id = id
        self.name = "Input \(id + 1)"
        super.init()
        setupTextureCache()
    }
    
    private func setupTextureCache() {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
    }
    
    private func textureFromPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> MTLTexture? {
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
    
    func assign(device: AVCaptureDevice) {
        release()
        
        self.deviceID = device.uniqueID
        self.name = device.localizedName
        self.type = .captureCard
        
        let session = AVCaptureSession()
        session.sessionPreset = .high
        
        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) {
                session.addInput(input)
            }
            
            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.setSampleBufferDelegate(self, queue: DispatchQueue(label: "video.queue.\(id)"))
            output.alwaysDiscardsLateVideoFrames = true
            
            if session.canAddOutput(output) {
                session.addOutput(output)
            }
            
            DispatchQueue.global(qos: .userInitiated).async {
                session.startRunning()
            }
            
            self.captureSession = session
            self.isRunning = true
            
        } catch {
            print("Error creating capture session: \(error)")
        }
    }
    
    func release() {
        captureSession?.stopRunning()
        captureSession = nil
        isRunning = false
        lastPixelBuffer = nil
        currentTexture = nil
        deviceID = nil
        type = .empty
        name = "Input \(id + 1)"
        frameCount = 0
        lastFPSTime = 0
        currentFPS = 0
    }
    
    private func updateFPS() {
        let now = CACurrentMediaTime()
        frameCount += 1
        
        if lastFPSTime == 0 {
            lastFPSTime = now
            return
        }
        
        if now - lastFPSTime >= 1.0 {
            let fps = Double(frameCount) / (now - lastFPSTime)
            DispatchQueue.main.async {
                self.currentFPS = fps
            }
            frameCount = 0
            lastFPSTime = now
        }
    }
}

extension VideoSource: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        
        updateFPS()
        
        let texture = textureFromPixelBuffer(pixelBuffer)
        
        DispatchQueue.main.async {
            self.lastPixelBuffer = pixelBuffer
            self.currentTexture = texture
        }
    }
}
