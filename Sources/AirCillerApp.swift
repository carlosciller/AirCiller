import AppKit
import SwiftUI

// The macOS 27 command-line SDK exposes a State macro, but the lightweight
// Command Line Tools package does not ship SwiftUIMacros. Refer to the stable
// property-wrapper type explicitly so standalone builds do not depend on it.
private typealias AirCillerState<Value> = SwiftUI.State<Value>

#if !AIRCILLER_PLAYBACK_CHECKS && !AIRCILLER_LIBRARY_UI_CHECKS
    @main
#endif
struct AirCillerApp: App {
    @NSApplicationDelegateAdaptor(AirCillerAppDelegate.self) private var appDelegate
    @AirCillerState private var coordinator = StreamCoordinator()
    @AirCillerState private var privateRemote = PrivateRemoteSettings()
    @AirCillerState private var confirmingClearQueue = false

    var body: some Scene {
        Window("AirCiller", id: "main") {
            ContentView(coordinator: coordinator, appDelegate: appDelegate)
                .frame(minWidth: 720, minHeight: 520)
                .alert("¿Vaciar la playlist?", isPresented: $confirmingClearQueue) {
                    Button("Cancelar", role: .cancel) {}
                    Button("Vaciar", role: .destructive) { coordinator.clearQueue() }
                } message: {
                    Text("Se quitarán todas las entradas de la playlist. Los archivos originales no se borrarán.")
                }
                .task { privateRemote.start(coordinator: coordinator) }
        }
        .defaultSize(width: 960, height: 650)
        .windowResizability(.contentMinSize)
        .commands {
            NativeUndoCommands(state: appDelegate.undoCommands)
            CommandGroup(replacing: .appInfo) {
                Button("Acerca de AirCiller") {
                    appDelegate.showAboutPanel()
                }
            }
            CommandGroup(after: .appInfo) {
                Button("Buscar actualizaciones…") {
                    appDelegate.updateController.checkForUpdates()
                }
                .disabled(!appDelegate.updateController.canCheckForUpdates)
            }
            CommandGroup(replacing: .newItem) {
                Button("Abrir…") { coordinator.chooseVideos() }
                    .keyboardShortcut("o", modifiers: .command)
                    .disabled(coordinator.libraryNeedsRecovery)
                Button("Añadir a la playlist…") { coordinator.addToQueue() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(coordinator.libraryNeedsRecovery)
            }
            CommandMenu("Reproducción") {
                Button(L10n.text(coordinator.isPlaying ? "Pausa" : "Reproducir")) {
                    coordinator.togglePlayback()
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!coordinator.commandAvailability.canTogglePlayback)
                Button("Retroceder 10 segundos") { coordinator.skip(by: -10) }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                    .disabled(!coordinator.commandAvailability.canSeek)
                Button("Avanzar 10 segundos") { coordinator.skip(by: 10) }
                    .keyboardShortcut(.rightArrow, modifiers: .command)
                    .disabled(!coordinator.commandAvailability.canSeek)
                Button("Retroceder 30 segundos") { coordinator.skip(by: -30) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                    .disabled(!coordinator.commandAvailability.canSeek)
                Button("Avanzar 30 segundos") { coordinator.skip(by: 30) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                    .disabled(!coordinator.commandAvailability.canSeek)
                Divider()
                Button("Detener") { coordinator.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!coordinator.commandAvailability.canStop)
            }
            CommandMenu("Playlist") {
                Button("Mover arriba") {
                    coordinator.moveFocusedQueueItem(by: -1)
                }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(!coordinator.canMoveFocusedQueueItemUp)

                Button("Mover abajo") {
                    coordinator.moveFocusedQueueItem(by: 1)
                }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(!coordinator.canMoveFocusedQueueItemDown)
                Divider()
                Button("Vaciar playlist…") { confirmingClearQueue = true }
                    .disabled(
                        coordinator.queueItems.isEmpty || coordinator.libraryNeedsRecovery
                            || coordinator.isImportingLibrary)
            }
        }

        Settings {
            AirCillerSettingsView(
                coordinator: coordinator,
                updateController: appDelegate.updateController,
                privateRemote: privateRemote
            )
        }
    }
}

@MainActor
final class AirCillerAppDelegate: NSObject, NSApplicationDelegate {
    let updateController = UpdateController()
    let undoCommands = NativeUndoCommandState()

    private var pendingURLs: [URL] = []
    private var openHandler: (([URL]) -> Void)?

    func showAboutPanel() {
        let repository = URL(string: "https://github.com/carlosciller/AirCiller")!
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let releaseNotes =
            version.map { repository.appendingPathComponent("releases/tag/v\($0)") }
            ?? repository.appendingPathComponent("releases/latest")
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let credits = NSMutableAttributedString(
            string: L10n.text("Novedades"), attributes: [.link: releaseNotes])
        credits.append(NSAttributedString(string: "   ·   "))
        credits.append(NSAttributedString(string: "GitHub", attributes: [.link: repository]))
        credits.addAttributes(
            [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .paragraphStyle: paragraph],
            range: NSRange(location: 0, length: credits.length))
        NSApplication.shared.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Let AppKit honor the launcher's activation choice, including the
        // private controller's explicit request to open without taking focus.
        undoCommands.start()
        #if !AIRCILLER_PLAYBACK_CHECKS && !AIRCILLER_UI_CHECKS
            updateController.start()
        #endif
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let openHandler {
            openHandler(urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        undoCommands.stop()
    }

    func installOpenHandler(_ handler: @escaping ([URL]) -> Void) {
        openHandler = handler
        guard !pendingURLs.isEmpty else { return }
        let urls = pendingURLs
        pendingURLs.removeAll()
        handler(urls)
    }

    func removeOpenHandler() {
        openHandler = nil
    }
}

struct SectionDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.forward")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 12).accessibilityHidden(true)
                    configuration.label
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(L10n.text(configuration.isExpanded ? "Desplegado" : "Contraído")))
            if configuration.isExpanded {
                configuration.content
            }
        }
    }
}

struct PlaybackInformationView: View {
    var coordinator: StreamCoordinator
    @AirCillerState private var showingTechnicalDetails = false

