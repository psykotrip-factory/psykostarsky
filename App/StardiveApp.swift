import AppIntents
import SwiftUI

@main
struct StardiveApp: App {
    @StateObject private var session = SessionController.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        DebugServer.shared.start()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(session)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, session.isRunning, session.isChatOnly {
                Task { await session.stop() }
            }
        }
    }
}

/// Starts a session from the Action Button, Shortcuts or Siri. It opens the app because iOS
/// only lets an app begin recording and request a Live Activity while it is in front.
struct StartSessionIntent: AppIntent {
    static var title: LocalizedStringResource = "Start PsykoStarsky"
    static var description = IntentDescription("Start listening so you can tell your iPhone or iPad what to do.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        await SessionController.shared.start()
        return .result()
    }
}

struct StardiveShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartSessionIntent(),
            phrases: ["Start \(.applicationName)"],
            shortTitle: "Start PsykoStarsky",
            systemImageName: "waveform"
        )
    }
}
