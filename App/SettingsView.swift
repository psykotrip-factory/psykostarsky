import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: SessionController
    @ObservedObject private var speaker = VoiceSpeaker.shared
    @ObservedObject private var audioRoute = AudioRouteMonitor.shared
    @State private var showingCountdownWarning = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(KeyProvider.allCases, id: \.self) { provider in
                        ProviderRow(provider: provider)
                    }
                } header: {
                    Text("API Keys")
                } footer: {
                    Label("Keys are stored in this device’s Keychain.", systemImage: "lock.fill")
                }

                Section("Models") {
                    ModelPickers()
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                Section {
                    Toggle("Mode Prédictif (démarrer en parlant)", isOn: $session.predictiveMode)
                    Toggle("Capture rapide (skip double poll)", isOn: $session.fastSettling)
                } header: {
                    Text("Vitesse & Prédiction")
                } footer: {
                    Text("Le Mode Prédictif lance les actions sûres dès les 2 premiers mots (auto-désactivé en mode Gratuit / Local / Avion pour éviter les appels inutiles). La Capture rapide supprime le double scan UI et gagne ~0,35–1,1 s par action — idéal dans GarageBand.")
                }

                Section {
                    Toggle("Réponse vocale (TTS)", isOn: $session.speakResponses)
                    Picker("Moteur de voix (OpenRouter)", selection: $session.ttsBackend) {
                        ForEach(TTSBackend.allCases) { backend in
                            Text(backend.label).tag(backend)
                        }
                    }
                    if !session.ttsBackend.availableVoices.isEmpty {
                        Picker("Voix", selection: $session.ttsVoice) {
                            ForEach(session.ttsBackend.availableVoices, id: \.self) { v in
                                Text(v.capitalized).tag(v)
                            }
                        }
                    }
                    Picker("Langue dictée (Apple Speech)", selection: $session.speechLanguage) {
                        Text("Auto (FR)").tag("auto")
                        Text("Français (fr-FR)").tag("fr-FR")
                        Text("English (en-US)").tag("en-US")
                    }
                    Picker("Sortie audio", selection: $session.audioOutputMode) {
                        ForEach(AudioOutputMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    HStack {
                        Label("Écouteurs Bluetooth / AirPlay", systemImage: audioRoute.isBluetooth ? "airpodspro" : "speaker.wave.2")
                        Spacer()
                        Text(audioRoute.outputName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        AudioRoutePickerButton()
                            .frame(width: 32, height: 32)
                    }
                    Button("Tester la voix") {
                        VoiceSpeaker.shared.speak(
                            "Salut, PsykoStarsky est prêt sur ton \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone") avec une vraie voix neurale.",
                            backend: session.ttsBackend,
                            voice: session.ttsVoice,
                            languageCode: session.speechLanguage,
                            force: true
                        )
                    }
                    if !speaker.lastStatus.isEmpty {
                        Text(speaker.lastStatus)
                            .font(.caption)
                            .foregroundStyle(speaker.lastStatus.contains("Erreur") ? .red : .secondary)
                    }
                } header: {
                    Text("Voix & Langue")
                } footer: {
                    Text("Utilise ta clé OpenRouter existante (Fish Audio S3 Pro gratuit par défaut, ElevenLabs Flash v2.5 ou Gemini TTS dispo). Repli Apple uniquement si hors ligne.")
                }

                Section {
                    Toggle("Skip action countdowns", isOn: Binding(
                        get: { session.skipActionCountdowns },
                        set: { skip in
                            if skip { showingCountdownWarning = true }
                            else { session.skipActionCountdowns = false }
                        }
                    ))
                    .accessibilityIdentifier("skip-action-countdowns")
                    .alert("Skip action countdowns?", isPresented: $showingCountdownWarning) {
                        Button("Cancel", role: .cancel) {}
                        Button("Skip Countdowns", role: .destructive) {
                            session.skipActionCountdowns = true
                        }
                    } message: {
                        Text("PsykoStarsky can send messages, post, make payments, or delete items immediately, even if it misunderstands you. You won’t have time to cancel. This stays on until you turn it off.")
                    }
                } header: {
                    Text("Safety")
                } footer: {
                    Text(session.skipActionCountdowns
                         ? "Actions run without a countdown. Turn this off to restore the time to cancel."
                         : "By default, PsykoStarsky gives you three seconds to cancel actions it identifies as risky.")
                }

                Section("Obsidian Vault (Mac)") {
                    NavigationLink {
                        ObsidianSettingsView()
                    } label: {
                        HStack {
                            Label("Coffre Obsidian", systemImage: "books.vertical.fill")
                            Spacer()
                            Text(ObsidianClient.isConfigured ? "Configuré" : "À régler")
                                .font(.caption)
                                .foregroundStyle(ObsidianClient.isConfigured ? .green : .secondary)
                        }
                    }
                }

                Section("Diagnostics") {
                    NavigationLink("Inspecter écran iCTRL (/look)") { LookInspectorView() }
                    NavigationLink("Journal session (logs)") { SessionLogsView() }
                    NavigationLink("Recent taps") { RecentTapsView() }
                        .accessibilityIdentifier("recent-taps")
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                        .accessibilityIdentifier("settings-done")
                }
            }
        }
    }
}

