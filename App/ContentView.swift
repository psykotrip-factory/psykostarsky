import SonioxSpeech
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var session: SessionController
    @ObservedObject private var speaker = VoiceSpeaker.shared
    @ObservedObject private var audioRoute = AudioRouteMonitor.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showingSettings = false
    @State private var chatDraft = ""
    @FocusState private var chatFocused: Bool

    private var isCompact: Bool { sizeClass == .compact }
    private var canSendChat: Bool {
        !chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !session.isStarting
            && !session.isStopping
    }

    var body: some View {
        VStack(spacing: isCompact ? 12 : 20) {
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        AudioRoutePickerButton()
                            .frame(width: 34, height: 34)
                        if !audioRoute.outputName.isEmpty {
                            Text(audioRoute.outputName)
                                .font(.caption2)
                                .foregroundStyle(audioRoute.isBluetooth ? .cyan : .secondary)
                                .lineLimit(1)
                                .frame(maxWidth: isCompact ? 120 : 160, alignment: .leading)
                        }
                    }
                    Spacer()
                    if !session.messages.isEmpty, session.canConfigure {
                        Button("Effacer", systemImage: "trash") { session.clearChat() }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.glass)
                            .buttonBorderShape(.circle)
                            .controlSize(isCompact ? .regular : .large)
                            .accessibilityIdentifier("chat-clear")
                    }
                    Button("Settings", systemImage: "gearshape") { showingSettings = true }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(isCompact ? .regular : .large)
                        .accessibilityIdentifier("settings")
                        .disabled(!session.canConfigure)
                }
                .padding(.horizontal, isCompact ? 16 : 20)

                if !(isCompact && chatFocused) {
                    Image("PsykotripLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(height: isCompact ? 38 : 48)
                        .accessibilityLabel("Psykotrip Factory")

                    Text("PsykoStarsky")
                        .font(isCompact ? .title.weight(.bold) : .largeTitle.weight(.bold))
                }
                Text(statusSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(speaker.isSpeaking ? .cyan : .secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                if !session.lastLatencyText.isEmpty {
                    Label(session.lastLatencyText, systemImage: "bolt.fill")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.cyan.opacity(0.12), in: Capsule())
                }
            }
            .padding(.top, isCompact ? 8 : 20)

            if !(isCompact && chatFocused) {
                LevelBar(level: session.isRunning && !session.isChatOnly ? session.level : 0)
                    .frame(height: 6)
                    .padding(.horizontal, 48)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ModelPickers()
                            .disabled(!session.canConfigure)

                        ForEach(session.messages) { msg in
                            ChatBubble(message: msg)
                                .id(msg.id)
                        }

                        if session.isRunning, !session.heard.isEmpty, session.heard != session.messages.last?.text {
                            Text(session.heard)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .id("live-heard")
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 6)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: session.messages.count) { _, _ in
                    if let last = session.messages.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
                .onChange(of: session.heard) { _, text in
                    if session.isRunning, !text.isEmpty {
                        proxy.scrollTo("live-heard", anchor: .bottom)
                    }
                }
            }

            if !session.problem.isEmpty {
                Text(session.problem)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            chatBar
                .padding(.horizontal, 16)

            if !(isCompact && chatFocused) {
                Button {
                    Task {
                        if session.isRunning || session.isStarting { await session.stop() } else { await session.start() }
                    }
                } label: {
                    Label(buttonTitle, systemImage: session.isRunning || session.isStarting ? "stop.fill" : "waveform")
                        .font(.title3.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(session.isRunning || session.isStarting ? .red : .blue)
                .disabled(session.isStopping)
                .accessibilityIdentifier("talk-button")
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
        }
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(showingSettings)
        .sheet(isPresented: $showingSettings) {
            SettingsView()
                .disabled(!session.canConfigure)
        }
        .onChange(of: session.canConfigure) { _, idle in
            if !idle { showingSettings = false }
        }
        .onChange(of: session.actionChoice) { session.settingsDidChange() }
        .onChange(of: session.voiceChoice) { session.settingsDidChange() }
    }

    private var chatBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if chatFocused {
                Button {
                    chatFocused = false
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                }
                .accessibilityLabel("Masquer le clavier")
            }

            TextField("Écris à PsykoStarsky…", text: $chatDraft, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 20))
                .focused($chatFocused)
                .submitLabel(.send)
                .onSubmit { submitChat() }
                .accessibilityIdentifier("chat-input")

            Button {
                submitChat()
            } label: {
                if session.isStarting && session.isChatOnly {
                    ProgressView()
                        .frame(width: 34, height: 34)
                } else {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(canSendChat ? Color.cyan : Color.secondary.opacity(0.4))
                }
            }
            .disabled(!canSendChat)
            .accessibilityLabel("Envoyer")
            .accessibilityIdentifier("chat-send")
        }
        .padding(.bottom, chatFocused ? 8 : 0)
    }

    private func submitChat() {
        let text = chatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !session.isStarting, !session.isStopping else { return }
        chatDraft = ""
        chatFocused = false
        Task { await session.sendChat(text) }
    }

    private var statusSubtitle: String {
        if speaker.isSpeaking { return "🔊 PsykoStarsky parle (micro en pause anti-écho)…" }
        if session.isRunning || session.isStarting { return session.label }
        return "Parle (Talk) ou écris directement ci-dessous."
    }

    private var buttonTitle: String {
        if session.isStarting { return "Cancel" }
        if session.isStopping { return "Stopping…" }
        return session.isRunning ? "Stop" : "Talk"
    }
}

