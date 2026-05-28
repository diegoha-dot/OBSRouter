import Cocoa
import AVFoundation
import MetalKit
import Combine

// Clase personalizada para NSTextField con soporte para pegar
class PasteEnabledTextField: NSTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "v" {
            if let pasteboardString = NSPasteboard.general.string(forType: .string) {
                self.stringValue = pasteboardString
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
    
    override func becomeFirstResponder() -> Bool {
        return true
    }
}

class InputTileView: NSView, NSTextFieldDelegate {
    
    // MARK: - Properties
    private let index: Int
    private let source: VideoSource
    
    // UI Elements
    private var previewView: MetalPreviewView!
    private var nameLabel: NSTextField!
    private var sourcePopup: NSPopUpButton!
    private var nameTextField: NSTextField!
    private var ndiButton: NSButton!
    private var syphonButton: NSButton!
    private var ndiLed: NSView!
    private var syphonLed: NSView!
    private var cancellables = Set<AnyCancellable>()
    
    private var cameraManager = CameraManager()
    
    // WebView Properties (ScreenCaptureKit)
    private var hdCaptureManager: NSObject? // Cambiado a NSObject
    private var isWebViewActive: Bool = false
    private var webViewUrlField: PasteEnabledTextField!
    private var webViewControlButton: NSButton!
    
    // NDI Properties
    private var ndiManager: NDIOutputManager?
    private var isNdiActive: Bool = false {
        didSet {
            DispatchQueue.main.async {
                self.updateNDIButton()
            }
        }
    }
    
    // Syphon Properties
    private var syphonManager: SyphonOutputManager?
    private var isSyphonActive: Bool = false {
        didSet {
            DispatchQueue.main.async {
                self.updateSyphonButton()
            }
        }
    }
    
    // MARK: - Init
    init(index: Int, source: VideoSource, frame: NSRect) {
        self.index = index
        self.source = source
        super.init(frame: frame)
        setupUI()
        setupBindings()
        loadSavedName()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        ndiManager?.stop()
        syphonManager?.stop()
        stopWebView()
    }
    
    // MARK: - Persistencia del nombre
    private func loadSavedName() {
        let savedName = UserDefaults.standard.string(forKey: "inputName_\(index)") ?? "Cam\(index + 1)"
        nameTextField.stringValue = savedName
    }
    
    private func saveName() {
        UserDefaults.standard.set(nameTextField.stringValue, forKey: "inputName_\(index)")
        if isNdiActive {
            ndiManager?.updateName(nameTextField.stringValue)
        }
        if isSyphonActive {
            syphonManager?.updateName(nameTextField.stringValue)
        }
    }
    
    // MARK: - UI Setup
    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(red: 0.12, green: 0.12, blue: 0.12, alpha: 1).cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(red: 0.25, green: 0.25, blue: 0.25, alpha: 1).cgColor
        
