import SonioxSpeech
import SwiftUI

// MARK: - Psykotrip Theme Palette

private enum PsykoTheme {
    static let bg = Color(red: 0.025, green: 0.025, blue: 0.068)
    static let cyan = Color(red: 0.16, green: 0.94, blue: 1.00)
    static let violet = Color(red: 0.62, green: 0.30, blue: 1.00)
    static let magenta = Color(red: 1.00, green: 0.24, blue: 0.62)
    static let mint = Color(red: 0.22, green: 0.98, blue: 0.68)
    static let hotRed = Color(red: 1.00, green: 0.22, blue: 0.32)

    static let titleGradient = LinearGradient(
        colors: [cyan, .white, violet.opacity(0.95)],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let talkGradient = LinearGradient(
        colors: [cyan, Color(red: 0.28, green: 0.45, blue: 1.0), violet, magenta],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let stopGradient = LinearGradient(
        colors: [hotRed, Color(red: 1.0, green: 0.38, blue: 0.18)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let userBubble = LinearGradient(
        colors: [Color(red: 0.14, green: 0.56, blue: 1.0), violet.opacity(0.92)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let glassStroke = LinearGradient(
        colors: [cyan.opacity(0.55), violet.opacity(0.45), magenta.opacity(0.35)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Main View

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

    private var activeMoodColor: Color {
        if speaker.isSpeaking { return PsykoTheme.magenta }
        if session.isStarting { return PsykoTheme.violet }
        if session.isRunning {
            switch session.phase {
            case .listening: return PsykoTheme.cyan
            case .thinking: return PsykoTheme.violet
            case .acting: return PsykoTheme.mint
            case .confirming: return .orange
            case .done: return PsykoTheme.mint
            case .error: return PsykoTheme.hotRed
            }
        }
        return PsykoTheme.cyan
    }

    private var modeBadge: (text: String, color: Color) {
        if speaker.isSpeaking { return ("PARLE", PsykoTheme.magenta) }
        if session.isStarting { return ("CONNEXION", PsykoTheme.violet) }
        if session.isRunning {
            if session.isChatOnly { return ("CHAT LIVE", PsykoTheme.mint) }
            switch session.phase {
            case .listening: return ("ÉCOUTE", PsykoTheme.cyan)
            case .thinking: return ("PENSE", PsykoTheme.violet)
            case .acting: return ("ACTION", PsykoTheme.mint)
            case .confirming: return ("CONFIRM", .orange)
            case .done: return ("OK", PsykoTheme.mint)
            case .error: return ("ERREUR", PsykoTheme.hotRed)
            }
        }
        return ("PRÊT", PsykoTheme.cyan)
    }

    var body: some View {
        ZStack {
            PsykoBackground(accent: activeMoodColor, active: session.isRunning || speaker.isSpeaking)
                .ignoresSafeArea()

            VStack(spacing: isCompact ? 10 : 16) {
                topBar
                    .padding(.horizontal, isCompact ? 16 : 22)
                    .padding(.top, isCompact ? 6 : 16)

                if !(isCompact && chatFocused) {
                    heroHeader
                } else {
                    compactStatusPill
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ModelPickers()
                                .disabled(!session.canConfigure)

                            if session.messages.isEmpty && !session.isRunning && !chatFocused {
                                QuickActionChips { prompt in
                                    Task { await session.sendChat(prompt) }
                                }
                            }

                            ForEach(session.messages) { msg in
                                ChatBubble(message: msg)
                                    .id(msg.id)
                            }

                            if session.isRunning, !session.heard.isEmpty, session.heard != session.messages.last?.text {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(activeMoodColor)
                                        .frame(width: 7, height: 7)
                                    Text(session.heard)
                                        .font(.subheadline)
                                        .foregroundStyle(.white.opacity(0.75))
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(activeMoodColor.opacity(0.28), lineWidth: 1))
                                .id("live-heard")
                            }
                        }
                        .padding(.horizontal, isCompact ? 16 : 22)
                        .padding(.bottom, 8)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: session.messages.count) { _, _ in
                        if let last = session.messages.last?.id {
                            withAnimation(.spring(duration: 0.28)) { proxy.scrollTo(last, anchor: .bottom) }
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
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(PsykoTheme.hotRed)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(PsykoTheme.hotRed.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(PsykoTheme.hotRed.opacity(0.4), lineWidth: 1))
                        .padding(.horizontal, 20)
                }

                chatBar
                    .padding(.horizontal, isCompact ? 14 : 20)

                if !(isCompact && chatFocused) {
                    talkButton
                        .padding(.horizontal, isCompact ? 16 : 22)
                        .padding(.bottom, isCompact ? 12 : 18)
                }
            }
            .frame(maxWidth: 740)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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

    // MARK: - Subviews

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                AudioRoutePickerButton(tintColor: UIColor(PsykoTheme.cyan), activeTintColor: UIColor(PsykoTheme.mint))
                    .frame(width: 30, height: 30)
                if !audioRoute.outputName.isEmpty {
                    Text(audioRoute.outputName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(audioRoute.isBluetooth ? PsykoTheme.cyan : .white.opacity(0.75))
                        .lineLimit(1)
                        .frame(maxWidth: isCompact ? 120 : 170, alignment: .leading)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(PsykoTheme.cyan.opacity(0.28), lineWidth: 1))

            Spacer()

            if !session.messages.isEmpty, session.canConfigure {
                Button("Effacer", systemImage: "trash") { session.clearChat() }
                    .labelStyle(.iconOnly)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(PsykoTheme.magenta.opacity(0.35), lineWidth: 1))
                    .accessibilityIdentifier("chat-clear")
            }

            Button("Settings", systemImage: "slider.horizontal.3") { showingSettings = true }
                .labelStyle(.iconOnly)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PsykoTheme.cyan)
                .frame(width: 38, height: 38)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(PsykoTheme.cyan.opacity(0.45), lineWidth: 1))
                .accessibilityIdentifier("settings")
                .disabled(!session.canConfigure)
        }
    }

    private var heroHeader: some View {
        VStack(spacing: isCompact ? 6 : 8) {
            PsykoOrb(
                accent: activeMoodColor,
                level: session.isRunning && !session.isChatOnly ? session.level : 0,
                isActive: session.isRunning || session.isStarting || speaker.isSpeaking,
                compact: isCompact
            )

            Text("PsykoStarsky")
                .font(.system(size: isCompact ? 30 : 38, weight: .black, design: .rounded))
                .foregroundStyle(PsykoTheme.titleGradient)
                .shadow(color: activeMoodColor.opacity(0.45), radius: 14, y: 2)

            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(modeBadge.color)
                        .frame(width: 7, height: 7)
                        .shadow(color: modeBadge.color, radius: 4)
                    Text(modeBadge.text)
                        .font(.caption2.weight(.heavy))
                        .tracking(1.1)
                        .foregroundStyle(modeBadge.color)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(modeBadge.color.opacity(0.14), in: Capsule())
                .overlay(Capsule().stroke(modeBadge.color.opacity(0.45), lineWidth: 1))

                if !session.lastLatencyText.isEmpty {
                    Label(session.lastLatencyText, systemImage: "bolt.fill")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(PsykoTheme.mint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(PsykoTheme.mint.opacity(0.12), in: Capsule())
                        .overlay(Capsule().stroke(PsykoTheme.mint.opacity(0.38), lineWidth: 1))
                }
            }

            Text(statusSubtitle)
                .font(.caption.weight(.medium))
                .foregroundStyle(speaker.isSpeaking ? PsykoTheme.magenta : .white.opacity(0.68))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)

            PsykoSpectrumBar(
                level: session.isRunning && !session.isChatOnly ? session.level : 0,
                isSpeaking: speaker.isSpeaking,
                isThinking: session.isStarting || (session.isRunning && session.phase == .thinking)
            )
            .frame(height: isCompact ? 22 : 28)
            .padding(.horizontal, isCompact ? 34 : 72)
            .padding(.top, 2)
        }
    }

    private var compactStatusPill: some View {
        HStack(spacing: 8) {
            Circle().fill(modeBadge.color).frame(width: 7, height: 7)
            Text("PsykoStarsky · \(modeBadge.text)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white.opacity(0.9))
            Spacer()
            if !session.lastLatencyText.isEmpty {
                Text(session.lastLatencyText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(PsykoTheme.mint)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(modeBadge.color.opacity(0.35), lineWidth: 1))
        .padding(.horizontal, 16)
    }

    private var chatBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if chatFocused {
                Button {
                    chatFocused = false
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.title3)
                        .foregroundStyle(PsykoTheme.cyan)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("Masquer le clavier")
            }

            TextField("Balance un ordre ou une note…", text: $chatDraft, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.plain)
                .foregroundStyle(.white)
                .tint(PsykoTheme.cyan)
                .padding(.horizontal, 15)
                .padding(.vertical, 11)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(chatFocused ? PsykoTheme.cyan.opacity(0.7) : PsykoTheme.violet.opacity(0.35), lineWidth: 1.2))
                .focused($chatFocused)
                .submitLabel(.send)
                .onSubmit { submitChat() }
                .accessibilityIdentifier("chat-input")

            Button {
                submitChat()
            } label: {
                if session.isStarting && session.isChatOnly {
                    ProgressView()
                        .tint(PsykoTheme.cyan)
                        .frame(width: 40, height: 40)
                } else {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(
                            canSendChat
                                ? AnyShapeStyle(LinearGradient(colors: [PsykoTheme.cyan, PsykoTheme.violet], startPoint: .topLeading, endPoint: .bottomTrailing))
                                : AnyShapeStyle(Color.white.opacity(0.12)),
                            in: Circle()
                        )
                        .shadow(color: canSendChat ? PsykoTheme.cyan.opacity(0.55) : .clear, radius: 10)
                }
            }
            .disabled(!canSendChat)
            .accessibilityLabel("Envoyer")
            .accessibilityIdentifier("chat-send")
        }
        .padding(.bottom, chatFocused ? 6 : 0)
    }

    private var talkButton: some View {
        let active = session.isRunning || session.isStarting
        return Button {
            Task {
                if active { await session.stop() } else { await session.start() }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: active ? "stop.fill" : "waveform")
                    .font(.title3.weight(.bold))
                    .symbolEffect(.pulse, isActive: active)
                Text(buttonTitle)
                    .font(.system(.title3, design: .rounded, weight: .black))
                    .tracking(1.2)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, isCompact ? 14 : 16)
            .background(active ? PsykoTheme.stopGradient : PsykoTheme.talkGradient, in: RoundedRectangle(cornerRadius: 24))
            .overlay(
                RoundedRectangle(cornerRadius: 24)
                    .stroke(.white.opacity(0.28), lineWidth: 1)
            )
            .shadow(color: (active ? PsykoTheme.hotRed : PsykoTheme.violet).opacity(0.55), radius: 18, y: 4)
        }
        .buttonStyle(.plain)
        .disabled(session.isStopping)
        .accessibilityIdentifier("talk-button")
    }

    private func submitChat() {
        let text = chatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !session.isStarting, !session.isStopping else { return }
        chatDraft = ""
        chatFocused = false
        Task { await session.sendChat(text) }
    }

    private var statusSubtitle: String {
        if speaker.isSpeaking { return "PsykoStarsky parle (micro en pause anti-écho)…" }
        if session.isRunning || session.isStarting { return session.label }
        return "Studio IA autonome · Voix, Mix & Obsidian"
    }

    private var buttonTitle: String {
        if session.isStarting { return "ANNULER" }
        if session.isStopping { return "ARRÊT…" }
        return session.isRunning ? "STOP" : "TALK"
    }
}

// MARK: - Animated Psykotrip Visuals

private struct PsykoBackground: View {
    let accent: Color
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            PsykoTheme.bg

            // Low-cost drifting neon aura (RadialGradient instead of 3x live 90px Gaussian blur)
            TimelineView(.animation(minimumInterval: 1.0 / 6.0, paused: reduceMotion || !active)) { timeline in
                let t = (reduceMotion || !active) ? 0 : timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [PsykoTheme.violet.opacity(active ? 0.34 : 0.22), .clear], center: .center, startRadius: 12, endRadius: 230))
                        .frame(width: 460, height: 460)
                        .offset(x: CGFloat(cos(t * 0.35)) * 100 - 80, y: CGFloat(sin(t * 0.28)) * 60 - 210)

                    Circle()
                        .fill(RadialGradient(colors: [accent.opacity(active ? 0.30 : 0.18), .clear], center: .center, startRadius: 12, endRadius: 210))
                        .frame(width: 420, height: 420)
                        .offset(x: CGFloat(sin(t * 0.42)) * 90 + 110, y: CGFloat(cos(t * 0.30)) * 75 - 80)

                    Circle()
                        .fill(RadialGradient(colors: [PsykoTheme.magenta.opacity(active ? 0.22 : 0.14), .clear], center: .center, startRadius: 12, endRadius: 200))
                        .frame(width: 400, height: 400)
                        .offset(x: CGFloat(cos(t * 0.25)) * 75, y: CGFloat(sin(t * 0.32)) * 50 + 260)
                }
            }

