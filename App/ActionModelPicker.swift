import ActionModels
import SwiftUI

struct ActionModelPicker: View {
    let catalog: ActionCatalog
    @ObservedObject private var onDevice = OnDeviceModelManager.shared
    @EnvironmentObject private var session: SessionController
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var localTokenDraft = ""
    @State private var localTokenSaved = SecretStore.get(.localBridge) != nil

    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            List {
                if !searching {
                    preferences
                }
                if catalog.failed {
                    Button {
                        Task { await catalog.refresh() }
                    } label: {
                        Label(catalog.models.isEmpty ? "Catalog unavailable. Retry" : "Showing cached prices. Retry",
                              systemImage: "arrow.clockwise")
                            .font(.subheadline)
                    }
                }
                modelSections
            }
            .navigationTitle("Action Model")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search models or providers")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                        .accessibilityIdentifier("actions-done")
                }
            }
            .refreshable { await catalog.refresh() }
            .task { await catalog.refresh() }
            .disabled(!session.canConfigure)
        }
    }

    @ViewBuilder private var preferences: some View {
        @Bindable var catalog = catalog
        let choice = session.actionChoice
        let model = catalog.model(choice.primaryID)
        let provider = catalog.provider(for: choice)
        if choice == .local {
            localServerSection
        } else if choice == .onDevice {
            onDeviceSection
        } else {
            Section {
                if provider == nil {
                    Picker(selection: $catalog.routing) {
                        ForEach(OpenRouterRouting.allCases, id: \.self) { route in
                            Text(route.title).tag(route)
                        }
                    } label: {
                        Label("Routing", systemImage: "arrow.triangle.branch")
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("action-routing")
                }
                NavigationLink {
                    ProviderPicker(catalog: catalog, choice: choice)
                } label: {
                    LabeledContent {
                        Text(provider ?? "Automatic").lineLimit(1)
                    } label: {
                        Label("Provider", systemImage: "server.rack")
                    }
                }
                .accessibilityIdentifier("action-provider")
                if let levels = model.efforts, !levels.isEmpty {
                    let effort = Binding<String?>(
                        get: { catalog.effort(for: choice) },
                        set: { catalog.setEffort($0, for: choice) }
                    )
                    Picker(selection: effort) {
                        Text(model.defaultEffort.map { "Default (\(effortTitle($0)))" } ?? "Model default")
                            .tag(nil as String?)
                        ForEach(levels, id: \.self) { level in
                            Text(effortTitle(level)).tag(Optional(level))
                        }
                    } label: {
                        Label("Reasoning", systemImage: "brain")
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("action-effort")
                }
            } header: {
                switch choice {
                case .automatic: Text("Automatic · \(model.name)")
                case .freeOnly: Text("Free Router Only · \(model.name)")
                case .local: Text("Local")
                case .onDevice: Text("On-Device")
                case .model: Text(model.name)
                }
            } footer: {
                if provider != nil {
                    Text("This provider overrides routing. Choose “Use routing preference” to reset it.")
                } else if catalog.routing == .ultrafast {
                    Text("Ultra Fast may cost more. Falls back to priority, then standard endpoints.")
                } else if catalog.routing == .recommended {
                    Text(recommendation(for: model.id))
                }
            }
        }

        Section {
            Button { choose(.automatic) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Automatic").font(.body.weight(.medium))
                        Text("DeepSeek V4.1 Flash → HY4.1 Flash (rapide & éco)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if session.actionChoice == .automatic { checkmark }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("automatic")

            Button { choose(.freeOnly) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "leaf.fill").foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Free Router Only").font(.body.weight(.medium))
                        Text("openrouter/free → gemma-4-26b:free · TTS gratuit (0 $)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if session.actionChoice == .freeOnly { checkmark }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("free-only")

            Button { choose(.local) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "desktopcomputer").foregroundStyle(.cyan)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Local (Mac / Hors ligne)").font(.body.weight(.medium))
                        Text("\(catalog.localModel) · sans internet · voix Apple locale")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if session.actionChoice == .local { checkmark }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("local-mac")

            Button { choose(.onDevice) } label: {
                HStack(spacing: 12) {
                    Image(systemName: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone").foregroundStyle(.purple)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("On-Device (\(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone") · Mode Avion)").font(.body.weight(.medium))
                        Text("SmolVLM 500M · llama.cpp Metal · sans Mac ni Wi-Fi")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if session.actionChoice == .onDevice { checkmark }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("on-device")
        } footer: {
            Text("OpenRouter base prices per 1M tokens. Images and provider rates can change the total.")
        }
    }

    private func recommendation(for id: String) -> String {
        switch ActionPreset(rawValue: id) {
        case .deepSeek: "Tries Modal Fast, Fireworks Ultrafast, then Particle Fast. These tiers can cost more."
        case .hyFlash: "Tencent HY4.1 Flash with reasoning off: fast and clean action lines."
        case .terra: "Tries OpenAI Fast before standard. Priority pricing may apply."
        default: "Prefers the lowest response latency."
        }
    }

    private func effortTitle(_ effort: String) -> String {
        switch effort {
        case "none": "Off"
        case "xhigh": "Extra high"
        default: effort.capitalized
        }
    }

    @ViewBuilder private var modelSections: some View {
        let favorites = catalog.favorites.map(catalog.model)
        let recommended = ActionPreset.allCases.map { catalog.model($0.rawValue) }
            .filter { !catalog.favorites.contains($0.id) }
        let other = catalog.models.filter {
            ActionPreset(rawValue: $0.id) == nil && !catalog.favorites.contains($0.id)
        }
        if searching {
            let results = (favorites + recommended + other).filter { $0.matches(query) }
            if results.isEmpty && !catalog.loading {
                ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
            } else {
                section("Results · USD per 1M tokens", models: results)
            }
        } else {
            section("Favorites", models: favorites)
            section("Recommended", models: recommended)
            section("All Models", models: other)
        }
        if catalog.loading {
            HStack {
                ProgressView()
                Text("Updating OpenRouter models…").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func section(_ title: String, models: [CatalogModel]) -> some View {
        if !models.isEmpty {
            Section {
                ForEach(models) { model in
                    row(model)
                }
            } header: {
                HStack {
                    Text(title)
                    Spacer()
                    Text("\(models.count)").monospacedDigit()
                }
            }
        }
    }

    private func row(_ model: CatalogModel) -> some View {
        let pinned = catalog.favorites.contains(model.id)
        let selected = session.actionChoice == .model(model.id)
        return HStack(spacing: 0) {
            Button { choose(.model(model.id)) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.name).font(.body.weight(.medium))
                        Text("\(model.provider)  ·  \(model.inputPrice) in  /  \(model.outputPrice) out")
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selected { checkmark }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("model-\(model.id)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            Button {
                withAnimation { catalog.toggleFavorite(model.id) }
            } label: {
                Image(systemName: pinned ? "star.fill" : "star")
                    .foregroundStyle(pinned ? Color.yellow : Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(pinned ? "Unpin" : "Pin") \(model.name)")
            .accessibilityIdentifier("pin-\(model.id)")
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 9, leading: 18, bottom: 9, trailing: 5))
    }

    private var checkmark: some View {
        Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
    }

    @ViewBuilder private var localServerSection: some View {
        @Bindable var catalog = catalog
        Section {
            HStack(spacing: 8) {
                Button("LM Studio LAN") {
                    catalog.localEndpoint = ActionCatalog.defaultLocalEndpoint
                    catalog.localModel = ActionCatalog.defaultLocalModel
                    catalog.localNormalized1000 = true
                    Task { await catalog.refreshLocalModels() }
                }
                .buttonStyle(.bordered)
                .font(.caption)
                Button("Ollama LAN") {
                    catalog.localEndpoint = ActionCatalog.defaultOllamaLANEndpoint
                    catalog.localModel = "gemma4:latest"
                    Task { await catalog.refreshLocalModels() }
                }
                .buttonStyle(.bordered)
                .font(.caption)
                Button("Tailscale") {
                    catalog.localEndpoint = ActionCatalog.defaultOllamaTailscaleEndpoint
                    catalog.localModel = "gemma4:latest"
                    Task { await catalog.refreshLocalModels() }
                }
                .buttonStyle(.bordered)
                .font(.caption)
            }
            TextField("Endpoint URL", text: $catalog.localEndpoint)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.caption.monospaced())
            SecureField(localTokenSaved ? "Token enregistré (Coller pour remplacer)" : "Token du pont local (si --lan)", text: $localTokenDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.caption.monospaced())
            if !localTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Enregistrer le token") {
                    let clean = localTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    SecretStore.set(clean, for: .localBridge)
                    localTokenSaved = true
                    localTokenDraft = ""
                }
                .font(.caption)
            }
            if localTokenSaved {
                Button("Supprimer le token", role: .destructive) {
                    SecretStore.remove(.localBridge)
                    localTokenSaved = false
                    localTokenDraft = ""
                }
                .font(.caption)
            }
            TextField("Model ID", text: $catalog.localModel)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.caption.monospaced())
            if !catalog.localModels.isEmpty {
                Picker("Modèles détectés", selection: $catalog.localModel) {
                    ForEach(catalog.localModels, id: \.self) { id in
                        Text(id).tag(id)
                    }
                }
            }
            Toggle("Coordonnées 0–1000 (Qwen3-VL / Gemini)", isOn: $catalog.localNormalized1000)
                .font(.subheadline)
            Button {
                Task { await catalog.refreshLocalModels() }
            } label: {
                HStack {
                    if catalog.loadingLocal { ProgressView() }
                    Label("Tester & charger les modèles", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            if !catalog.localStatus.isEmpty {
                Text(catalog.localStatus)
                    .font(.caption)
                    .foregroundStyle(catalog.localStatus.hasPrefix("OK") ? .green : .orange)
            }
        } header: {
            Text("Local Server · Hors ligne (0 $)")
        } footer: {
            Text("Utilise ton Mac (LM Studio ou Ollama) sur le Wi-Fi local ou Tailscale, sans internet ni clé OpenRouter. Pour un accès Wi-Fi, lance tools/stardive_local_bridge.py --lan et colle le token affiché ci-dessus.")
        }
    }

    @ViewBuilder private var onDeviceSection: some View {
        let manager = onDevice
        Section {
            HStack {
                Label(manager.isDownloaded ? "Modèle prêt hors ligne" : "Modèle non téléchargé",
                      systemImage: manager.isDownloaded ? "checkmark.circle.fill" : "arrow.down.circle")
                    .foregroundStyle(manager.isDownloaded ? .green : .orange)
                Spacer()
                if manager.downloadedBytes > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: manager.downloadedBytes, countStyle: .file))
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if manager.isDownloading {
                ProgressView(value: manager.progress)
                Button("Annuler le téléchargement", role: .cancel) {
                    manager.cancelDownload()
                }
            } else if manager.isDownloaded {
                Button("Supprimer le modèle (~546 Mo)", role: .destructive) {
                    manager.deleteModels()
                }
            } else {
                Button {
                    manager.download()
                } label: {
                    Label("Télécharger SmolVLM 500M (~546 Mo)", systemImage: "icloud.and.arrow.down")
                }
            }
            if !manager.status.isEmpty {
                Text(manager.status).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("On-Device · llama.cpp Metal")
        } footer: {
            Text("100 % hors ligne, sans Mac ni internet. Compatible iPhone & iPad (A12Z / 6 Go RAM+). Plus lent et moins précis qu'un modèle Mac ou Cloud.")
        }
        .onAppear { manager.refreshSize() }
    }

    private func choose(_ choice: ActionChoice) {
        guard session.canConfigure else { return }
        session.actionChoice = choice
        if choice == .freeOnly {
            session.ttsBackend = .fishFree
        } else if choice == .local {
            session.ttsBackend = .apple
            session.voiceChoice = .apple
            Task { await catalog.refreshLocalModels() }
            return
        } else if choice == .onDevice {
            session.ttsBackend = .apple
            session.voiceChoice = .apple
            OnDeviceModelManager.shared.refreshSize()
            return
        }
        dismiss()
    }
}
