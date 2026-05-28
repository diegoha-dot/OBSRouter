import Cocoa
import MetalKit

class MainViewController: NSViewController {
    
    // MARK: - Properties
    private var sources: [VideoSource] = []
    private var tileViews: [InputTileView] = []
    
    // Configuración del grid
    private let columns = 4
    private let rows = 2
    private let tileSpacing: CGFloat = 16
    private let padding: CGFloat = 16
    
    // MARK: - Lifecycle
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0,
                                    width: AppConstants.windowWidth,
                                    height: AppConstants.windowHeight))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(red: 0.08, green: 0.08, blue: 0.08, alpha: 1).cgColor
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupSources()
        setupUI()
    }
    
    // MARK: - Setup
    private func setupSources() {
        for i in 0..<8 {
            let source = VideoSource(id: i)
            sources.append(source)
        }
    }
    
    private func setupUI() {
        let tileWidth = AppConstants.tileWidth
        let tileHeight = AppConstants.tileHeight
        let tileSpacing = AppConstants.tileSpacing
        let padding = AppConstants.padding
        
        let totalGridWidth = CGFloat(columns) * tileWidth + CGFloat(columns - 1) * tileSpacing
        let totalGridHeight = CGFloat(rows) * tileHeight + CGFloat(rows - 1) * tileSpacing
        
        let startX = (view.bounds.width - totalGridWidth) / 2
        let startY = (view.bounds.height - totalGridHeight) / 2
        
        for i in 0..<8 {
            let row = i / columns
            let col = i % columns
            
            let x = startX + CGFloat(col) * (tileWidth + tileSpacing)
            let y = startY + CGFloat(rows - 1 - row) * (tileHeight + tileSpacing)
            
            let tile = InputTileView(index: i, source: sources[i],
                                      frame: NSRect(x: x, y: y,
                                                    width: tileWidth,
                                                    height: tileHeight))
            view.addSubview(tile)
            tileViews.append(tile)
        }
    }
}
