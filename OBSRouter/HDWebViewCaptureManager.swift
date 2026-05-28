import Cocoa
import WebKit
import ScreenCaptureKit
import Metal
import CoreVideo

@available(macOS 12.3, *)
class HDWebViewCaptureManager: NSObject {
    
    // MARK: - Singleton
    static let shared = HDWebViewCaptureManager()
    
    // MARK: - Properties
    private var offscreenWindow: NSWindow?
    private var webView: WKWebView?
    private var captureEngine: SCStream?
    private var textureCache: CVMetalTextureCache?
    private let metalDevice = MetalVideoEngine.shared.device
    
    var onVideoTexture: ((MTLTexture?) -> Void)?
    
    private var targetResolution: CGSize = CGSize(width: 1920, height: 1080)
    private var isCapturing = false
    
    // MARK: - Init
    private override init() {
        super.init()
        setupTextureCache()
        setupOffscreenWindow()
    }
    
    private func setupTextureCache() {
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, metalDevice, nil, &textureCache)
    }
    
    private func setupOffscreenWindow() {
        let windowRect = NSRect(x: 0, y: 0, width: targetResolution.width, height: targetResolution.height)
        offscreenWindow = NSWindow(
            contentRect: windowRect,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        offscreenWindow?.isOpaque = true
        offscreenWindow?.backgroundColor = .black
        offscreenWindow?.alphaValue = 0.0
        offscreenWindow?.setIsVisible(false)
        offscreenWindow?.level = .statusBar
    }
    
    // MARK: - Public Methods
    func loadURL(_ urlString: String, resolution: CGSize = CGSize(width: 1920, height: 1080)) {
        print("📥 loadURL llamado: \(urlString)")
        
        guard let window = offscreenWindow else {
            print("❌ offscreenWindow es nil")
            return
        }
        
        targetResolution = resolution
        
        // Parsear URL
        var finalURLString = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if finalURLString.contains("vdo.ninja") {
            var roomId = ""
            var password = ""
            
            if finalURLString.contains("view=") {
                let components = finalURLString.components(separatedBy: "view=")
                if components.count > 1 {
                    roomId = components[1].components(separatedBy: "&").first ?? ""
                }
                if finalURLString.contains("password=") {
                    let passComponents = finalURLString.components(separatedBy: "password=")
                    if passComponents.count > 1 {
                        password = passComponents[1].components(separatedBy: "&").first ?? ""
                    }
                }
            }
            
            if roomId.isEmpty, let url = URL(string: finalURLString) {
                let components = url.pathComponents
                if components.count > 1 {
                    roomId = components.last ?? ""
                }
            }
            
            if !roomId.isEmpty {
                let finalPassword = password.isEmpty ? "guest" : password
                finalURLString = "https://vdo.ninja/?view=\(roomId)&password=\(finalPassword)&quality=5&webgl=true"
                print("📺 VDO.Ninja URL final: \(finalURLString)")
            }
        }
        
        if !finalURLString.hasPrefix("http://") && !finalURLString.hasPrefix("https://") {
            finalURLString = "https://" + finalURLString
        }
        
        guard let url = URL(string: finalURLString) else {
            print("❌ URL inválida")
            return
        }
        
        // Configurar WebView
        let config = WKWebViewConfiguration()
        config.preferences.javaScriptEnabled = true
        if #available(macOS 10.12, *) {
            config.mediaTypesRequiringUserActionForPlayback = []
        }
        
        offscreenWindow?.setContentSize(resolution)
        
        webView = WKWebView(frame: NSRect(origin: .zero, size: resolution), configuration: config)
        webView?.navigationDelegate = self
        webView?.wantsLayer = true
        
        // Forzar aceleración GPU a través del layer (no directamente en WKWebView)
        webView?.layer?.isOpaque = true
        webView?.layer?.drawsAsynchronously = true
        
        window.contentView = webView
        
        print("🌐 Cargando URL: \(url.absoluteString)")
        webView?.load(URLRequest(url: url))
    }
    
    func stop() {
        print("🛑 stop llamado")
        Task {
            do {
                try await captureEngine?.stopCapture()
            } catch {
                print("❌ Error deteniendo captura: \(error)")
            }
            captureEngine = nil
            isCapturing = false
        }
        webView?.stopLoading()
        webView = nil
        offscreenWindow?.contentView = nil
        offscreenWindow?.setIsVisible(false)
    }
    
    // MARK: - Private Methods
    private func startCapture() {
        guard !isCapturing, let window = offscreenWindow else {
            print("❌ No se puede iniciar captura: isCapturing=\(isCapturing), window=\(offscreenWindow != nil)")
            return
        }
        
        window.setIsVisible(true)
        window.alphaValue = 0.01
        window.orderFront(nil)
        
        print("📸 Iniciando captura para ventana ID: \(window.windowNumber)")
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            Task {
                await self?.setupScreenCapture()
            }
        }
    }
    
    private func setupScreenCapture() async {
        guard let window = offscreenWindow else { return }
        
        do {
            let shareableContent = try await SCShareableContent.current
            
            guard let captureWindow = shareableContent.windows.first(where: { $0.windowID == UInt32(window.windowNumber) }) else {
                print("❌ Ventana no encontrada. WindowNumber: \(window.windowNumber)")
                print("📋 Ventanas disponibles:")
                for w in shareableContent.windows {
                    print("   - ID: \(w.windowID), Title: \(w.title ?? "sin título")")
                }
                return
            }
            
            print("✅ Ventana encontrada: \(captureWindow.windowID)")
            
            let filter = SCContentFilter(desktopIndependentWindow: captureWindow)
            let config = SCStreamConfiguration()
            config.width = Int(targetResolution.width)
            config.height = Int(targetResolution.height)
            config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            config.pixelFormat = kCVPixelFormatType_32BGRA
            
            captureEngine = SCStream(filter: filter, configuration: config, delegate: self)
            try captureEngine?.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
            try await captureEngine?.startCapture()
            
            isCapturing = true
            print("✅ ScreenCaptureKit iniciado correctamente")
            
        } catch {
            print("❌ Error en setupScreenCapture: \(error)")
        }
    }
    
    private func pixelBufferToMetalTexture(_ pixelBuffer: CVPixelBuffer) -> MTLTexture? {
        guard let textureCache = textureCache else { return nil }
        
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        
        var metalTextureRef: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            width,
            height,
            0,
            &metalTextureRef
        )
        
        guard let textureRef = metalTextureRef,
              let texture = CVMetalTextureGetTexture(textureRef) else {
            return nil
        }
        
        return texture
    }
}