            // Static synth grid rendered outside the animation timeline
            Canvas { context, size in
                let step: CGFloat = 44
                var path = Path()
                var x: CGFloat = 0
                while x <= size.width {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    x += step
                }
                var y: CGFloat = 0
                while y <= size.height {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                    y += step
                }
                context.stroke(path, with: .color(PsykoTheme.cyan.opacity(0.05)), lineWidth: 0.7)
            }
            .allowsHitTesting(false)

            // Vignette for crisp text contrast
            RadialGradient(
                colors: [.clear, Color.black.opacity(0.55)],
                center: .center,
                startRadius: 120,
                endRadius: 680
            )
            .allowsHitTesting(false)
        }
    }
}

private struct PsykoOrb: View {
    let accent: Color
    let level: Float
    let isActive: Bool
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size: CGFloat = compact ? 72 : 90
        let pulse = 1.0 + CGFloat(min(level, 1)) * 0.22
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            let spin = t * (isActive ? 95 : 22)
            ZStack {
                Circle()
                    .fill(accent.opacity(isActive ? 0.28 : 0.14))
                    .frame(width: size + 24, height: size + 24)
                    .blur(radius: 16)
                    .scaleEffect(pulse)

                Circle()
                    .stroke(
                        AngularGradient(
                            colors: [PsykoTheme.cyan, PsykoTheme.violet, PsykoTheme.magenta, PsykoTheme.mint, PsykoTheme.cyan],
                            center: .center
                        ),
                        lineWidth: isActive ? 3.5 : 2.2
                    )
                    .frame(width: size + 6, height: size + 6)
                    .rotationEffect(.degrees(spin))
                    .scaleEffect(pulse)

                Circle()
                    .fill(Color(red: 0.04, green: 0.06, blue: 0.13).opacity(0.92))
                    .frame(width: size, height: size)

                Image("PsykotripLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: size * 0.80, height: size * 0.62)
                    .accessibilityLabel("Psykotrip Factory")
            }
        }
        .frame(height: size + 16)
    }
}