        // "INPUT X" fijo arriba
        nameLabel = NSTextField(labelWithString: "INPUT \(index + 1)")
        nameLabel.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)
        nameLabel.textColor = NSColor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)
        
        // Preview Metal
        previewView = MetalPreviewView(frame: .zero, device: MetalVideoEngine.shared.device)
        previewView.translatesAutoresizingMaskIntoConstraints = false
        previewView.wantsLayer = true
        previewView.layer?.cornerRadius = 6
        previewView.layer?.masksToBounds = true
        addSubview(previewView)
        
        // Etiqueta Fuente
        let sourceLabel = NSTextField(labelWithString: "Fuente:")
        sourceLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        sourceLabel.textColor = NSColor(red: 0.7, green: 0.7, blue: 0.7, alpha: 1)
        sourceLabel.setContentHuggingPriority(.required, for: .vertical)
        sourceLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        sourceLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sourceLabel)
        
        // Selector de fuente
        sourcePopup = NSPopUpButton()
        sourcePopup.appearance = NSAppearance(named: .darkAqua)
        sourcePopup.addItem(withTitle: "Vacío")
        sourcePopup.isEnabled = false
        sourcePopup.target = self
        sourcePopup.action = #selector(sourceChanged)
        sourcePopup.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sourcePopup)
        
        // Forzar texto blanco en el botón
        sourcePopup.attributedTitle = NSAttributedString(
            string: "Vacío",
            attributes: [.foregroundColor: NSColor.white]
        )
        
        // WebView URL Label
        let urlLabel = NSTextField(labelWithString: "URL:")
        urlLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        urlLabel.textColor = NSColor(red: 0.7, green: 0.7, blue: 0.7, alpha: 1)
        urlLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(urlLabel)
        
        // WebView URL Field
        webViewUrlField = PasteEnabledTextField()
        webViewUrlField.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        webViewUrlField.textColor = NSColor.white
        webViewUrlField.backgroundColor = NSColor(red: 0.25, green: 0.25, blue: 0.25, alpha: 1)
        webViewUrlField.isBordered = true
        webViewUrlField.bezelStyle = .roundedBezel
        webViewUrlField.drawsBackground = true
        webViewUrlField.alignment = .left
        webViewUrlField.usesSingleLineMode = true
        webViewUrlField.cell?.usesSingleLineMode = true
        webViewUrlField.cell?.isScrollable = true
        webViewUrlField.translatesAutoresizingMaskIntoConstraints = false
        webViewUrlField.placeholderAttributedString = NSAttributedString(
            string: "https://vdo.ninja/?view=XXXXXXXX&password=XXXXX",
            attributes: [.foregroundColor: NSColor.lightGray]
        )
        webViewUrlField.stringValue = ""
        webViewUrlField.textColor = NSColor.white
        addSubview(webViewUrlField)
        
        // WebView Control Button (Cargar/Detener)
        webViewControlButton = NSButton()
        webViewControlButton.title = "Cargar"
        webViewControlButton.isBordered = false
        webViewControlButton.wantsLayer = true
        webViewControlButton.layer?.cornerRadius = 4
        webViewControlButton.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        webViewControlButton.translatesAutoresizingMaskIntoConstraints = false
        webViewControlButton.target = self
        webViewControlButton.action = #selector(toggleWebView)
        webViewControlButton.layer?.backgroundColor = NSColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1).cgColor
        webViewControlButton.attributedTitle = NSAttributedString(
            string: "Cargar",
            attributes: [.foregroundColor: NSColor.white]
        )
        addSubview(webViewControlButton)
        
        // Contenedor para la línea inferior (nombre + botones)
        let bottomLine = NSView()
        bottomLine.translatesAutoresizingMaskIntoConstraints = false
        bottomLine.wantsLayer = true
        bottomLine.layer?.backgroundColor = .clear
        addSubview(bottomLine)
        
        // Campo de nombre editable
        let nameFieldLabel = NSTextField(labelWithString: "")
        nameFieldLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        nameFieldLabel.textColor = NSColor(red: 0.7, green: 0.7, blue: 0.7, alpha: 1)
        nameFieldLabel.stringValue = "Nombre:"
        nameFieldLabel.sizeToFit()
        nameFieldLabel.translatesAutoresizingMaskIntoConstraints = false
        bottomLine.addSubview(nameFieldLabel)
        
        nameTextField = NSTextField()
        nameTextField.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        nameTextField.textColor = NSColor.white
        nameTextField.backgroundColor = NSColor(red: 0.25, green: 0.25, blue: 0.25, alpha: 1)
        nameTextField.isBordered = true
        nameTextField.bezelStyle = .roundedBezel
        nameTextField.drawsBackground = true
        nameTextField.alignment = .left
        nameTextField.usesSingleLineMode = true
        nameTextField.cell?.usesSingleLineMode = true
        nameTextField.cell?.isScrollable = true
        nameTextField.delegate = self
        nameTextField.target = self
        nameTextField.action = #selector(nameDidChange)
        nameTextField.translatesAutoresizingMaskIntoConstraints = false
        bottomLine.addSubview(nameTextField)
        
        // Contenedor NDI
        let ndiContainer = NSView()
        ndiContainer.translatesAutoresizingMaskIntoConstraints = false
        bottomLine.addSubview(ndiContainer)
        
        // Botón NDI
        ndiButton = NSButton()
        ndiButton.title = "NDI"
        ndiButton.bezelStyle = .rounded
        ndiButton.isBordered = false
        ndiButton.wantsLayer = true
        ndiButton.layer?.cornerRadius = 4
        ndiButton.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        ndiButton.translatesAutoresizingMaskIntoConstraints = false
        ndiButton.isEnabled = true
        ndiButton.target = self
        ndiButton.action = #selector(toggleNDI)
        
        ndiLed = NSView()
        ndiLed.wantsLayer = true
        ndiLed.layer?.cornerRadius = 4
        ndiLed.translatesAutoresizingMaskIntoConstraints = false
        
        ndiContainer.addSubview(ndiButton)
        ndiContainer.addSubview(ndiLed)
        
        // Contenedor SYPHON
        let syphonContainer = NSView()
        syphonContainer.translatesAutoresizingMaskIntoConstraints = false
        bottomLine.addSubview(syphonContainer)
        
        // Botón SYPHON
        syphonButton = NSButton()
        syphonButton.title = "SYPHON"
        syphonButton.bezelStyle = .rounded
        syphonButton.isBordered = false
        syphonButton.wantsLayer = true
        syphonButton.layer?.cornerRadius = 4
        syphonButton.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        syphonButton.translatesAutoresizingMaskIntoConstraints = false
        syphonButton.isEnabled = true
        syphonButton.target = self
        syphonButton.action = #selector(toggleSyphon)
        
        syphonLed = NSView()
        syphonLed.wantsLayer = true
        syphonLed.layer?.cornerRadius = 4
        syphonLed.translatesAutoresizingMaskIntoConstraints = false
        
        syphonContainer.addSubview(syphonButton)
        syphonContainer.addSubview(syphonLed)
        
        // Layout principal
        NSLayoutConstraint.activate([
            // INPUT X label
            nameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            
            // Preview (16:9)
            previewView.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 8),
            previewView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            previewView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            previewView.heightAnchor.constraint(equalTo: previewView.widthAnchor, multiplier: 9.0/16.0),
            
            // Fuente label
            sourceLabel.topAnchor.constraint(equalTo: previewView.bottomAnchor, constant: 12),
            sourceLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            sourceLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
            
            // Source popup
            sourcePopup.centerYAnchor.constraint(equalTo: sourceLabel.centerYAnchor),
            sourcePopup.leadingAnchor.constraint(equalTo: sourceLabel.trailingAnchor, constant: 8),
            sourcePopup.widthAnchor.constraint(equalToConstant: 150),
            sourcePopup.heightAnchor.constraint(equalToConstant: 28),
            
            // URL Label
            urlLabel.topAnchor.constraint(equalTo: sourcePopup.bottomAnchor, constant: 14),
            urlLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            
            // URL Field
            webViewUrlField.centerYAnchor.constraint(equalTo: urlLabel.centerYAnchor),
            webViewUrlField.leadingAnchor.constraint(equalTo: urlLabel.trailingAnchor, constant: 8),
            webViewUrlField.widthAnchor.constraint(equalToConstant: 250),
            webViewUrlField.heightAnchor.constraint(equalToConstant: 26),
            
            // Control Button
            webViewControlButton.centerYAnchor.constraint(equalTo: urlLabel.centerYAnchor),
            webViewControlButton.leadingAnchor.constraint(equalTo: webViewUrlField.trailingAnchor, constant: 8),
            webViewControlButton.widthAnchor.constraint(equalToConstant: 80),
            webViewControlButton.heightAnchor.constraint(equalToConstant: 26),
            
            // Bottom line
            bottomLine.topAnchor.constraint(equalTo: urlLabel.bottomAnchor, constant: 40),
            bottomLine.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            bottomLine.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            bottomLine.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            bottomLine.heightAnchor.constraint(equalToConstant: 34),
            
            // Campo nombre
            nameFieldLabel.centerYAnchor.constraint(equalTo: bottomLine.centerYAnchor),
            nameFieldLabel.leadingAnchor.constraint(equalTo: bottomLine.leadingAnchor),
            
            nameTextField.centerYAnchor.constraint(equalTo: bottomLine.centerYAnchor),
            nameTextField.leadingAnchor.constraint(equalTo: nameFieldLabel.trailingAnchor, constant: 6),
            nameTextField.widthAnchor.constraint(equalToConstant: 160),
            nameTextField.heightAnchor.constraint(equalToConstant: 26),
            
            // NDI Container
            ndiContainer.trailingAnchor.constraint(equalTo: syphonContainer.leadingAnchor, constant: -12),
            ndiContainer.centerYAnchor.constraint(equalTo: bottomLine.centerYAnchor),
            ndiContainer.widthAnchor.constraint(equalToConstant: 80),
            ndiContainer.heightAnchor.constraint(equalToConstant: 28),
            
            ndiButton.leadingAnchor.constraint(equalTo: ndiContainer.leadingAnchor),
            ndiButton.centerYAnchor.constraint(equalTo: ndiContainer.centerYAnchor),
            ndiButton.widthAnchor.constraint(equalToConstant: 70),
            ndiButton.heightAnchor.constraint(equalToConstant: 28),
            
            ndiLed.leadingAnchor.constraint(equalTo: ndiButton.trailingAnchor, constant: 6),
            ndiLed.centerYAnchor.constraint(equalTo: ndiContainer.centerYAnchor),
            ndiLed.widthAnchor.constraint(equalToConstant: 10),
            ndiLed.heightAnchor.constraint(equalToConstant: 10),
            ndiLed.trailingAnchor.constraint(equalTo: ndiContainer.trailingAnchor),
            
            // SYPHON Container
            syphonContainer.trailingAnchor.constraint(equalTo: bottomLine.trailingAnchor),
            syphonContainer.centerYAnchor.constraint(equalTo: bottomLine.centerYAnchor),
            syphonContainer.widthAnchor.constraint(equalToConstant: 80),
            syphonContainer.heightAnchor.constraint(equalToConstant: 28),
            
            syphonButton.leadingAnchor.constraint(equalTo: syphonContainer.leadingAnchor),
            syphonButton.centerYAnchor.constraint(equalTo: syphonContainer.centerYAnchor),
            syphonButton.widthAnchor.constraint(equalToConstant: 70),
            syphonButton.heightAnchor.constraint(equalToConstant: 28),
            
            syphonLed.leadingAnchor.constraint(equalTo: syphonButton.trailingAnchor, constant: 6),
            syphonLed.centerYAnchor.constraint(equalTo: syphonContainer.centerYAnchor),
            syphonLed.widthAnchor.constraint(equalToConstant: 10),
            syphonLed.heightAnchor.constraint(equalToConstant: 10),
            syphonLed.trailingAnchor.constraint(equalTo: syphonContainer.trailingAnchor),
        ])
        
        updateNDIButton()
        updateSyphonButton()
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.refreshDeviceList()
        }
    }
    
    // MARK: - Refresh Device List
    private func refreshDeviceList() {
        sourcePopup.removeAllItems()
        sourcePopup.addItem(withTitle: "Vacío")
        sourcePopup.addItem(withTitle: "WebView HD")
        
        for device in cameraManager.availableDevices {
            sourcePopup.addItem(withTitle: device.localizedName)
        }
        
        for item in sourcePopup.itemArray {
            item.attributedTitle = NSAttributedString(
                string: item.title,
                attributes: [.foregroundColor: NSColor.white]
            )
        }
        
        sourcePopup.attributedTitle = NSAttributedString(
            string: sourcePopup.titleOfSelectedItem ?? "Vacío",
            attributes: [.foregroundColor: NSColor.white]
        )
        
        sourcePopup.isEnabled = true
    }
    
    // MARK: - Mouse Events
    override func mouseDown(with event: NSEvent) {
        let locationInWindow = event.locationInWindow
        let locationInView = convert(locationInWindow, from: nil)
        
        let clickedOnNdiButton = ndiButton.frame.contains(locationInView)
        let clickedOnSyphonButton = syphonButton.frame.contains(locationInView)
        let clickedOnNameTextField = nameTextField.frame.contains(locationInView)
        let clickedOnWebViewField = webViewUrlField.frame.contains(locationInView)
        let clickedOnWebViewButton = webViewControlButton.frame.contains(locationInView)
        
        if !clickedOnNameTextField && !clickedOnNdiButton && !clickedOnSyphonButton && !clickedOnWebViewField && !clickedOnWebViewButton {
            window?.makeFirstResponder(nil)
        }
        
        super.mouseDown(with: event)
    }
    
    // MARK: - NSTextFieldDelegate
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField, textField == nameTextField else { return }
        saveName()
        print("Input \(index + 1) renombrado a: \(nameTextField.stringValue)")
    }
    
    func controlTextDidChange(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField, textField == webViewUrlField else { return }
        textField.textColor = NSColor.white
    }
    
    @objc private func nameDidChange() {}
    
    // MARK: - Bindings
    private func setupBindings() {
        cameraManager.$availableDevices
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshDeviceList()
            }
            .store(in: &cancellables)
        
        source.$currentTexture
            .receive(on: DispatchQueue.main)
            .sink { [weak self] texture in
                guard let self = self else { return }
                
                if let texture = texture {
                    self.previewView.updateTexture(texture)
                    
                    if self.isNdiActive, let ndiManager = self.ndiManager {
                        ndiManager.send(texture: texture)
                    }
                    
                    if self.isSyphonActive, let syphonManager = self.syphonManager {
                        syphonManager.send(texture: texture)
                    }
                } else {
                    self.previewView.clearTexture()
                }
            }
            .store(in: &cancellables)
    }
    
    @objc private func sourceChanged() {
        let selectedTitle = sourcePopup.titleOfSelectedItem ?? ""
        
        if selectedTitle == "Vacío" {
            source.release()
            if isNdiActive { stopNDI() }
            if isSyphonActive { stopSyphon() }
            if isWebViewActive { stopWebView() }  // Solo detiene si está activo
            return
        }
        
        if selectedTitle == "WebView HD" {
            source.release()
            if isNdiActive { stopNDI() }
            if isSyphonActive { stopSyphon() }
            // NO detenemos el WebView aquí - el usuario controla con el botón
            return
        }
        
        if let device = cameraManager.availableDevices.first(where: { $0.localizedName == selectedTitle }) {
            source.assign(device: device)
            if isWebViewActive { stopWebView() }
        }
    }
    
    // MARK: - WebView Methods (ScreenCaptureKit HD)
    @objc private func toggleWebView() {
        print("🔘 toggleWebView - isActive: \(isWebViewActive)")
        if isWebViewActive {
            stopWebView()
        } else {
            startWebView()
        }
    }

    private func startWebView() {
        guard let urlString = webViewUrlField?.stringValue, !urlString.isEmpty else {
            print("⚠️ WebView: Ingresa una URL válida")
            return
        }
        
        print("🚀 startWebView llamado con URL: \(urlString)")
        
        // Detener captura previa si existe
        stopWebView()
        
        // Verificar disponibilidad de ScreenCaptureKit
        if #available(macOS 12.3, *) {
            let manager = HDWebViewCaptureManager.shared
            
            // Configurar callback
            manager.onVideoTexture = { [weak self] texture in
                DispatchQueue.main.async {
                    if let texture = texture {
                        print("📹 Input \(self?.index ?? -1): Textura recibida \(texture.width)x\(texture.height)")
                        self?.source.currentTexture = texture
                    } else {
                        print("⚠️ Textura nil recibida")
                    }
                }
            }
            
            // Cargar URL
            manager.loadURL(urlString, resolution: CGSize(width: 1920, height: 1080))
            
            isWebViewActive = true
            webViewControlButton.title = "Detener"
            webViewControlButton.layer?.backgroundColor = NSColor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1).cgColor
            print("✅ WebView HD iniciado: \(urlString)")
        } else {
            print("❌ ScreenCaptureKit requiere macOS 12.3 o superior")
        }
    }

    private func stopWebView() {
        print("🛑 stopWebView llamado")
        
        if #available(macOS 12.3, *) {
            HDWebViewCaptureManager.shared.stop()
            HDWebViewCaptureManager.shared.onVideoTexture = nil
        }
        
        isWebViewActive = false
        webViewControlButton.title = "Cargar"
        webViewControlButton.layer?.backgroundColor = NSColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1).cgColor
        webViewControlButton.attributedTitle = NSAttributedString(
            string: "Cargar",
            attributes: [.foregroundColor: NSColor.white]
        )
        print("🛑 WebView HD detenido")
    }
    
    // MARK: - NDI Methods
    private func startNDI() {
        let name = nameTextField.stringValue
        ndiManager = NDIOutputManager(name: name)
        
        guard let manager = ndiManager else { return }
        
        let success = manager.start()
        if success {
            isNdiActive = true
            print("✅ NDI activado para Input \(index + 1) con nombre: \(name)")
        } else {
            ndiManager = nil
            isNdiActive = false
            print("❌ Error al activar NDI para Input \(index + 1)")
        }
    }
    
    private func stopNDI() {
        ndiManager?.stop()
        ndiManager = nil
        isNdiActive = false
        print("🛑 NDI desactivado para Input \(index + 1)")
    }
    
    // MARK: - Syphon Methods
    private func startSyphon() {
        let name = nameTextField.stringValue
        syphonManager = SyphonOutputManager(
            name: name,
            device: MetalVideoEngine.shared.device,
            commandQueue: MetalVideoEngine.shared.commandQueue
        )
        
        guard let manager = syphonManager else { return }
        
        let success = manager.start()
        if success {
            isSyphonActive = true
            print("✅ SYPHON activado para Input \(index + 1) con nombre: \(name)")
        } else {
            syphonManager = nil
            isSyphonActive = false
            print("❌ Error al activar SYPHON para Input \(index + 1)")
        }
    }
    
    private func stopSyphon() {
        syphonManager?.stop()
        syphonManager = nil
        isSyphonActive = false
        print("🛑 SYPHON desactivado para Input \(index + 1)")
    }
    
    @objc private func toggleNDI() {
        if isNdiActive {
            stopNDI()
        } else {
            startNDI()
        }
    }
    
    @objc private func toggleSyphon() {
        if isSyphonActive {
            stopSyphon()
        } else {
            startSyphon()
        }
    }
    
    // MARK: - UI Updates
    private func updateNDIButton() {
        if isNdiActive {
            ndiButton.layer?.backgroundColor = NSColor(red: 0.2, green: 0.7, blue: 0.3, alpha: 1).cgColor
            ndiButton.attributedTitle = NSAttributedString(string: "NDI", attributes: [.foregroundColor: NSColor.white])
            ndiLed.layer?.backgroundColor = NSColor.green.cgColor
        } else {
            ndiButton.layer?.backgroundColor = NSColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1).cgColor
            ndiButton.attributedTitle = NSAttributedString(string: "NDI", attributes: [.foregroundColor: NSColor.lightGray])
            ndiLed.layer?.backgroundColor = NSColor.gray.cgColor
        }
        ndiButton.needsDisplay = true
        ndiLed.needsDisplay = true
    }
    
    private func updateSyphonButton() {
        if isSyphonActive {
            syphonButton.layer?.backgroundColor = NSColor(red: 0.2, green: 0.7, blue: 0.3, alpha: 1).cgColor
            syphonButton.attributedTitle = NSAttributedString(string: "SYPHON", attributes: [.foregroundColor: NSColor.white])
            syphonLed.layer?.backgroundColor = NSColor.green.cgColor
        } else {
            syphonButton.layer?.backgroundColor = NSColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1).cgColor
            syphonButton.attributedTitle = NSAttributedString(string: "SYPHON", attributes: [.foregroundColor: NSColor.lightGray])
            syphonLed.layer?.backgroundColor = NSColor.gray.cgColor
        }
        syphonButton.needsDisplay = true
        syphonLed.needsDisplay = true
    }
}
