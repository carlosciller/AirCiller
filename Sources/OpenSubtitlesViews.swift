import SwiftUI

private typealias AirCillerState<Value> = SwiftUI.State<Value>

struct OpenSubtitlesSettingsView: View {
    @AirCillerState private var apiKey = ""
    @AirCillerState private var username = ""
    @AirCillerState private var password = ""
    @AirCillerState private var isWorking = false
    @AirCillerState private var isLoading = true
    @AirCillerState private var feedback: (symbol: String, text: String)?
    @AirCillerState private var hasSavedConfiguration = false

    var body: some View {
        Form {
            Section {
                SecureField("Clave de API", text: field($apiKey))
                    .textContentType(.password)
                TextField("Usuario (opcional)", text: field($username))
                    .textContentType(.username)
                SecureField("Contraseña (opcional)", text: field($password))
                    .textContentType(.password)

                HStack {
                    if hasSavedConfiguration {
                        Button("Desconectar", role: .destructive) {
                            Task { await removeConfiguration() }
                        }
                    }

                    Spacer()

                    if isWorking {
                        ProgressView()
                            .controlSize(.small)
                    }

                    Button("Comprobar y guardar") {
                        Task { await checkAndSave() }
                    }
                    .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let feedback {
                    Label(feedback.text, systemImage: feedback.symbol)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("OpenSubtitles.com")
            } footer: {
                Text(
                    "La clave se guarda en el Llavero de este Mac. Para usar la cuota de tu cuenta, añade también el usuario y la contraseña."
                )
            }
            .disabled(isLoading || isWorking)

            Section {
                Link(
                    "Cómo crear una clave de API…",
                    destination: URL(
                        string:
                            "https://opensubtitles.stoplight.io/docs/opensubtitles-api/e3750fd63a100-getting-started"
                    )!
                )
                Link(
                    "Abrir OpenSubtitles.com…",
                    destination: URL(string: "https://www.opensubtitles.com/")!
                )
            } footer: {
                Text(
                    "AirCiller busca solo cuando se lo pides. Envía a OpenSubtitles la huella y el tamaño del archivo, el idioma y, si no hay coincidencia exacta, el texto de búsqueda. Nunca envía la película."
                )
            }
        }
        .formStyle(.grouped)
        .padding(16)
        .task { await load() }
    }

    private func field(_ value: Binding<String>) -> Binding<String> {
        Binding(
            get: { value.wrappedValue },
            set: { text in
                feedback = nil
                value.wrappedValue = text
            })
    }

    @MainActor
    private func load() async {
        guard isLoading else { return }
        do {
            let credentials = try await OpenSubtitlesService.shared.credentials()
            guard !Task.isCancelled else { return }
            if let credentials {
                apiKey = credentials.apiKey
                username = credentials.username
                password = credentials.password
                hasSavedConfiguration = credentials.isConfigured
            }
        } catch {
            guard !Task.isCancelled else { return }
            feedback = ("exclamationmark.triangle", error.localizedDescription)
        }
        isLoading = false
    }

    @MainActor
    private func checkAndSave() async {
        guard !isWorking, !isLoading else { return }
        isWorking = true
        feedback = nil
        defer { isWorking = false }
        do {
            let credentials = OpenSubtitlesCredentials(
                apiKey: apiKey,
                username: username,
                password: password
            )
            let downloads = try await OpenSubtitlesService.shared.checkAndSave(credentials)
            hasSavedConfiguration = true
            let message: String
            if let downloads {
                message = L10n.format(
                    "Cuenta guardada. Puedes descargar hasta %lld subtítulos al día.",
                    Int64(downloads)
                )
            } else if credentials.hasAccount {
                message = L10n.text("Cuenta guardada.")
            } else {
                message = L10n.text("Clave guardada. Usarás OpenSubtitles sin cuenta.")
            }
            feedback = ("checkmark.circle", message)
        } catch {
            let reason =
                hasSavedConfiguration
                ? L10n.format("Se conserva la configuración anterior. %@", error.localizedDescription)
                : L10n.format("No se guardaron los datos. %@", error.localizedDescription)
            feedback = ("exclamationmark.triangle", reason)
        }
    }

    @MainActor
    private func removeConfiguration() async {
        guard !isWorking, !isLoading else { return }
        isWorking = true
        feedback = nil
        defer { isWorking = false }
        do {
            try await OpenSubtitlesService.shared.removeCredentials()
            apiKey = ""
            username = ""
            password = ""
            hasSavedConfiguration = false
            feedback = ("checkmark.circle", L10n.text("La configuración se ha eliminado del Llavero."))
        } catch {
            feedback = ("exclamationmark.triangle", error.localizedDescription)
        }
    }
}

struct OpenSubtitlesSearchView: View {
    let videoURL: URL
    let onUse: (URL, OpenSubtitlesSearchResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @AirCillerState private var query: String
    @AirCillerState private var language: String
    @AirCillerState private var page: OpenSubtitlesSearchPage?
    @AirCillerState private var selectedID: String?
    @AirCillerState private var isDownloading = false
    @AirCillerState private var message: String?
    @AirCillerState private var operationTask: Task<Void, Never>?

    init(
        videoURL: URL,
        episode: EpisodePresentation.SessionTitle?,
        preferredLanguage: String,
        onUse: @escaping (URL, OpenSubtitlesSearchResult) -> Void
    ) {
        self.videoURL = videoURL
        self.onUse = onUse
        _query = AirCillerState(initialValue: episode?.subtitleQuery ?? Self.defaultQuery(for: videoURL))
        _language = AirCillerState(
            initialValue: preferredLanguage.isEmpty
                ? Self.defaultLanguage : LanguageNames.canonical(preferredLanguage) ?? ""
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Buscar subtítulos")
                        .font(.title2.bold())
                    Text(videoURL.lastPathComponent.softWrappedFilename)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(videoURL.lastPathComponent)
                        .accessibilityLabel(videoURL.lastPathComponent)
                }
                Spacer()
            }

            HStack(spacing: 10) {
                TextField("Título de la película o episodio", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { beginSearch() }

                Picker("Idioma", selection: $language) {
                    Text("Cualquier idioma").tag("")
                    Divider()
                    ForEach(LanguageNames.playbackPreferenceOptions) { option in
                        Text(verbatim: option.name).tag(option.code)
                    }
                }
                .frame(width: 216)

                Button("Buscar") { beginSearch() }
                    .disabled(filters.title.isEmpty || isWorking)
            }
            .disabled(isDownloading)

            Group {
                switch content {
                case .idle:
                    ContentUnavailableView(
                        "Nueva búsqueda", systemImage: "magnifyingglass",
                        description: Text("Elige el título y el idioma y pulsa Buscar."))
                case .loading(let exactFirst):
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(exactFirst ? "Buscando una coincidencia para este archivo…" : "Buscando por título…")
                            .foregroundStyle(.secondary)
                    }
                case .failed(let reason, let needsConfiguration):
                    ContentUnavailableView {
                        Label("No se pudieron buscar los subtítulos", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(reason)
                    } actions: {
                        if needsConfiguration {
                            SettingsLink { Text("Abrir Ajustes") }
                        }
                    }
                case .results(let outcome) where outcome.results.isEmpty:
                    ContentUnavailableView(
                        "No hay resultados", systemImage: "captions.bubble",
                        description: Text("Prueba con otro título o idioma."))
                case .results(let outcome):
                    VStack(alignment: .leading, spacing: 7) {
                        Label(
                            outcome.usedExactFileMatch
                                ? "Coincidencias exactas para este archivo"
                                : "Resultados por título",
                            systemImage: outcome.usedExactFileMatch ? "checkmark.seal.fill" : "magnifyingglass"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(outcome.usedExactFileMatch ? .green : .secondary)
                        List(outcome.results, selection: $selectedID) { result in
                            OpenSubtitlesResultRow(result: result)
                                .tag(result.id)
                        }
                        .listStyle(.inset)
                        .disabled(isDownloading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let message, case .results = content {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            Text("OpenSubtitles no recibe el vídeo. Para usar la pista, pulsa «Aplicar cambios» en Audio y subtítulos.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button("Cancelar") { cancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    beginDownload()
                } label: {
                    if isDownloading {
                        HStack(spacing: 7) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Descargando…")
                        }
                    } else {
                        Text("Descargar y seleccionar")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedResult == nil || isWorking)
            }
        }
        .padding(20)
        .frame(width: 760, height: 560)
        .onAppear {
            // An unrecognized stored preference needs a choice before any request.
            if page == nil, !language.isEmpty { beginSearch(exactFirst: true) }
        }
        .onChange(of: filters) { _, current in
            // Hiding stale results alone would still send the old title
            // when its in-flight fingerprint lookup comes back empty.
            guard page?.isObsoleteSearch(for: current) == true else { return }
            operationTask?.cancel()
            operationTask = nil
            page = nil
        }
        .onDisappear { operationTask?.cancel() }
    }

    private var filters: OpenSubtitlesSearchPage.Filters {
        .init(query, language: language)
    }

    private var content: OpenSubtitlesSearchPage.Content {
        page?.visible(for: filters) ?? .idle
    }

    private var isWorking: Bool {
        if case .loading = content { return true }
        return isDownloading
    }

    private var selectedResult: OpenSubtitlesSearchResult? {
        page?.selection(selectedID, for: filters)
    }

    private func cancel() {
        operationTask?.cancel()
        dismiss()
    }

    private func beginSearch(exactFirst: Bool = false) {
        let request = filters
        guard !isWorking, exactFirst || !request.title.isEmpty else { return }
        operationTask?.cancel()
        message = nil
        selectedID = nil
        page = .init(filters: request, content: .loading(exactFirst: exactFirst))
        operationTask = Task {
            do {
                try Task.checkCancellation()
                let outcome =
                    if exactFirst {
                        try await OpenSubtitlesService.shared.search(
                            videoURL: videoURL, query: request.title, preferredLanguage: request.language)
                    } else {
                        try await OpenSubtitlesService.shared.searchByName(
                            query: request.title, preferredLanguage: request.language)
                    }
                guard !Task.isCancelled else { return }
                page?.content = .results(outcome)
                selectedID = outcome.results.first?.id
            } catch {
                guard !Task.isCancelled else { return }
                let needsConfiguration: Bool
                if case OpenSubtitlesError.notConfigured = error {
                    needsConfiguration = true
                } else {
                    needsConfiguration = false
                }
                page?.content = .failed(error.localizedDescription, needsConfiguration: needsConfiguration)
            }
        }
    }

    private func beginDownload() {
        guard !isWorking, let result = selectedResult else { return }
        operationTask?.cancel()
        isDownloading = true
        message = nil
        operationTask = Task {
            defer { isDownloading = false }
            do {
                try Task.checkCancellation()
                let url = try await OpenSubtitlesService.shared.download(result)
                guard !Task.isCancelled, result == selectedResult else { return }
                onUse(url, result)
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
        }
    }

    private static func defaultQuery(for url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
    }

    private static var defaultLanguage: String {
        L10n.locale.language.languageCode?.identifier == "es" ? "spa" : "eng"
    }
}

private struct OpenSubtitlesResultRow: View {
    let result: OpenSubtitlesSearchResult

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: result.trackName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                Text(result.format)
                    .font(.callout.monospaced().weight(.medium))
                Text(verbatim: downloads)
                    .font(.caption.monospacedDigit())
            }
            .foregroundStyle(.secondary)
            .fixedSize()
        }
        .padding(.vertical, 3)
        .help(result.displayFileName)
    }

    private var downloads: String {
        L10n.format(result.downloadCount == 1 ? "%lld descarga" : "%lld descargas", Int64(result.downloadCount))
    }

    private var details: String {
        var values = [LanguageNames.name(for: result.language)]
        if result.isTrusted { values.append(L10n.text("Fuente verificada")) }
        if result.isForced { values.append(L10n.text("Solo partes forzadas")) }
        if result.isHearingImpaired { values.append("SDH") }
        if result.isMachineTranslated || result.isAITranslated {
            values.append(L10n.text("Traducción automática"))
        }
        if !result.release.isEmpty, !result.trackName.localizedCaseInsensitiveContains(result.release) {
            values.append(result.release)
        }
        return values.joined(separator: " · ")
    }
}