private struct ObsidianSettingsView: View {
    @State private var bridgeURL = ObsidianClient.baseURLString
    @State private var tokenDraft = ""
    @State private var tokenSaved = SecretStore.get(.obsidian) != nil
    @State private var testing = false
    @State private var status = ""

    var body: some View {
        Form {
            Section {
                TextField("http://YOUR_MAC_IP:11440", text: $bridgeURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .onChange(of: bridgeURL) { _, v in ObsidianClient.baseURLString = v }
                SecureField(tokenSaved ? "Token enregistré (Coller pour remplacer)" : "Token Obsidian Bridge", text: $tokenDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Enregistrer le token") {
                    let clean = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    SecretStore.set(clean, for: .obsidian)
                    tokenSaved = true
                    tokenDraft = ""
                    status = "Token enregistré dans le Trousseau."
                }
                .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
                Text("Connexion Mac (Wi-Fi / Tailscale)")
            } footer: {
                Text("Commandes vocales ou Chat instantanées :\n• « obsidian status »\n• « obsidian cherche mix vocal »\n• « obsidian note BPM 138 sur le beat trap »\n• « obsidian lis MEMORY.md »")
            }

            Section {
                Button {
                    testing = true
                    status = ""
                    Task {
                        defer { testing = false }
                        do {
                            let info = try await ObsidianClient.health()
                            status = "OK · \(info.vault) (\(info.notes) notes)"
                        } catch {
                            status = "Erreur : \(error.localizedDescription)"
                        }
                    }
                } label: {
                    HStack {
                        Label("Tester la connexion", systemImage: "network")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }
                .disabled(testing)
                if !status.isEmpty {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(status.hasPrefix("OK") ? .green : .orange)
                }
            }
        }
        .navigationTitle("Obsidian Vault")
    }
}

private struct LookInspectorView: View {
    @EnvironmentObject private var session: SessionController
    @State private var loading = false
    @State private var summary = ""
    @State private var elements: [String] = []
    @State private var errorText = ""

    var body: some View {
        List {
            Section {
                Button(loading ? "Lecture en cours…" : "Lire l'écran via iCTRL (/look)") {
                    Task {
                        loading = true
                        defer { loading = false }
                        let res = await session.inspectScreen()
                        if let err = res["error"] as? String {
                            errorText = err
                            summary = ""
                            elements = []
                        } else {
                            errorText = ""
                            let sz = (res["size"] as? [Double]) ?? []
                            let sizeStr = sz.count == 2 ? "\(Int(sz[0]))×\(Int(sz[1]))" : "?"
                            let orient = res["orientation"] as? String ?? "?"
                            let app = res["app"] as? String ?? "?"
                            let ms = res["took_ms"] as? Int ?? 0
                            let kb = ((res["image_bytes"] as? Int) ?? 0) / 1024
                            summary = "App: \(app)\nTaille: \(sizeStr) (\(orient))\nCapture: \(kb) Ko en \(ms) ms"
                            elements = (res["elements"] as? [String]) ?? []
                        }
                    }
                }
                .disabled(loading)
            }
            if !errorText.isEmpty {
                Section("Erreur") {
                    Text(errorText).font(.caption.monospaced()).foregroundStyle(.red).textSelection(.enabled)
                }
            }
            if !summary.isEmpty {
                Section("État écran iCTRL") {
                    Text(summary).font(.caption.monospaced()).textSelection(.enabled)
                }
                Section("Éléments vus (\(elements.count))") {
                    ForEach(elements.indices, id: \.self) { i in
                        Text(elements[i]).font(.caption2.monospaced()).textSelection(.enabled)
                    }
                }
            }
        }
        .navigationTitle("Inspecter iCTRL")
    }
}

private struct SessionLogsView: View {
    @EnvironmentObject private var session: SessionController
    @State private var entries: [String] = []

    var body: some View {
        List {
            if entries.isEmpty {
                Text("Aucun log").foregroundStyle(.secondary)
            } else {
                ForEach(entries.indices, id: \.self) { i in
                    Text(entries[i])
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Journal session")
        .onAppear { entries = session.recentLogs.reversed() }
    }
}

private struct RecentTapsView: View {
    @EnvironmentObject private var session: SessionController
    @State private var taps: [String] = []

    var body: some View {
        List {
            if taps.isEmpty {
                Text("No recent taps").foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(taps.indices, id: \.self) { index in
                        Text(taps[index]).monospacedDigit()
                    }
                } footer: {
                    Text("Newest first. Each attempted tap shows the target, screen coordinates and age of the screen used to choose it. Up to 20 entries stay in memory until the app quits.")
                }
                Button("Clear tap history", role: .destructive) {
                    session.clearTaps()
                    taps = []
                }
            }
        }
        .navigationTitle("Recent taps")
        .onAppear { taps = session.recentTaps }
    }
}

private struct ProviderRow: View {
    let provider: KeyProvider
    @State private var saved = false

    var body: some View {
        NavigationLink {
            KeyEditor(provider: provider, saved: $saved)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: provider == .openRouter ? "arrow.triangle.branch" : "waveform")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(provider == .openRouter ? Color.blue : Color.indigo, in: .rect(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 3) {
                    Text(provider.rawValue)
                    Text(provider == .openRouter ? "Actions and voice input" : "Optional live transcription")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if saved {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                } else {
                    Text("Add").foregroundStyle(.tint)
                }
            }
            .padding(.vertical, 5)
        }
        .accessibilityIdentifier("provider-\(provider.account.rawValue)")
        .onAppear { saved = SecretStore.get(provider.account) != nil }
    }
}

private struct KeyEditor: View {
    let provider: KeyProvider
    @Binding var saved: Bool
    @EnvironmentObject private var session: SessionController
    @State private var draft = ""
    @State private var replacing = false
    @State private var confirmingRemoval = false
    @State private var testing = false
    @State private var result: KeyProvider.Check?
    @State private var storageError: String?

    private var editing: Bool { !saved || replacing }
    private var input: String? { KeyProvider.cleaned(draft) }

    var body: some View {
        Form {
            Section {
                if editing {
                    HStack {
                        Image(systemName: "key.fill").foregroundStyle(.secondary)
                        SecureField(replacing ? "New API key" : "Paste API key", text: $draft)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .privacySensitive()
                            .accessibilityIdentifier("key-input")
                            .onChange(of: draft) { resetFeedback() }
                    }
                    if !draft.isEmpty && input == nil {
                        Text("Enter a single key without spaces.").foregroundStyle(.red)
                    }
                    Button(replacing ? "Save Replacement" : "Save Key", action: save)
                        .disabled(input == nil || result == .rejected)
                        .accessibilityIdentifier("save-key")
                    if replacing {
                        Button("Cancel Replacement", role: .cancel) { finishEditing() }
                    }
                } else {
                    Label("Saved in Keychain", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button("Replace Key") {
                        resetFeedback()
                        replacing = true
                    }
                }
            } header: {
                Text("API Key")
            } footer: {
                if replacing {
                    Text("The saved key stays in use until you save its replacement.")
                } else {
                    Text(provider == .openRouter
                         ? "OpenRouter powers actions and can also transcribe your voice."
                         : "Soniox transcribes as you speak. Without a key, Automatic uses Apple Speech.")
                }
            }

            Section {
                Button {
                    resetFeedback()
                    testing = true
                } label: {
                    HStack {
                        Label("Test Connection", systemImage: "network")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }
                .disabled(editing && input == nil)
                .accessibilityIdentifier("test-key")
                if let result {
                    Label(result.message, systemImage: result == .accepted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(result == .accepted ? Color.green : Color.orange)
                        .font(.subheadline)
                }
            } footer: {
                Text("Checks the key with \(provider.rawValue) without sending audio or screenshots.")
            }

            Section {
                Link(destination: provider.dashboard) {
                    Label("Get API key from \(provider.rawValue)", systemImage: "arrow.up.right.square")
                }
                if !editing {
                    Button("Remove Key", role: .destructive) { confirmingRemoval = true }
                        .accessibilityIdentifier("remove-key")
                }
            }
        }
        .disabled(testing)
        .navigationTitle(provider.rawValue)
        .task(id: testing) {
            guard testing else { return }
            guard let key = editing ? input : SecretStore.get(provider.account) else {
                storageError = "Couldn’t read the key. Reopen Settings and try again."
                testing = false
                return
            }
            let check = await provider.check(key: key)
            guard !Task.isCancelled else { return }
            result = check
            testing = false
        }
        .alert("Remove \(provider.rawValue) key?", isPresented: $confirmingRemoval) {
            Button("Remove", role: .destructive) {
                guard session.canConfigure else { return }
                guard SecretStore.remove(provider.account) else {
                    storageError = "Couldn’t remove the key. Try again."
                    return
                }
                saved = false
                finishEditing()
                session.settingsDidChange()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the key from this device. It won’t revoke it at \(provider.rawValue).")
        }
        .alert("Keychain", isPresented: Binding(get: { storageError != nil }, set: { if !$0 { storageError = nil } })) {
            Button("OK") {}
        } message: {
            Text(storageError ?? "")
        }
    }

    private func save() {
        guard session.canConfigure, let input else { return }
        guard SecretStore.set(input, for: provider.account) else {
            storageError = "Couldn’t save the key. Try again."
            return
        }
        saved = true
        finishEditing()
        session.settingsDidChange()
    }

    private func finishEditing() {
        draft = ""
        replacing = false
        resetFeedback()
    }

    private func resetFeedback() {
        result = nil
        storageError = nil
    }
}