private struct PsykoSpectrumBar: View {
    let level: Float
    let isSpeaking: Bool
    let isThinking: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let barCount = 20

    var body: some View {
        let moving = isSpeaking || isThinking || level > 0.02
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: reduceMotion || !moving)) { timeline in
            let t = (reduceMotion || !moving) ? 0 : timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<barCount, id: \.self) { i in
                    let norm = abs(Double(i) - Double(barCount - 1) / 2.0) / (Double(barCount) / 2.0)
                    let centerBoost = 1.0 - norm * 0.68
                    let wave: Double = {
                        if level > 0.02 {
                            return Double(level) * centerBoost * (0.65 + 0.35 * sin(t * 14 + Double(i) * 0.85))
                        } else if isSpeaking {
                            return (0.28 + 0.58 * abs(sin(t * 9.5 + Double(i) * 0.65))) * centerBoost
                        } else if isThinking {
                            return (0.18 + 0.42 * abs(sin(t * 6.0 + Double(i) * 0.45))) * centerBoost
                        } else {
                            return 0.16 + 0.06 * sin(Double(i) * 0.7)
                        }
                    }()
                    let ratio = CGFloat(max(0.14, min(1.0, wave)))
                    let hue = Color(
                        red: 0.16 + 0.84 * (Double(i) / Double(barCount - 1)),
                        green: isSpeaking ? (0.26 + 0.55 * (1.0 - Double(i) / Double(barCount - 1))) : (0.92 - 0.60 * (Double(i) / Double(barCount - 1))),
                        blue: 1.0
                    )
                    Capsule()
                        .fill(hue)
                        .frame(maxWidth: .infinity)
                        .scaleEffect(x: 1, y: ratio, anchor: .center)
                }
            }
        }
    }
}