// MARK: - WKNavigationDelegate
@available(macOS 12.3, *)
extension HDWebViewCaptureManager: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        print("✅ WebView cargado correctamente")
        
        let script = """
        (function() {
            // Remover UI innecesaria
            document.querySelectorAll('header, footer, .controls, .chat, .info, .overlay').forEach(el => el.remove());
            
            // Configurar todos los videos
            let videos = document.querySelectorAll('video');
            for(let video of videos) {
                video.style.position = 'fixed';
                video.style.top = '0';
                video.style.left = '0';
                video.style.width = '100%';
                video.style.height = '100%';
                video.style.objectFit = 'cover';
                video.autoplay = true;
                video.playsInline = true;
                video.muted = false;
            }
            
            // Configurar body
            document.body.style.margin = '0';
            document.body.style.padding = '0';
            document.body.style.overflow = 'hidden';
            document.documentElement.style.margin = '0';
            document.documentElement.style.padding = '0';
            document.documentElement.style.overflow = 'hidden';
            
            // Forzar redraw
            window.dispatchEvent(new Event('resize'));
        })();
        """
        
        webView.evaluateJavaScript(script) { _, error in
            if let error = error {
                print("⚠️ JS Error: \(error)")
            } else {
                print("✅ WebView optimizado, iniciando captura...")
                self.startCapture()
            }
        }
    }
    
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        print("❌ WebView error: \(error)")
    }
    
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        print("❌ WebView provisional error: \(error)")
    }
}

// MARK: - SCStreamDelegate
@available(macOS 12.3, *)
extension HDWebViewCaptureManager: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        print("❌ Stream error: \(error)")
        isCapturing = false
    }
}

// MARK: - SCStreamOutput
@available(macOS 12.3, *)
extension HDWebViewCaptureManager: SCStreamOutput {
    func stream(_ stream: SCStream, didOutput sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let texture = pixelBufferToMetalTexture(pixelBuffer) else {
            print("❌ No se pudo obtener textura del pixel buffer")
            return
        }
        
        print("🎬 Frame capturado: \(texture.width)x\(texture.height)")
        
        DispatchQueue.main.async {
            self.onVideoTexture?(texture)
            print("✅ Textura enviada a callback")
        }
    }
}
