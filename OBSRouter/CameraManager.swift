import AVFoundation
import Combine

class CameraManager: NSObject, ObservableObject {
    @Published var availableDevices: [AVCaptureDevice] = []
    
    override init() {
        super.init()
        refreshDevices()
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(deviceChanged),
            name: AVCaptureDevice.wasConnectedNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(deviceChanged),
            name: AVCaptureDevice.wasDisconnectedNotification,
            object: nil
        )
    }
    
    @objc private func deviceChanged() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.refreshDevices()
        }
    }
    
    func refreshDevices() {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external],
            mediaType: .video,
            position: .unspecified
        )
        DispatchQueue.main.async {
            self.availableDevices = discovery.devices
            print("📷 Cámaras encontradas: \(self.availableDevices.count)")
            for device in self.availableDevices {
                print("   - \(device.localizedName)")
            }
        }
    }
}
