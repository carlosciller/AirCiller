import AppKit
import SwiftUI
import UniformTypeIdentifiers

private typealias AirCillerState<Value> = SwiftUI.State<Value>

struct AirCillerSettingsView: View {
    @Bindable var coordinator: StreamCoordinator
    @Bindable var updateController: UpdateController
    @Bindable var privateRemote: PrivateRemoteSettings
    @AirCillerState private var components = ComponentManager()

    var body: some View {
        TabView {
            PlaybackSettingsView(coordinator: coordinator)
                .tabItem {
                    Label("Reproducción", systemImage: "play.circle")
                }

            OpenSubtitlesSettingsView()
                .tabItem {
                    Label("Subtítulos online", systemImage: "captions.bubble")
                }

            StorageSettingsView(coordinator: coordinator)
                .tabItem {
                    Label("Almacenamiento", systemImage: "internaldrive")
                }

            SupportSettingsView(coordinator: coordinator, components: components)
                .tabItem {
                    Label("Diagnóstico", systemImage: "stethoscope")
                }

            UpdateSettingsView(updateController: updateController)
                .tabItem {
                    Label("Actualizaciones", systemImage: "arrow.triangle.2.circlepath")
                }
            if privateRemote.configurationAvailable || privateRemote.configurationError {
                PrivateRemoteSettingsView(remote: privateRemote, coordinator: coordinator)
                    .tabItem { Label("Control privado", systemImage: "network") }
            }
        }
        .frame(width: 640, height: 500)
    }
}

struct SupportSettingsView: View {
    @Bindable var coordinator: StreamCoordinator
    @Bindable var components: ComponentManager
    @AirCillerState private var showingResetConfirmation = false
    @AirCillerState private var operationMessage: String?

    private var playbackIsBusy: Bool {
        coordinator.isPreparing || coordinator.isStreaming
    }