private struct QuickActionChips: View {
    let onTap: (String) -> Void

    private let chips: [(label: String, icon: String, color: Color, command: String)] = [
        ("Mix -3 dB", "slider.vertical.3", PsykoTheme.cyan, "baisse le volume de cette piste de 3 dB"),
        ("Solo batterie", "headphones", PsykoTheme.mint, "mets la batterie en solo"),
        ("Obsidian", "books.vertical.fill", PsykoTheme.violet, "obsidian status"),
        ("Notes", "note.text", PsykoTheme.magenta, "ouvre Notes"),
    ]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(chips, id: \.label) { chip in
                    Button {
                        onTap(chip.command)
                    } label: {
                        Label(chip.label, systemImage: chip.icon)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(chip.color.opacity(0.14), in: Capsule())
                            .overlay(Capsule().stroke(chip.color.opacity(0.45), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
    }
}

// MARK: - Model Pickers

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

    private var actionPill: (text: String, color: Color) {
        switch session.actionChoice {
        case .automatic: ("ECO PRO", PsykoTheme.cyan)
        case .freeOnly: ("0 $", PsykoTheme.mint)
        case .local: ("MAC", PsykoTheme.violet)
        case .onDevice: ("AVION", PsykoTheme.magenta)
        case .model: ("CUSTOM", PsykoTheme.cyan)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(spacing: 0) {
                Button {
                    showingActions = true
                } label: {
                    HStack(spacing: 8) {
                        Label("Actions", systemImage: "hand.tap.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text(actionPill.text)
                            .font(.system(size: 9, weight: .black, design: .rounded))
                            .tracking(0.6)
                            .foregroundStyle(actionPill.color)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(actionPill.color.opacity(0.16), in: Capsule())
                        Spacer()
                        Text(actionTitle)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .foregroundStyle(PsykoTheme.cyan)
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .padding(.trailing, 8)
                    .frame(minHeight: 46)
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

                Divider().overlay(Color.white.opacity(0.10))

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
                    .tint(PsykoTheme.magenta)
                    .accessibilityIdentifier("voice-model")
                } label: {
                    Label("Voice input", systemImage: "waveform.badge.mic")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .frame(minHeight: 46)
            }
            .pickerStyle(.menu)
            .buttonStyle(.borderless)
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(PsykoTheme.glassStroke, lineWidth: 1.1))

            Text(hint)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.55))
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
        if session.isRunning { return "Arrête la session pour changer de moteur." }
        switch session.voiceChoice {
        case .automatic: return "Automatic : Soniox si clé dispo, sinon Apple Speech."
        case .apple: return "Apple Speech utilise la reconnaissance locale hors ligne."
        case .soniox: return "Transcription temps réel via ta clé Soniox."
        case .openRouter(let model):
            return model.isLive
                ? "Audio temps réel envoyé à OpenRouter (facturé tant que connecté)."
                : "OpenRouter transcrit chaque commande après une pause."
        }
    }
}

// MARK: - Chat Bubble

private struct ChatBubble: View {
    let message: ChatMessage

    var body: some View {
        let isUser = message.role == .user
        let isWarning = !isUser && message.text.hasPrefix("⚠️")
        HStack {
            if isUser { Spacer(minLength: 44) }
            if isUser {
                Text(message.text)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 10)
                    .background(PsykoTheme.userBubble, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.22), lineWidth: 1))
                    .shadow(color: PsykoTheme.violet.opacity(0.32), radius: 10, y: 2)
            } else {
                let accent: Color = isWarning ? .orange : PsykoTheme.cyan
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isWarning ? Color.orange : PsykoTheme.magenta)
                        .padding(.top, 2)
                    Text(message.text)
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.94))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(accent.opacity(0.42), lineWidth: 1))
            }
            if !isUser { Spacer(minLength: 28) }
        }
    }
}
