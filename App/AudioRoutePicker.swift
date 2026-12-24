import AVFoundation
import AVKit
import SwiftUI

enum AudioOutputMode: String, CaseIterable, Identifiable {
    case autoBluetooth = "auto_bluetooth"
    case speaker = "speaker"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .autoBluetooth: "Bluetooth / Auto"
        case .speaker: "Haut-parleur"
        }
    }

    static var currentSaved: AudioOutputMode {
        AudioOutputMode(rawValue: UserDefaults.standard.string(forKey: "audioOutputMode") ?? "") ?? .autoBluetooth
    }

    func applyToSession(_ session: AVAudioSession = .sharedInstance()) throws {
        var options: AVAudioSession.CategoryOptions = [.mixWithOthers, .allowAirPlay, .allowBluetoothA2DP]
        if self == .speaker {
            options.insert(.defaultToSpeaker)
        } else {
            options.insert(.allowBluetoothHFP)
        }
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: options)
        try session.overrideOutputAudioPort(self == .speaker ? .speaker : .none)
    }
}

/// Native iOS/iPadOS AVRoutePickerView wrapper so the user can pick Bluetooth headphones,
/// AirPods, AirPlay, or built-in speakers directly inside PsykoStarsky.
struct AudioRoutePickerButton: UIViewRepresentable {
    var tintColor: UIColor = .systemCyan
    var activeTintColor: UIColor = .systemGreen

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
    }
}

@MainActor
final class AudioRouteMonitor: ObservableObject {
    static let shared = AudioRouteMonitor()

    @Published private(set) var outputName = ""
    @Published private(set) var isBluetooth = false

    private var observer: NSObjectProtocol?

    private init() {
        refresh()
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        if let first = outputs.first {
            outputName = first.portName
            isBluetooth = first.portType == .bluetoothA2DP
                || first.portType == .bluetoothHFP
                || first.portType == .bluetoothLE
        } else {
            outputName = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
            isBluetooth = false
        }
    }
}
