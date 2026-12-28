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
        // Use .default mode (not .voiceChat) so startup is instant, AVSpeechSynthesizer plays reliably,
        // and built-in iPhone output defaults to the speaker instead of the earpiece receiver.
        var options: AVAudioSession.CategoryOptions = [.mixWithOthers, .defaultToSpeaker, .allowAirPlay]
        if self == .speaker {
            options.insert(.allowBluetoothA2DP)
        } else {
            options.insert(.allowBluetoothHFP)
        }
        try session.setCategory(.playAndRecord, mode: .default, options: options)
        if self == .speaker {
            try? session.overrideOutputAudioPort(.speaker)
        } else {
            try? session.overrideOutputAudioPort(.none)
        }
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