    var body: some View {
        let demand = coordinator.streamDemandProfile
        let capacity = coordinator.streamTelemetry.observedCapacityBitsPerSecond
        let summary = connectionSummary(demand, capacity: capacity)
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: summary.symbol).accessibilityHidden(true)
                    .font(.title2)
                    .foregroundStyle(summary.color)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text(summary.title))
                        .font(.headline)
                    Text(L10n.text(summary.message))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minHeight: 65, alignment: .topLeading)

            Picker("Información de reproducción", selection: $showingTechnicalDetails) {
                Text("Archivo y pistas").tag(false)
                Text("Detalles técnicos").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            ScrollView {
                if showingTechnicalDetails {
                    VStack(alignment: .leading, spacing: 9) {
                        demandRows(demand, capacity: capacity)
                        if coordinator.isStreaming || coordinator.streamTelemetry != .empty {
                            transferRows
                        }
                        Divider()
                        Text("Preparación elegida")
                            .font(.headline)
                        ForEach([coordinator.videoPlan, coordinator.audioPlan, coordinator.subtitlePlan], id: \.self) {
                            plan in
                            Text(L10n.text(plan)).font(.callout).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let prepared = coordinator.preparedPlaybackInformation {
                            Divider()
                            Text("Preparación completada en este Mac")
                                .font(.headline)
                            PlaybackInformationRow(title: "Paquete", value: prepared.route.rawValue)
                            PlaybackInformationRow(title: "Audio preparado", value: prepared.audio)
                            PlaybackInformationRow(title: "Subtítulo preparado", value: prepared.subtitles)
                        }
                        if coordinator.isStreaming {
                            Divider()
                            PlaybackInformationRow(
                                title: "Estado del receptor",
                                value: coordinator.remoteReceiverObservation.map {
                                    L10n.text($0.playing ? "Comunica reproducción" : "Comunica pausa")
                                } ?? L10n.text("Sin confirmación de estado"))
                            PlaybackInformationRow(title: "Petición del destino", value: destinationRequest)
                        }
                        Text(
                            "El archivo y la preparación en el Mac no confirman la salida de vídeo o audio del receptor."
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.trailing, 14)
                    .padding(.bottom, 8)
                } else if let url = coordinator.selectedURL, let probe = coordinator.probeInfo {
                    fileDetails(url, probe: probe)
                }
            }
            .frame(height: 318)
            .id(showingTechnicalDetails)
        }
        .padding(18)
        .frame(width: 400)
    }

    private func fileDetails(_ url: URL, probe: MediaProbe) -> some View {
        let release = MovieTitle(stem: url.deletingPathExtension().lastPathComponent)?.release
        let video = [probe.videoLabel, probe.videoProfile].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 7) {
            if let container = probe.containerLabel(for: url) {
                PlaybackInformationRow(title: "Contenedor", value: container)
            }
            PlaybackInformationRow(title: "Vídeo", value: video)
            ForEach(coordinator.mediaBadges) { badge in
                let summary = L10n.text(badge.value)
                let omitDetail =
                    (badge.id == "subtitles" && coordinator.subtitleTracks.isEmpty)
                    || (badge.id == "dynamic-range" && !probe.isHDR)
                    || (badge.id == "audio" && coordinator.selectedAudio == nil)
                PlaybackInformationRow(
                    title: badge.label, value: omitDetail ? summary : "\(summary) · \(L10n.text(badge.detail))")
            }
            if let bitrate = probe.bitrateLabel {
                PlaybackInformationRow(title: "Bitrate", value: bitrate)
            }
            if let size = probe.sizeLabel {
                PlaybackInformationRow(title: "Tamaño", value: size)
            }
            Divider().padding(.vertical, 3)
            if let release, release.source != nil || release.group != nil {
                Text("Según el nombre de archivo").font(.subheadline.weight(.medium))
                if let source = release.source {
                    PlaybackInformationRow(title: "Fuente", value: source)
                }
                if let group = release.group {
                    PlaybackInformationRow(title: "Grupo de release", value: group)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text.selectableFilename(url.lastPathComponent)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    copyOriginalFilename(url.lastPathComponent)
                } label: {
                    Label("Copiar nombre de archivo", systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
                .help("Copiar nombre de archivo")
            }
            .padding(.top, 4)
        }
        .padding(.trailing, 12)
        .padding(.bottom, 8)
    }

    private func connectionSummary(_ demand: StreamDemandProfile?, capacity: Double?) -> (
        title: String, message: String, symbol: String, color: Color
    ) {
        let level = StreamHealth.level(
            capacity: capacity, demand: demand, unexpectedErrors: coordinator.streamTelemetry.unexpectedErrors)
        if level != .error, coordinator.rebufferEvents > 0 {
            return (
                "Pausas de carga",
                "Ha habido pausas de carga. Si se repiten, comprueba la conexión de ambos dispositivos.",
                "pause.circle", .orange
            )
        }
        switch level {
        case .error:
            return (
                "Error de entrega",
                "Se interrumpió una transferencia. Si se detiene la película, comprueba la conexión y vuelve a reproducir.",
                "exclamationmark.triangle", .red
            )
        case .excellent, .good:
            return (
                "Conexión con margen",
                demand?.measuredPeakStart != nil
                    ? "La velocidad observada supera los picos medidos en la película."
                    : "La velocidad parece suficiente. Los picos de la película son estimados.",
                "checkmark.circle", .green
            )
        case .tight:
            return (
                "Margen justo", "El margen es pequeño. Puede haber pausas si baja la velocidad.",
                "gauge.with.dots.needle.33percent", .orange
            )
        case .insufficient:
            return (
                "Conexión justa",
                "La velocidad observada puede causar pausas. Comprueba la conexión de ambos dispositivos.",
                "exclamationmark.triangle", .orange
            )
        case .pending:
            return (
                "Conexión local",
                coordinator.isStreaming
                    ? "Aún no hay datos suficientes para estimar el margen."
                    : "Al reproducir, se comparará la velocidad de la red local con lo que necesita la película.",
                "gauge.with.dots.needle.0percent", .secondary
            )
        }
    }

    @ViewBuilder
    private func demandRows(_ demand: StreamDemandProfile?, capacity: Double?) -> some View {
        PlaybackInformationRow(title: "Caudal medio", value: bitrate(demand?.averageBitsPerSecond))
        if let start = demand?.measuredPeakStart {
            PlaybackInformationRow(
                title: "Pico medido",
                value: L10n.format(
                    "%@ a partir de %@", bitrate(demand?.peakBitsPerSecond), TimeFormatting.duration(start))
            )
        } else if let peak = demand?.peakBitsPerSecond {
            PlaybackInformationRow(title: "Pico estimado", value: bitrate(peak))
        }
        if let target = demand?.safeTargetBitsPerSecond {
            PlaybackInformationRow(title: "Caudal recomendado", value: bitrate(target))
        }
        let pending = coordinator.isStreaming ? "Pendiente" : "Se medirá al reproducir"
        PlaybackInformationRow(
            title: "Velocidad observada", value: capacity == nil ? L10n.text(pending) : bitrate(capacity))
        if capacity != nil, demand?.peakBitsPerSecond != nil {
            PlaybackInformationRow(title: "Margen", value: marginText(demand, capacity: capacity))
        }
        Text("Estimación de la red local durante el envío, no de la velocidad de Internet.")
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var transferRows: some View {
        let telemetry = coordinator.streamTelemetry
        Divider()
        if let activeRate = telemetry.activeBitsPerSecond {
            PlaybackInformationRow(title: "Caudal activo", value: bitrate(activeRate))
        }
        PlaybackInformationRow(title: "Datos enviados", value: byteCount(telemetry.totalBytesSent))
        PlaybackInformationRow(title: "Transferencias completadas", value: "\(telemetry.completedTransfers)")
        PlaybackInformationRow(title: "Esperas", value: "\(coordinator.rebufferEvents)")
    }

    private var destinationRequest: String {
        switch coordinator.streamTelemetry.requests.mostSpecificRequest {
        case .mp4: return L10n.text("Archivo MP4")
        case .videoSegment: return L10n.text("Segmento de vídeo")
        case .audioSegment: return L10n.text("Segmento de audio")
        case .subtitles: return L10n.text("Subtítulos")
        case .initialization: return L10n.text("Cabecera de pista")
        case .playlist: return L10n.text("Lista HLS")
        case nil: return L10n.text("Sin identificar")
        }
    }

    private func marginText(_ demand: StreamDemandProfile?, capacity: Double?) -> String {
        guard let capacity, let peak = demand?.peakBitsPerSecond, peak > 0 else { return L10n.text("Pendiente") }
        return String(format: "%.1f×", locale: L10n.locale, capacity / peak)
    }

    private func bitrate(_ bitsPerSecond: Double?) -> String {
        guard let bitsPerSecond, bitsPerSecond.isFinite, bitsPerSecond >= 0 else { return "—" }
        if bitsPerSecond >= 1_000_000_000 {
            return String(format: "%.2f Gb/s", locale: L10n.locale, bitsPerSecond / 1_000_000_000)
        }
        if bitsPerSecond >= 10_000_000 {
            return String(format: "%.0f Mb/s", bitsPerSecond / 1_000_000)
        }
        if bitsPerSecond >= 1_000_000 {
            return String(format: "%.1f Mb/s", locale: L10n.locale, bitsPerSecond / 1_000_000)
        }
        return String(format: "%.0f kb/s", bitsPerSecond / 1_000)
    }

    private func byteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

struct PlaybackInformationRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(L10n.text(title))
                .foregroundStyle(.secondary)
            Spacer(minLength: 18)
            Text(verbatim: value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}

struct LibrarySidebar: View {
    @Bindable var coordinator: StreamCoordinator
    @AirCillerState private var confirmingClearRecent = false
    @AirCillerState private var showingLibraryRecovery = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("Tu biblioteca", selection: $coordinator.libraryTab) {
                ForEach(LibraryTab.allCases) { tab in
                    Text(L10n.text(tab.rawValue)).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 13)
            .padding(.top, 12)
            .padding(.bottom, 8)

            if !coordinator.libraryRecoveryIssues.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("La biblioteca necesita atención").font(.callout)
                    Button("Revisar recuperación…") { showingLibraryRecovery = true }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }
            Group {
                if coordinator.libraryTab == .recent {
                    recentList
                } else {
                    playlistView
                }
            }
            .disabled(coordinator.libraryNeedsRecovery)
        }
        .sheet(isPresented: $showingLibraryRecovery) {
            LibraryRecoveryView(coordinator: coordinator)
        }
        .alert("¿Borrar el historial?", isPresented: $confirmingClearRecent) {
            Button("Cancelar", role: .cancel) {}
            Button("Borrar historial", role: .destructive) { coordinator.clearRecent() }
        } message: {
            Text(
                "Se eliminarán las entradas de Recientes y sus posiciones guardadas. Los archivos originales no se borrarán."
            )
        }
    }

    private var recentList: some View {
        VStack(spacing: 8) {
            if coordinator.recentItems.isEmpty {
                LibraryEmptyView(symbol: "clock.arrow.circlepath", text: "Aquí aparecerán las películas que abras")
            } else {
                List(selection: $coordinator.focusedRecentItemID) {
                    ForEach(coordinator.recentItems) { item in
                        recentRow(item)
                            .tag(item.id)
                            .accessibilityHint(item.url.lastPathComponent)
                    }
                }
                .listStyle(.sidebar)
                .contextMenu(forSelectionType: String.self) { ids in
                    if let item = coordinator.recentItems.first(where: { ids.contains($0.id) }) {
                        Button("Reproducir") { coordinator.playRecent(item) }
                        Button("Reproducir desde el inicio") {
                            coordinator.playRecentFromBeginning(item)
                        }
                        Button("Localizar archivo…") { coordinator.locateLibraryFile(item.url) }
                        Button("Copiar nombre de archivo") { copyOriginalFilename(item.url.lastPathComponent) }
                        Divider()
                        Button("Quitar de Recientes", role: .destructive) { coordinator.removeRecent(item) }
                    }
                } primaryAction: { ids in
                    if let item = coordinator.recentItems.first(where: { ids.contains($0.id) }) {
                        coordinator.playRecent(item)
                    }
                }
            }
            importStatus
            if !coordinator.recentItems.isEmpty {
                Button("Borrar historial", role: .destructive) { confirmingClearRecent = true }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 10)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func recentRow(_ item: RecentMediaItem) -> some View {
        let queued = coordinator.queueItems.first { $0.id == item.id }
        let movie = queued != nil ? queued?.movieTitle : item.movieTitle
        let measured = coordinator.libraryAnalysis?.path == item.path ? coordinator.probeInfo : nil
        let detail = movie?.libraryDetail(measured: measured)
        let unavailable = coordinator.unavailableLibraryPaths.contains(item.path)
        let active = coordinator.isStreaming && coordinator.selectedURL?.path == item.path
        let showDetail = !unavailable && !active && queued?.watched != true
        let title = (showDetail ? movie?.name : movie?.label) ?? queued?.displayTitle ?? item.title
        let progress = LibraryProgress(queued: queued, recent: item, analysis: coordinator.libraryAnalysis)
        let duration = progress.duration
        let start = progress.displayPosition
        return VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: title.softWrappedFilename)
                .font(.body)
                .lineLimit(1)
                .accessibilityLabel(title)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if unavailable {
                    Label("Archivo no disponible", systemImage: "exclamationmark.triangle")
                } else if active {
                    Label(
                        L10n.text(coordinator.isPlaying ? "En reproducción" : "En pausa"),
                        systemImage: coordinator.isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                } else if queued?.watched == true {
                    Label("Visto", systemImage: "checkmark.circle")
                } else if let detail {
                    HStack(spacing: 6) {
                        ViewThatFits(in: .horizontal) {
                            ForEach(MovieTitle.detailVariants(detail), id: \.self) { variant in
                                Text(verbatim: variant).lineLimit(1)
                            }
                        }
                        .accessibilityLabel(detail)
                        if start > 0 {
                            Spacer(minLength: 0)
                            let time = TimeFormatting.duration(start)
                            Label(time, systemImage: "play.circle")
                                .fixedSize()
                                .accessibilityLabel(L10n.format("Continuar en %@", time))
                        }
                    }
                } else if start > 0 {
                    HStack(spacing: 8) {
                        Text(L10n.format("Continuar en %@", TimeFormatting.duration(start)))
                            .layoutPriority(1)
                        if duration > 0 {
                            ProgressView(value: start / duration)
                                .controlSize(.small)
                                .frame(maxWidth: 48)
                        }
                    }
                } else if duration > 0 {
                    Text(TimeFormatting.duration(duration))
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 5)
        .frame(minHeight: 44, alignment: .leading)
    }

    @ViewBuilder
    private var importStatus: some View {
        let message = coordinator.libraryImportMessage
        let issues = coordinator.libraryImportIssues
        if coordinator.isImportingLibrary {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(message).font(.caption).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Cancelar") { coordinator.cancelLibraryImport() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 12)
        } else if !message.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 4) {
                    if !issues.isEmpty && issues != [message] {
                        DisclosureGroup {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 6) {
                                    ForEach(issues.indices, id: \.self) { index in
                                        Text(verbatim: issues[index])
                                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    }
                                }.padding(.trailing, 8)
                            }
                            .frame(maxHeight: 120)
                        } label: {
                            Text(message).help("Detalles de importación")
                        }
                        .disclosureGroupStyle(SectionDisclosureStyle())
                    } else if issues.isEmpty {
                        Text(message)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    } else {
                        let detail = Text(verbatim: message)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .help(message)
                        ViewThatFits(in: .vertical) {
                            detail
                            ScrollView { detail.padding(.trailing, 8) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 88, alignment: .topLeading)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Button {
                        coordinator.dismissImportReceipt()
                    } label: {
                        Label("Cerrar aviso de importación", systemImage: "xmark")
                            .labelStyle(.iconOnly)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help("Cerrar aviso de importación")
                }
                if coordinator.libraryTab == .recent, coordinator.importedFileCount > 0 {
                    Button("Ver playlist") { coordinator.libraryTab = .playlist }
                        .buttonStyle(.link)
                }
            }
            .font(.callout)
            .padding(.horizontal, 12)
        }
    }

    private var playlistView: some View {
        VStack(spacing: 8) {
            if coordinator.queueItems.isEmpty {
                LibraryEmptyView(
                    symbol: "list.bullet.rectangle.portrait",
                    text: "Añade películas y ordénalas para reproducirlas seguidas")
            } else {
                NativeSeasonOutline(streamCoordinator: coordinator)
            }
            importStatus
            Button {
                coordinator.addToQueue()
            } label: {
                Label("Añadir a la playlist…", systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 15).padding(.bottom, 10)
        }
        .frame(maxHeight: .infinity)
    }
}

struct InspectorTrackMenu: View {
    let title: LocalizedStringKey
    @Binding var selection: String?
    let options: [InspectorTrackOption]
    let off: String

    var body: some View {
        let current = options.first { $0.id == selection }
        return Menu {
            Picker(title, selection: $selection) {
                Text(verbatim: off).tag(String?.none)
                ForEach(options) { option in
                    Text(verbatim: option.detail).tag(Optional(option.id))
                }
            }
            .labelsHidden()
            .pickerStyle(.inline)
        } label: {
            Text(verbatim: current?.name ?? off)
                .lineLimit(3)
                .truncationMode(.middle)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .help(current?.detail ?? off)
        .accessibilityLabel(Text(title))
        .accessibilityValue(current?.detail ?? off)
    }
}

struct TrackSettingsView: View {
    @Bindable var coordinator: StreamCoordinator
    @Binding var isPresented: Bool
    @AirCillerState private var showingOpenSubtitles = false
    @AirCillerState private var showingSynchronization = false
    @AirCillerState private var showingAudioOptions = false
    @AirCillerState private var showingSubtitleOptions = false
    @AirCillerState private var draft: TrackSettings
    @AirCillerState private var draftIssue: String?
    @AirCillerState private var original: TrackSettings
    private let videoURL: URL?
    private let onApplied: () -> Void

    init(coordinator: StreamCoordinator, isPresented: Binding<Bool>, onApplied: @escaping () -> Void = {}) {
        self.coordinator = coordinator
        _isPresented = isPresented
        _original = AirCillerState(initialValue: coordinator.trackSettings)
        _draft = AirCillerState(initialValue: coordinator.trackSettings)
        videoURL = coordinator.selectedURL
        self.onApplied = onApplied
    }

    private var selectedAudioTrack: AudioTrack? {
        coordinator.audioTracks.first { $0.id == draft.audioID }
    }

    private var selectedSubtitle: SubtitleTrack? {
        coordinator.subtitleTracks.first { $0.id == draft.subtitleID }
    }

    private var canApply: Bool {
        audioOutputAvailable
            && draft.canApply(
                replacing: original,
                current: coordinator.trackSettings,
                sameMedia: coordinator.selectedURL == videoURL,
                controlsEnabled: coordinator.commandAvailability.canEditTracks
            )
    }

    private var audioOutputAvailable: Bool {
        draft.hasSupportedAudioOutput(audio: selectedAudioTrack, isHDR: coordinator.probeInfo?.isHDR)
    }

    private var hasConflict: Bool {
        draft.conflicts(replacing: original, current: coordinator.trackSettings)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Audio y subtítulos").font(.headline)
                Spacer()
                Button {
                    isPresented = false
                } label: {
                    Label("Cerrar", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L10n.text("Cerrar"))
                .help(L10n.text("Cerrar"))
            }
            .padding(.horizontal, 18)
            .padding(.top, 21)
            .padding(.bottom, 7)
            if let videoURL {
                Group {
                    if videoURL == coordinator.selectedURL, let episode = coordinator.sessionEpisode {
                        Text(verbatim: "\(episode.series) · \(episode.episode)")
                            .lineLimit(3)
                            .textSelection(.enabled)
                    } else {
                        let movie = MovieTitle(stem: videoURL.deletingPathExtension().lastPathComponent)
                        Text.selectableFilename(movie?.label ?? videoURL.lastPathComponent)
                            .lineLimit(2)
                            .truncationMode(movie == nil ? .middle : .tail)
                    }
                }
                .copyFilenameMenu(videoURL.lastPathComponent)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .truncationMode(.middle)
                .help(videoURL.lastPathComponent)
                .accessibilityLabel(videoURL.lastPathComponent)
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
                if coordinator.isAnalyzing {
                    ProgressView("Analizando la película…")
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if coordinator.probeInfo == nil {
                    ContentUnavailableView(
                        "Pistas no disponibles", systemImage: "captions.bubble",
                        description: coordinator.unsupportedVideoCodec == nil
                            ? Text("Las pistas aparecerán cuando AirCiller pueda leer el archivo.") : nil
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    editor
                }
            } else {
                ContentUnavailableView(
                    "Sin película", systemImage: "captions.bubble",
                    description: Text("Abre un vídeo para elegir las pistas.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: draft) { previous, current in
            if previous.subtitleID != current.subtitleID || current == original { draftIssue = nil }
        }
        .onChange(of: draft.editorRefresh(replacing: original, current: coordinator.trackSettings)) { _, current in
            guard let current, videoURL == coordinator.selectedURL else { return }
            draft = current
            original = current
        }
        .sheet(isPresented: $showingOpenSubtitles) {
            if let videoURL {
                OpenSubtitlesSearchView(
                    videoURL: videoURL,
                    episode: videoURL == coordinator.selectedURL ? coordinator.sessionEpisode : nil,
                    preferredLanguage: coordinator.preferredSubtitleLanguage
                ) { url, result in
                    if let track = coordinator.registerDownloadedSubtitle(url, result: result, for: videoURL) {
                        draftIssue = nil
                        draft.subtitleID = track.id
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var editor: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    trackHeading(
                        "Audio", detail: selectedAudioTrack?.inspectorDetail(outputMode: draft.audioOutputMode))
                    InspectorTrackMenu(
                        title: "Audio", selection: selectedAudio,
                        options: InspectorTrackOption.audio(coordinator.audioTracks),
                        off: L10n.text("Sin audio"))
                    if draft.audioID != nil && draft.audioOutputMode != .original && !showingAudioOptions {
                        Text(
                            coordinator.preparedPlaybackInformation?.convertedAudioLabel(
                                for: draft.audioID, mode: draft.audioOutputMode) ?? draft.audioOutputMode.explanation
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    trackHeading("Subtítulos", detail: selectedSubtitle?.inspectorDetail)
                    InspectorTrackMenu(
                        title: "Subtítulos", selection: subtitleSelection,
                        options: InspectorTrackOption.subtitles(coordinator.subtitleTracks),
                        off: L10n.text("Desactivados"))
                    if let reason = selectedSubtitle?.unsupportedReason {
                        Label(L10n.text(reason), systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    } else if coordinator.preparedPlaybackInformation?.hasRecognized(selectedSubtitle) != true,
                        let notice = selectedSubtitle?.selectionNotice
                    {
                        Text(notice)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            DisclosureGroup("Sincronización", isExpanded: $showingSynchronization) {
                delayControl(
                    "Audio (s)", value: $draft.audioDelay, original: original.audioDelay, range: -5...5, step: 0.05
                )
                .disabled(selectedAudioTrack == nil)
                if draft.hasAdjustedAudioTimeline(
                    isHDR: coordinator.probeInfo?.isHDR,
                    hasSelectedAudio: selectedAudioTrack != nil
                ) {
                    Text(draft.adjustedAudioTimelineExplanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                delayControl(
                    "Subtítulos (s)", value: $draft.subtitleDelay, original: original.subtitleDelay, range: -10...10,
                    step: 0.1
                )
                .disabled(selectedSubtitle?.isSelectable != true)
                Text(
                    selectedAudioTrack == nil && selectedSubtitle?.isSelectable != true
                        ? L10n.text("Elige una pista para ajustar la sincronización.")
                        : L10n.text("Un valor positivo retrasa la pista; uno negativo la adelanta.")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            DisclosureGroup("Opciones de audio", isExpanded: $showingAudioOptions) {
                VStack(alignment: .leading, spacing: 3) {
                    trackHeading("Formato de salida", detail: nil)
                    Picker("Formato de salida", selection: $draft.audioOutputMode) {
                        ForEach(AudioOutputMode.allCases) { mode in
                            Text(mode.inspectorTitle).tag(mode)
                                .disabled(
                                    (mode == .losslessFLAC && abs(draft.audioDelay) >= 0.001)
                                        || !mode.isAvailable(
                                            audio: selectedAudioTrack,
                                            isDirectMP4: coordinator.probeInfo?.isHDR == true && draft.subtitleID != nil
                                        ))
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .help(draft.audioOutputMode.title)
                    .accessibilityValue(draft.audioOutputMode.title)
                    .disabled(draft.audioID == nil)
                }
                Text(draft.audioID == nil ? L10n.text("Sin audio") : draft.audioOutputMode.explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup("Opciones de subtítulos", isExpanded: $showingSubtitleOptions) {
                Button {
                    if let track = coordinator.chooseExternalSubtitle(onIssue: { draftIssue = $0 }) {
                        draftIssue = nil
                        draft.subtitleID = track.id
                    }
                } label: {
                    Label("Añadir archivo…", systemImage: "plus")
                }
                .help("Añadir archivo de subtítulos…")
                .accessibilityLabel(L10n.text("Añadir archivo de subtítulos…"))
                Button {
                    showingOpenSubtitles = true
                } label: {
                    Label("OpenSubtitles…", systemImage: "magnifyingglass")
                }
                .help("Buscar en OpenSubtitles…")
                .accessibilityLabel(L10n.text("Buscar en OpenSubtitles…"))
                Text(
                    selectedSubtitle?.stylingNotice
                        ?? L10n.text("El tamaño y la posición dependen de los ajustes del receptor.")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                if coordinator.subtitleTracks.contains(where: \.isDescribedAsSDH) {
                    Text("SDH incluye diálogo, identificación del hablante y descripciones de sonidos o música.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .disclosureGroupStyle(SectionDisclosureStyle())
        .disabled(!coordinator.commandAvailability.canEditTracks)
        VStack(alignment: .leading, spacing: 12) {
            if hasConflict {
                Text(
                    "Las pistas han cambiado mientras editabas. Carga los ajustes actuales para descartar este borrador y seguir editando."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Button("Cargar pistas actuales") {
                    let current = coordinator.trackSettings
                    draft = current
                    original = current
                }
            } else if !audioOutputAvailable {
                Text("No se puede aplicar esta salida de audio. Elige otro formato o restablece la sincronía.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let draftIssue {
                Label(draftIssue, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            } else if draft != original && coordinator.isStreaming {
                Text("La película se preparará con estas pistas y continuará desde la posición actual.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if draft != original {
                Text("Los cambios se aplicarán al iniciar la reproducción.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancelar") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Aplicar cambios") {
                    guard canApply else { return }
                    draftIssue = nil
                    guard coordinator.applyTrackSettings(draft, onTrackIssue: { draftIssue = $0.message })
                    else { return }
                    draft = coordinator.trackSettings
                    original = draft
                    onApplied()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canApply || selectedSubtitle?.isSelectable == false)
            }
        }
        .padding(18)
    }

    private func trackHeading(_ title: LocalizedStringKey, detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).fixedSize()
            Spacer(minLength: 0)
            if let detail {
                Text(detail)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func delayControl(
        _ title: String, value: Binding<Double>, original: Double, range: ClosedRange<Double>, step: Double
    ) -> some View {
        let stepped = Binding(
            get: { value.wrappedValue },
            set: { value.wrappedValue = TrackSettings.steppedDelay($0, original: original) }
        )
        return LabeledContent {
            HStack(spacing: 6) {
                Stepper(value: stepped, in: range, step: step) {
                    Text(String(format: "%+.2f", locale: L10n.locale, value.wrappedValue))
                        .monospacedDigit()
                }
                .accessibilityLabel(L10n.text(title))
                Button {
                    value.wrappedValue = 0
                } label: {
                    Label("Restablecer", systemImage: "arrow.counterclockwise")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Restablecer")
                .accessibilityLabel(L10n.format("Restablecer %@", L10n.text(title)))
                .disabled(value.wrappedValue == 0)
            }
        } label: {
            Text(L10n.text(title))
        }
    }

    private var selectedAudio: Binding<String?> {
        Binding(
            get: { draft.audioID },
            set: { draft.selectAudio($0, original: original) }
        )
    }

    private var subtitleSelection: Binding<String?> {
        Binding(
            get: { draft.subtitleID },
            set: { draft.selectSubtitle($0, original: original) }
        )
    }
}

struct LibraryEmptyView: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 30))
            Text(L10n.text(text))
                .font(.callout)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.tertiary)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AirPlayDevicePicker: View {
    var controller: AirPlayController

    var body: some View {
        Menu {
            if controller.devices.isEmpty {
                Text(L10n.text(controller.isScanning ? "Buscando…" : "No se encontraron destinos AirPlay"))
            } else {
                ForEach(controller.devices) { device in
                    Button {
                        Task { await controller.selectDevice(device.id) }
                    } label: {
                        Label(
                            device.name,
                            systemImage: controller.selectedDeviceID == device.id
                                ? "checkmark.circle.fill" : "airplayvideo"
                        )
                    }
                    .help(device.detail)
                    .disabled(controller.isSessionActive)
                }
            }
            Divider()
            if let device = controller.selectedDevice {
                Button {
                    guard controller.selectedDeviceID == device.id else { return }
                    if controller.needsAuthorizationLookup {
                        Task { await controller.retryAuthorizationLookup(for: device.id) }
                    } else {
                        controller.beginPairing()
                    }
                } label: {
                    if controller.authorizationState == .checking {
                        Label("Comprobando autorización…", systemImage: "lock")
                    } else if controller.needsAuthorizationLookup {
                        Label("Comprobar autorización", systemImage: "lock")
                    } else {
                        Label(
                            controller.requiresPairing ? "Autorizar AirCiller…" : "Renovar autorización…",
                            systemImage: "lock.open")
                    }
                }
                .disabled(
                    controller.authorizationState == .checking || controller.isSessionActive || controller.isScanning
                        || controller.isResettingAuthorization || controller.isPairingPresented)
            }
            Button {
                Task { await controller.refreshDevices() }
            } label: {
                Label("Buscar destinos AirPlay", systemImage: "arrow.clockwise")
            }
            .disabled(controller.isScanning || controller.isSessionActive)
        } label: {
            HStack(spacing: 7) {
                if controller.isScanning {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: controller.isConnected ? "airplayvideo.circle.fill" : "airplayvideo")
                        .foregroundStyle(.primary)
                }
                Text(controller.destinationName)
                    .lineLimit(1)
            }
        }
        .menuStyle(.button)
        .frame(minWidth: 128)
        .help(controller.selectedDevice?.detail ?? L10n.text(controller.status))
    }
}

struct AirPlayPairingView: View {
    var controller: AirPlayController
    @AirCillerState private var pin = ""
    @FocusState private var enteringCode: Bool

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 10) {
                if case .failed = controller.pairingState {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                    Text("No se pudo autorizar")
                        .font(.title2.bold())
                } else {
                    Image(systemName: "airplayvideo")
                        .foregroundStyle(.secondary)
                    Text(L10n.format("Autorizar AirCiller en %@", controller.destinationName))
                        .font(.title2.bold())
                        .lineLimit(3)
                        .help(controller.destinationName)
                }
            }
            .font(.system(size: 36, weight: .regular))
            .accessibilityElement(children: .combine)

            pairingContent

            HStack {
                Spacer()
                Button("Cancelar") { controller.cancelPairing() }
                    .keyboardShortcut(.cancelAction)
                switch controller.pairingState {
                case .waitingForPIN:
                    Button("Autorizar", action: submitPIN)
                        .keyboardShortcut(.defaultAction)
                        .disabled(pin.count != 4)
                case .failed:
                    Button("Volver a intentar") { controller.retryPairing() }
                        .keyboardShortcut(.defaultAction)
                default:
                    EmptyView()
                }
            }
            .padding(.top, 4)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(width: 420)
        .frame(minHeight: 272)
        .onChange(of: controller.pairingState, initial: true) {
            enteringCode = controller.pairingState == .waitingForPIN
            if !enteringCode { pin = "" }
        }
    }

    @ViewBuilder
    private var pairingContent: some View {
        switch controller.pairingState {
        case .idle, .starting:
            ProgressView("Solicitando un código…")
        case .waitingForPIN:
            VStack(spacing: 10) {
                Text("Introduce el código de cuatro cifras que aparece en pantalla.")
                SecureField("Código", text: pinBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.title2.monospacedDigit())
                    .frame(width: 130)
                    .focused($enteringCode)
                    .onSubmit(submitPIN)
                Text("El código se procesa solo en este Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .verifying:
            ProgressView("Comprobando el código…")
        case .success:
            Label("Autorización completada", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
        case .failed(let message):
            let explanation = Text(L10n.text(message))
            ViewThatFits(in: .vertical) {
                explanation.fixedSize(horizontal: false, vertical: true)
                ScrollView { explanation.frame(maxWidth: .infinity) }
                    .frame(height: 140)
            }
            .frame(maxHeight: 140)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func submitPIN() {
        guard controller.pairingState == .waitingForPIN, pin.count == 4 else { return }
        let submitted = pin
        pin = ""
        controller.submitPairingPIN(submitted)
    }

    private var pinBinding: Binding<String> {
        Binding(
            get: { pin },
            set: { value in
                pin = String(value.filter(\.isNumber).prefix(4))
            }
        )
    }
}

extension Color {
    static let airCillerYellow = Color(nsColor: .systemYellow)
}

extension View {
    func copyFilenameMenu(_ filename: String) -> some View {
        contextMenu {
            Button("Copiar nombre de archivo") {
                copyOriginalFilename(filename)
            }
        }
    }
}

extension Text {
    // Keep copyable text verbatim. Filenames are identifiers, so don't use
    // dictionary hyphenation or insert invisible characters to break lines.
    static func selectableFilename(_ name: String) -> some View {
        Text(verbatim: name)
            .typesettingLanguage(Locale.Language(identifier: "zxx"))
            .textSelection(.enabled)
    }
}

extension String {
    var softWrappedFilename: String {
        replacingOccurrences(of: ".", with: ".\u{200B}")
            .replacingOccurrences(of: "-", with: "-\u{200B}")
            .replacingOccurrences(of: "_", with: "_\u{200B}")
    }
}
