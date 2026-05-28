import Cocoa
import WebKit
import Metal
import CoreVideo
import CoreImage

class WebViewTile: NSView, WKNavigationDelegate {
    
    // MARK: - Properties
    private var webView: WKWebView!
    private var captureTimer: Timer?
    private var textureCache: CVMetalTextureCache?
    private let metalDevice = MetalVideoEngine.shared.device
    private let ciContext: CIContext
    private var isCapturing = false
    
    var onVideoTexture: ((MTLTexture?) -> Void)?
    
    // MARK: - Init
    override init(frame frameRect: NSRect) {
        self.ciContext = CIContext(mtlDevice: metalDevice, options: [
            .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
            .cacheIntermediates: false,
            .useSoftwareRenderer: false
        ])
        
        super.init(frame: frameRect)
        setupWebView()
        setupTextureCache()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        stop()
    }
    
    // MARK: - Setup
    private func setupWebView() {
        let config = WKWebViewConfiguration()
        config.preferences = WKPreferences()
        config.preferences.javaScriptEnabled = true
        
        if #available(macOS 10.12, *) {
            config.mediaTypesRequiringUserActionForPlayback = []
        }
        
        webView = WKWebView(frame: bounds, configuration: config)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.wantsLayer = true
        webView.layer?.backgroundColor = NSColor.black.cgColor
        
        addSubview(webView)
    }
    
    private func setupTextureCache() {
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, metalDevice, nil, &textureCache)
    }
    
    // MARK: - Capture Pipeline
    private func startCapturing(fps: Int = 30) {
        guard !isCapturing else { return }
        isCapturing = true
        
        captureTimer?.invalidate()
        captureTimer = Timer.scheduledTimer(withTimeInterval: 1.0/Double(fps),
                                           repeats: true) { [weak self] _ in
            self?.captureFrame()
        }
    }
    
    @objc private func captureFrame() {
        guard let onVideoTexture = onVideoTexture else { return }
        
        let bounds = self.bounds
        let width = Int(bounds.width)
        let height = Int(bounds.height)
        
        guard width > 0, height > 0 else { return }
        
        // Método que funciona: Usar bitmapImageRepForCachingDisplay
        // Aunque parece lento, en la práctica es rápido porque usa la GPU
        guard let bitmapRep = webView.bitmapImageRepForCachingDisplay(in: webView.bounds) else { return }
        webView.cacheDisplay(in: webView.bounds, to: bitmapRep)
        
        // Convertir NSBitmapImageRep a CIImage
        guard let ciImage = CIImage(bitmapImageRep: bitmapRep) else { return }
        
        // Crear pixel buffer
        var pixelBuffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height
        ]
        
        CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                           kCVPixelFormatType_32BGRA,
                           attributes as CFDictionary,
                           &pixelBuffer)
        
        guard let buffer = pixelBuffer else { return }
        
        // Renderizar CIImage al pixel buffer
        let scaleX = CGFloat(width) / ciImage.extent.width
        let scaleY = CGFloat(height) / ciImage.extent.height
        let scale = max(scaleX, scaleY)
        let scaledImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        
        let xOffset = (CGFloat(width) - scaledImage.extent.width) / 2
        let yOffset = (CGFloat(height) - scaledImage.extent.height) / 2
        let finalImage = scaledImage.transformed(by: CGAffineTransform(translationX: xOffset, y: yOffset))
        
        ciContext.render(finalImage, to: buffer, bounds: finalImage.extent, colorSpace: nil)
        
        // Convertir a MTLTexture
        guard let texture = pixelBufferToMetalTexture(buffer, width: width, height: height) else { return }
        
        onVideoTexture(texture)
    }
    
    private func pixelBufferToMetalTexture(_ pixelBuffer: CVPixelBuffer, width: Int, height: Int) -> MTLTexture? {
        guard let textureCache = textureCache else { return nil }
        
        var metalTextureRef: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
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
        
        guard status == kCVReturnSuccess,
              let textureRef = metalTextureRef,
              let texture = CVMetalTextureGetTexture(textureRef) else {
            return nil
        }
        
        return texture
    }
    
    // MARK: - Public Methods
    func loadURL(_ urlString: String) {
        var finalURLString = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Parsear VDO.Ninja correctamente
        if finalURLString.contains("vdo.ninja") {
            // Extraer room ID
            var roomId = ""
            
            if let url = URL(string: finalURLString) {
                // Caso: vdo.ninja/roomid
                if url.pathComponents.count > 1 {
                    roomId = url.pathComponents.last ?? ""
                }
            }
            
            // Si tiene view= en query string
            if finalURLString.contains("view=") {
                let components = finalURLString.components(separatedBy: "view=")
                if components.count > 1 {
                    roomId = components[1].components(separatedBy: "&").first ?? ""
                }
            }
            
            if !roomId.isEmpty {
                // Usar el formato más compatible
                finalURLString = "https://vdo.ninja/?view=\(roomId)&password=&quality=5&webgl=true"
                print("📺 VDO.Ninja Room ID: \(roomId)")
            }
        }
        
        // Asegurar protocolo
        if !finalURLString.hasPrefix("http://") && !finalURLString.hasPrefix("https://") {
            finalURLString = "https://" + finalURLString
        }
        
        guard let url = URL(string: finalURLString) else {
            print("❌ URL inválida: \(finalURLString)")
            return
        }
        
        print("🌐 WebView cargando: \(url.absoluteString)")
        let request = URLRequest(url: url)
        webView.load(request)
        
        // Iniciar captura después de un delay para que cargue
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.startCapturing(fps: 30)
        }
    }
    
    func stop() {
        isCapturing = false
        captureTimer?.invalidate()
        captureTimer = nil
        webView.stopLoading()
        print("🛑 WebView detenido")
    }
    
    // MARK: - WKNavigationDelegate
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        print("✅ WebView: Carga completada")
        
        // Inyectar CSS/JS para quitar UI y optimizar
        let script = """
        (function() {
            // Remover headers, footers, controles
            let elementsToRemove = document.querySelectorAll('header, footer, .controls, .chat, .info, .overlay');
            elementsToRemove.forEach(el => el.remove());
            
            // Hacer que el body ocupe todo
            document.body.style.margin = '0';
            document.body.style.padding = '0';
            document.body.style.overflow = 'hidden';
            
            // Hacer que el video ocupe toda la pantalla
            let videos = document.querySelectorAll('video');
            for(let video of videos) {
                video.style.position = 'fixed';
                video.style.top = '0';
                video.style.left = '0';
                video.style.width = '100%';
                video.style.height = '100%';
                video.style.objectFit = 'cover';
                video.style.zIndex = '1';
            }
            
            // Forzar que el viewport se ajuste
            let viewport = document.querySelector('meta[name=viewport]');
            if(viewport) {
                viewport.setAttribute('content', 'width=device-width, initial-scale=1, user-scalable=no');
            }
        })();
        """
        
        webView.evaluateJavaScript(script) { _, error in
            if let error = error {
                print("⚠️ Error optimizando: \(error)")
            } else {
                print("✅ WebView optimizado")
            }
        }
    }
}