    var body: some View {
        Form {
            Section("Informe local") {
                Text(
                    "Crea un archivo de texto sin nombres de películas, rutas personales, nombres o direcciones de receptores ni credenciales. No se envía automáticamente."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Button("Exportar diagnóstico…") {
                    exportDiagnostics()
                }
            }

            Section {
                DisclosureGroup("Detalles del motor") {
                    if components.hasRefreshed {
                        engineStatus(.ffmpeg)
                        engineStatus(.airPlay)

                        if !engineIsReady {
                            Text(
                                "Esta copia de AirCiller está incompleta. Descarga de nuevo la aplicación para repararla."
                            )
                            .font(.caption)
                            .foregroundStyle(.orange)
                        }
                    } else {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Comprobando motor…")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text(
                        "Los motores forman parte de esta versión de AirCiller y se actualizan junto con la app después de ser probados."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            Section {
                if let device = coordinator.airPlay.selectedDevice {
                    LabeledContent("Receptor", value: device.name)
                        .help(device.detail)
                } else {
                    LabeledContent("Receptor", value: "No seleccionado")
                }

                Button("Restablecer autorización…", role: .destructive) {
                    showingResetConfirmation = true
                }
                .disabled(coordinator.airPlay.selectedDevice == nil || playbackIsBusy)

                if let operationMessage {
                    Text(operationMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("AirPlay")
            } footer: {
                Text(
                    "Solo se eliminará del Llavero la autorización del receptor seleccionado. Puede que tengas que introducir otro código."
                )
            }
        }
        .formStyle(.grouped)
        .disclosureGroupStyle(SectionDisclosureStyle())
        .padding(16)
        .confirmationDialog(
            L10n.format("¿Restablecer la autorización de %@?", coordinator.airPlay.selectedDevice?.name ?? "AirPlay"),
            isPresented: $showingResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Restablecer autorización", role: .destructive) {
                Task { await resetAuthorization() }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Puede que el receptor pida un código al volver a reproducir.")
        }
        .task {
            await components.refresh()
        }
    }

    private var engineIsReady: Bool {
        ManagedComponent.allCases.allSatisfy { components.status(for: $0).isCompatible }
    }

    @ViewBuilder
    private func engineStatus(_ component: ManagedComponent) -> some View {
        let status = components.status(for: component)
        LabeledContent(component.title) {
            HStack(spacing: 6) {
                if let version = status.version {
                    Text(version)
                        .foregroundStyle(.secondary)
                }
                Image(systemName: status.isCompatible ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(status.isCompatible ? .green : .orange)
                    .accessibilityLabel(status.isCompatible ? Text("Listo") : Text("Instalación incompleta"))
            }
        }
    }

    private func resetAuthorization() async {
        do {
            try await coordinator.airPlay.resetSelectedDeviceAuthorization()
            operationMessage = L10n.text("La autorización se ha eliminado correctamente.")
        } catch {
            operationMessage = L10n.format("No se pudo restablecer la autorización: %@", error.localizedDescription)
        }
    }

    private func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.title = L10n.text("Exportar diagnóstico")
        panel.prompt = L10n.text("Guardar")
        panel.nameFieldStringValue = "AirCiller-Diagnostics.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try diagnosticsReport.write(to: url, atomically: true, encoding: .utf8)
            operationMessage = L10n.text("Diagnóstico guardado.")
        } catch {
            operationMessage = L10n.format("No se pudo guardar el diagnóstico: %@", error.localizedDescription)
        }
    }

    private var diagnosticsReport: String {
        let bundle = Bundle.main
        let probe = coordinator.probeInfo
        let receiver = coordinator.airPlay.selectedDevice
        let ffmpeg = components.status(for: .ffmpeg)
        let airPlay = components.status(for: .airPlay)
        let playbackState =
            coordinator.isPreparing
            ? "preparing"
            : coordinator.isStreaming
                ? (coordinator.isPlaying ? "playing" : "paused")
                : "idle"
        let snapshot = DiagnosticsReportSnapshot(
            appVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            appBuild: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
            systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: Self.architecture,
            appLanguage: L10n.locale.identifier,
            playbackState: playbackState,
            playbackRoute: coordinator.diagnosticPlaybackRoute,
            currentTime: coordinator.currentTime,
            duration: coordinator.duration,
            rebufferEvents: coordinator.rebufferEvents,
            networkReady: coordinator.network.isReady,
            videoCodec: probe?.videoCodec,
            videoDimensions: probe.flatMap { probe in
                guard let width = probe.width, let height = probe.height else { return nil }
                return "\(width)x\(height)"
            },
            dolbyVisionProfile: probe?.dolbyVisionProfile,
            hdr: probe?.isHDR ?? false,
            audioCodec: coordinator.selectedAudio?.codec,
            audioMode: coordinator.selectedAudio.map { _ in coordinator.audioOutputMode.rawValue },
            subtitleCodec: coordinator.selectedSubtitle?.codec,
            subtitleKind: coordinator.selectedSubtitle.map { subtitle in
                if subtitle.isDescribedAsForced { return "forced" }
                return subtitle.isDescribedAsSDH ? "sdh" : "standard"
            },
            receiverModel: receiver?.model,
            receiverSystem: receiver.map { $0.osVersion.isEmpty ? "unknown" : "tvOS \($0.osVersion)" },
            receiverProtocol: receiver?.protocolVersion,
            authorizationState: authorizationDescription,
            ffmpegVersion: ffmpeg.version,
            ffmpegSource: ffmpeg.source,
            airPlayVersion: airPlay.version,
            airPlaySource: airPlay.source
        )
        return DiagnosticsReport.render(snapshot) + coordinator.startupDiagnostics
    }

    private var authorizationDescription: String {
        switch coordinator.airPlay.authorizationState {
        case .unknown: return "unknown"
        case .checking: return "checking"
        case .authorized: return "authorized"
        case .required: return "required"
        }
    }

    private static var architecture: String {
        #if arch(arm64)
            return "arm64"
        #elseif arch(x86_64)
            return "x86_64"
        #else
            return "unknown"
        #endif
    }
}

struct UpdateSettingsView: View {
    @Bindable var updateController: UpdateController

    private var appVersion: String {
        let version =
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return L10n.format("%@ (compilación %@)", version, build)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("AirCiller", value: appVersion)
                    .help(
                        Text(
                            verbatim: ["Sparkle \(UpdateController.sparkleVersion)", updateController.feedHost]
                                .compactMap { $0 }.joined(separator: " · ")))
                LabeledContent("Estado") {
                    Label(
                        updateController.isConfigured ? "Listo" : "No configurado",
                        systemImage: updateController.isConfigured
                            ? "checkmark.circle.fill"
                            : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(updateController.isConfigured ? .green : .orange)
                }
            }

            Section {
                Toggle(
                    "Buscar actualizaciones automáticamente",
                    isOn: Binding(
                        get: { updateController.automaticallyChecksForUpdates },
                        set: { updateController.setAutomaticallyChecksForUpdates($0) }
                    )
                )
                .disabled(!updateController.isStarted)

                Button("Buscar actualizaciones…") {
                    updateController.checkForUpdates()
                }
                .disabled(!updateController.canCheckForUpdates)
            } footer: {
                Text(
                    updateController.isPlaybackBusy
                        ? "Las actualizaciones se aplazan mientras AirCiller prepara o reproduce una película."
                        : updateController.isConfigured
                            ? "AirCiller pide confirmación antes de instalar una actualización."
                            : "Las actualizaciones no están disponibles en esta copia."
                )
            }
        }
        .formStyle(.grouped)
        .padding(16)
        .onAppear {
            updateController.refreshPreferences()
        }
    }
}

struct PlaybackSettingsView: View {
    @Bindable var coordinator: StreamCoordinator

    var body: some View {
        Form {
            Section {
                languagePicker(
                    "Idioma de audio", none: "Pista predeterminada del archivo",
                    selected: coordinator.preferredAudioLanguage,
                    save: coordinator.setPreferredAudioLanguage)
            } header: {
                Text("Audio")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if !coordinator.preferredAudioLanguage.isEmpty {
                        Text("Si falta ese idioma, se usa la pista predeterminada del archivo.")
                    }
                    Text(
                        "AirCiller pide permiso para convertir el audio. El permiso solo cubre la misma conversión al avanzar por la playlist y termina al detener la sesión o elegir otro vídeo."
                    )
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                languagePicker(
                    "Idioma de subtítulos", none: "No activar automáticamente",
                    selected: coordinator.preferredSubtitleLanguage,
                    save: coordinator.setPreferredSubtitleLanguage)
                if !coordinator.preferredSubtitleLanguage.isEmpty {
                    languagePicker(
                        "Idioma alternativo", none: "Sin idioma alternativo",
                        selected: coordinator.fallbackSubtitleLanguage,
                        excluding: coordinator.preferredSubtitleLanguage,
                        save: coordinator.setFallbackSubtitleLanguage)
                    Picker(
                        "Tipo de subtítulo",
                        selection: Binding(
                            get: { coordinator.preferredSubtitleKind },
                            set: { coordinator.setPreferredSubtitleKind($0) }
                        )
                    ) {
                        ForEach(SubtitleTrackPreference.allCases) { preference in
                            Text(preference.title).tag(preference)
                        }
                    }
                }
            } header: {
                Text("Subtítulos")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if !coordinator.preferredSubtitleLanguage.isEmpty {
                        Text(coordinator.preferredSubtitleKind.explanation)
                        if let fallback = LanguageNames.canonical(coordinator.fallbackSubtitleLanguage),
                            fallback != LanguageNames.canonical(coordinator.preferredSubtitleLanguage)
                        {
                            Text("Solo se prueba el idioma alternativo si no hay una pista válida en el principal.")
                        }
                    }
                    Text("Estas preferencias se aplican al abrir otro vídeo.")
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .padding(16)
    }

    private func languagePicker(
        _ title: LocalizedStringKey, none: LocalizedStringKey,
        selected: String, excluding primary: String = "",
        save: @escaping @MainActor @Sendable (String) -> Void
    ) -> some View {
        let code = LanguageNames.canonical(selected)
        let selection = code ?? selected
        let excluded = LanguageNames.canonical(primary)
        return Picker(title, selection: Binding(get: { selection }, set: save)) {
            Text(none).tag("")
            Divider()
            // Keep a saved but inactive value selectable for replacement.
            // Viewing Settings must never rewrite it.
            if !selection.isEmpty && code == nil {
                Text("Idioma no reconocido").tag(selection).disabled(true)
            } else if selection == excluded {
                Text("Sin efecto (mismo idioma)").tag(selection).disabled(true)
            }
            ForEach(LanguageNames.playbackPreferenceOptions) { option in
                if option.code != excluded {
                    Text(verbatim: option.name).tag(option.code)
                }
            }
        }
    }
}

struct StorageSettingsView: View {
    var coordinator: StreamCoordinator
    @AirCillerState private var cacheLimitMB = AirCillerStorage.subtitleCacheLimitMB
    @AirCillerState private var preparedCacheLimitGiB = AirCillerStorage.preparedMediaCacheLimitGiB
    @AirCillerState private var preparedCacheState = PreparedCacheSettingsState()
    @AirCillerState private var changingPreparedCache = false
    @AirCillerState private var subtitleCacheError: String?
    @AirCillerState private var temporaryMediaError: String?
    @AirCillerState private var snapshot = AirCillerStorage.snapshot()

    private var playbackIsBusy: Bool { coordinator.isPreparing || coordinator.isStreaming }

    var body: some View {
        Form {
            Section("Películas en caché") {
                LabeledContent("Caché local") {
                    if let preparedCacheBytes = preparedCacheState.sizeBytes {
                        Text(
                            L10n.format(
                                "%@ de %@",
                                preparedByteCount(preparedCacheBytes),
                                preparedByteCount(Int64(preparedCacheLimitGiB) * 1_024 * 1_024 * 1_024)
                            )
                        )
                        .monospacedDigit()
                    } else {
                        Text("Pendiente")
                            .foregroundStyle(.secondary)
                    }
                }
                Picker(
                    "Límite",
                    selection: Binding(
                        get: { preparedCacheLimitGiB },
                        set: { changePreparedCacheLimit($0) }
                    )
                ) {
                    ForEach(AirCillerStorage.preparedMediaCacheLimitOptionsGiB, id: \.self) { gibibytes in
                        if gibibytes == 0 {
                            Text("Desactivada").tag(gibibytes)
                        } else {
                            Text(preparedByteCount(Int64(gibibytes) * 1_024 * 1_024 * 1_024)).tag(gibibytes)
                        }
                    }
                }
                .disabled(playbackIsBusy || changingPreparedCache)

                Text(
                    "Guarda películas ya preparadas para que arranquen antes. Cambiar las pistas puede requerir una nueva preparación."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Text(
                    "Si falta espacio, se retiran las copias menos recientes. Una película mayor que el límite no se guarda."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                HStack {
                    Button("Vaciar caché de películas", role: .destructive) {
                        clearPreparedCache()
                    }
                    .disabled(
                        !CacheCleanupAvailability.canClear(
                            reportedBytes: preparedCacheState.sizeBytes,
                            previousFailure: preparedCacheState.operationFailure != nil,
                            busy: playbackIsBusy || changingPreparedCache
                        )
                    )
                    if changingPreparedCache {
                        ProgressView().controlSize(.small)
                    }
                }
                if let preparedCacheError {
                    Text(preparedCacheError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Subtítulos en caché") {
                LabeledContent("Caché local") {
                    Text(
                        L10n.format(
                            "%@ de %@",
                            byteCount(snapshot.subtitleCacheBytes),
                            byteCount(snapshot.subtitleCacheLimitBytes)
                        )
                    )
                    .monospacedDigit()
                }

                Picker("Límite", selection: $cacheLimitMB) {
                    ForEach(AirCillerStorage.subtitleCacheLimitOptionsMB, id: \.self) { megabytes in
                        Text(byteCount(Int64(megabytes) * 1_024 * 1_024)).tag(megabytes)
                    }
                }
                .disabled(playbackIsBusy || changingPreparedCache)
                .onChange(of: cacheLimitMB) { _, newValue in
                    subtitleCacheError = nil
                    do {
                        try AirCillerStorage.setSubtitleCacheLimitMB(newValue)
                    } catch {
                        subtitleCacheError = L10n.text(
                            "El límite se ha guardado, pero no se pudo completar la limpieza de la caché."
                        )
                    }
                    refresh()
                }

                Text(
                    "Incluye los subtítulos reconocidos en el Mac y los que hayas descargado. Vaciar la caché no modifica los originales."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Button("Vaciar caché de subtítulos", role: .destructive) {
                    clearSubtitleCache()
                }
                .disabled(
                    !CacheCleanupAvailability.canClear(
                        reportedBytes: snapshot.subtitleCacheBytes,
                        previousFailure: subtitleCacheError != nil,
                        busy: playbackIsBusy || changingPreparedCache
                    )
                )
                if let subtitleCacheError {
                    Text(subtitleCacheError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Preparación de películas") {
                LabeledContent("Restos temporales") {
                    Text(byteCount(snapshot.preparedMediaBytes))
                        .monospacedDigit()
                }
                Text(
                    "La sesión de reproducción se elimina al detener. Aquí puedes borrar restos de un cierre inesperado; la caché de películas se gestiona por separado."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Button("Eliminar restos temporales", role: .destructive) {
                    clearTemporaryMedia()
                }
                .disabled(
                    !CacheCleanupAvailability.canClear(
                        reportedBytes: snapshot.preparedMediaBytes,
                        previousFailure: temporaryMediaError != nil,
                        busy: playbackIsBusy || changingPreparedCache
                    )
                )
                if let temporaryMediaError {
                    Text(temporaryMediaError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .padding(16)
        .task {
            refresh()
            await refreshPreparedCache()
        }
        .onChange(of: playbackIsBusy) { _, busy in
            if !busy {
                Task {
                    refresh()
                    await refreshPreparedCache()
                }
            }
        }
    }

    private func refresh() {
        snapshot = AirCillerStorage.snapshot(
            excluding: coordinator.activePreparedDirectory
        )
    }

    private func byteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    private func preparedByteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        return formatter.string(fromByteCount: bytes)
    }

    private func refreshPreparedCache() async {
        do {
            let bytes = try await AirCillerStorage.preparedMediaCache.sizeBytes()
            guard !Task.isCancelled else { return }
            preparedCacheState.receivedSize(bytes)
        } catch is CancellationError {
            return
        } catch {
            preparedCacheState.failedToReadSize()
        }
    }

    private var preparedCacheError: String? {
        switch preparedCacheState.operationFailure {
        case .clear:
            return L10n.text("No se pudo vaciar la caché de películas. Vuelve a intentarlo.")
        case .trim:
            return L10n.text("El límite se ha guardado, pero no se pudo completar la limpieza de la caché.")
        case nil:
            return preparedCacheState.sizeReadFailed
                ? L10n.text("No se pudo leer el tamaño de la caché de películas.") : nil
        }
    }

    private func changePreparedCacheLimit(_ value: Int) {
        guard !playbackIsBusy, !changingPreparedCache else { return }
        preparedCacheLimitGiB = value
        changingPreparedCache = true
        preparedCacheState.beginOperation()
        Task {
            do {
                try await AirCillerStorage.setPreparedMediaCacheLimitGiB(value)
            } catch {
                preparedCacheState.failedOperation(.trim)
            }
            preparedCacheLimitGiB = AirCillerStorage.preparedMediaCacheLimitGiB
            await refreshPreparedCache()
            changingPreparedCache = false
        }
    }

    private func clearPreparedCache() {
        guard !playbackIsBusy, !changingPreparedCache else { return }
        changingPreparedCache = true
        preparedCacheState.beginOperation()
        Task {
            do {
                try await AirCillerStorage.preparedMediaCache.clear()
            } catch {
                preparedCacheState.failedOperation(.clear)
            }
            await refreshPreparedCache()
            changingPreparedCache = false
        }
    }

    private func clearSubtitleCache() {
        guard !playbackIsBusy, !changingPreparedCache else { return }
        subtitleCacheError = nil
        do {
            try AirCillerStorage.clearSubtitleCache()
        } catch {
            subtitleCacheError = L10n.text("No se pudo vaciar la caché de subtítulos. Vuelve a intentarlo.")
        }
        refresh()
    }

    private func clearTemporaryMedia() {
        guard !playbackIsBusy, !changingPreparedCache else { return }
        temporaryMediaError = nil
        do {
            try AirCillerStorage.clearPreparedMedia(excluding: coordinator.activePreparedDirectory)
        } catch {
            temporaryMediaError = L10n.text("No se pudieron eliminar todos los restos temporales. Vuelve a intentarlo.")
        }
        refresh()
    }
}