struct ModelPickers: View {
    @EnvironmentObject private var session: SessionController
    @State private var showingActions = false

    private var actionTitle: String {
        switch session.actionChoice {
        case .automatic: "Automatic"
        case .freeOnly: "Free Router Only"
        case .local: "Local · \(session.actionCatalog.localModel)"
        case .onDevice: "On-Device · SmolVLM 500M"
        case .model(let id): session.actionCatalog.model(id).name
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                Button {
                    showingActions = true
                } label: {
                    HStack {
                        Label("Actions", systemImage: "hand.tap")
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(actionTitle)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(.tint)
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.trailing, 8)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("action-model")
                .sheet(isPresented: $showingActions) {
                    ActionModelPicker(catalog: session.actionCatalog)
                }
                .onChange(of: session.canConfigure) { _, idle in
                    if !idle { showingActions = false }
                }
                Divider()
                LabeledContent {
                    Picker("Voice input", selection: $session.voiceChoice) {
                        ForEach([VoiceChoice.automatic, .soniox, .apple], id: \.self) { choice in
                            Text(choice.title).tag(choice)
                        }
                        Section("OpenRouter · Live (alpha)") {
                            options(live: true)
                        }
                        Section("OpenRouter · After a pause") {
                            options(live: false)
                        }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("voice-model")
                } label: {
                    Label("Voice input", systemImage: "waveform")
                }
                .frame(minHeight: 48)
            }
            .pickerStyle(.menu)
            .buttonStyle(.borderless)
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))

            Text(hint)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
        }
    }

    private func options(live: Bool) -> some View {
        ForEach(OpenRouterSpeechRecognizer.Model.allCases.filter { $0.isLive == live }, id: \.self) { model in
            let choice = VoiceChoice.openRouter(model)
            Text(choice.title).tag(choice)
        }
    }

    private var hint: String {
        if session.isRunning { return "Stop the session to change models." }
        switch session.voiceChoice {
        case .automatic: return "Automatic uses Soniox when a key is available, otherwise Apple Speech."
        case .apple: return "Apple Speech uses on-device recognition when available."
        case .soniox: return "Live transcription with your Soniox key."
        case .openRouter(let model):
            return model.isLive
                ? "Live audio goes to OpenRouter. Requires Realtime access and bills while connected."
                : "OpenRouter transcribes each command after you pause. Use the Stop button for an immediate stop."
        }
    }
}

private struct ChatBubble: View {
    let message: ChatMessage

    var body: some View {
        let isUser = message.role == .user
        let isWarning = !isUser && message.text.hasPrefix("⚠️")
        HStack {
            if isUser { Spacer(minLength: 40) }
            if isUser {
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.blue.opacity(0.45), in: RoundedRectangle(cornerRadius: 16))
            } else {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "speaker.wave.2.fill")
                        .font(.subheadline)
                        .foregroundStyle(isWarning ? .orange : .cyan)
                        .padding(.top, 2)
                    Text(message.text)
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background((isWarning ? Color.orange : Color.cyan).opacity(0.14), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke((isWarning ? Color.orange : Color.cyan).opacity(0.35), lineWidth: 1))
            }
            if !isUser { Spacer(minLength: 28) }
        }
    }
}

private struct LevelBar: View {
    let level: Float

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule()
                    .fill(.cyan)
                    .frame(width: max(6, proxy.size.width * CGFloat(level)))
                    .animation(.linear(duration: 0.1), value: level)
            }
        }
    }
}
