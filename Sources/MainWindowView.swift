import AppKit
import SwiftUI

private typealias WindowState<Value> = SwiftUI.State<Value>

/// The session and the library selection are deliberately independent.
struct ContentView: View {
    @Bindable var coordinator: StreamCoordinator
    let appDelegate: AirCillerAppDelegate
    @Environment(\.undoManager) private var undoManager
    @WindowState private var showingTracks = true
    @WindowState private var trackEditingID = UUID()
    @WindowState private var showingStreamInfo = false
    @WindowState private var scrub = TimelineScrub()
    @FocusState private var focusedControl: SessionPresentation.Control?

    // Hide an empty inspector without changing the user's choice for the next file.
    private var tracksPresented: Binding<Bool> {
        Binding(
            get: { coordinator.selectedURL != nil && showingTracks },
            set: { if coordinator.selectedURL != nil { showingTracks = $0 } })
    }

    private var tracksButtonTitle: String {
        L10n.text(tracksPresented.wrappedValue ? "Ocultar audio y subtítulos" : "Mostrar audio y subtítulos")
    }

    var body: some View {
        NavigationSplitView {
            LibrarySidebar(coordinator: coordinator)
                .navigationSplitViewColumnWidth(min: 190, ideal: 225, max: 310)
        } detail: {
            mainContent
                .background(.background)
                .inspector(isPresented: tracksPresented) {
                    // Keep the inspector's scrolling editor inside the split
                    // viewport; its intrinsic height must not resize every column.
                    GeometryReader { viewport in
                        TrackSettingsView(
                            coordinator: coordinator, isPresented: $showingTracks,
                            onApplied: restoreSessionFocus
                        )
                        .id(trackEditingID)
                        .frame(width: viewport.size.width, height: viewport.size.height)
                    }
                    .inspectorColumnWidth(min: 245, ideal: 265, max: 310)
                }
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            coordinator.togglePlayback()
                        } label: {
                            Label(
                                coordinator.isPlaying ? "Pausa" : "Reproducir",
                                systemImage: coordinator.isPlaying ? "pause.fill" : "play.fill"
                            )
                        }
                        .help(L10n.text(coordinator.isPlaying ? "Pausa" : "Reproducir"))
                        .disabled(!coordinator.commandAvailability.canTogglePlayback)
                        Button {
                            coordinator.stop()
                        } label: {
                            Label("Detener", systemImage: "stop.fill")
                        }
                        .help("Detener")
                        .disabled(!coordinator.commandAvailability.canStop)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        AirPlayDevicePicker(controller: coordinator.airPlay)
                            .disabled(coordinator.isPreparing)
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            coordinator.chooseVideos()
                        } label: {
                            Label("Abrir vídeo o carpeta", systemImage: "plus")
                        }
                        .help("Abrir vídeo o carpeta")
                        .disabled(coordinator.libraryNeedsRecovery)
                        Button {
                            showingStreamInfo.toggle()
                        } label: {
                            Label("Información de reproducción", systemImage: "info.circle")
                        }
                        .help("Información de reproducción")
                        .disabled(coordinator.probeInfo == nil)
                        .popover(isPresented: $showingStreamInfo) {
                            PlaybackInformationView(coordinator: coordinator)
                        }
                        Button {
                            if showingTracks {
                                showingTracks = false
                            } else {
                                presentTracks()
                            }
                        } label: {
                            Label(tracksButtonTitle, systemImage: "sidebar.right")
                        }
                        .help(tracksButtonTitle)
                        .disabled(coordinator.selectedURL == nil)
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(isPresented: $coordinator.showConversionAlert) {
            let request = coordinator.remoteConversionDecisionID
            let selected = coordinator.audioForConversion
            AudioPlaybackOptions(
                reason: coordinator.conversionReason,
                alternatives: selected?.originalAlternatives(in: coordinator.audioTracks) ?? [],
                unchangedOriginalID: coordinator.unchangedOriginalID,
                offersFLAC: coordinator.canOfferLosslessAudioConversion
            ) { choice in
                guard request != nil, request == coordinator.remoteConversionDecisionID else { return }
                switch choice {
                case .cancel:
                    coordinator.cancelAudioConversion()
                case .use(let track):
                    guard selected == coordinator.audioForConversion else { return }
                    coordinator.useOriginalAlternative(track)
                case .convert(let mode):
                    guard selected == coordinator.audioForConversion else { return }
                    coordinator.confirmAudioConversion(to: mode)
                }
            }
        }
        .sheet(
            isPresented: Binding(
                get: { coordinator.airPlay.isPairingPresented },
                set: { presented in
                    if !presented, coordinator.airPlay.isPairingPresented {
                        coordinator.airPlay.cancelPairing()
                    }
                }
            )
        ) {
            AirPlayPairingView(controller: coordinator.airPlay)
        }
        .onAppear {
            coordinator.setLibraryUndoManager(undoManager)
            appDelegate.installOpenHandler { coordinator.handleURLs($0) }
        }
        .onDisappear {
            coordinator.cancelLibraryImport()
            appDelegate.removeOpenHandler()
            coordinator.stop(resetStatus: false)
        }
        .onChange(of: undoManager) { _, manager in
            coordinator.setLibraryUndoManager(manager)
        }
        .onChange(of: coordinator.defersUpdateChecks, initial: true) { _, busy in
            appDelegate.updateController.setPlaybackBusy(busy)
        }
        .onChange(of: coordinator.isAnalyzing) { _, _ in
            // Reset stale track drafts at analysis boundaries, keeping the
            // inspector visible unless the user explicitly hides it.
            trackEditingID = UUID()
        }
        .onChange(of: coordinator.selectedURL) { _, _ in
            trackEditingID = UUID()
        }
        .onChange(of: showingTracks) { _, shown in
            if !shown { restoreSessionFocus() }
        }
        .dropDestination(for: URL.self) { urls, _ in
            coordinator.handleURLs(urls)
            return !urls.isEmpty
        }
    }

    private func presentTracks() {
        trackEditingID = UUID()
        showingTracks = true
    }

    private func restoreSessionFocus() {
        let discoveryAction =
            coordinator.discoveryStartTime != nil && !coordinator.airPlay.isScanning
            && (coordinator.discoveryNeedsRetry || needsDestinationChoice)
        focusedControl = presentation.inspectorFocus(
            browsing: coordinator.seasonPreview != nil || coordinator.libraryPreview != nil,
            discoveryAction: discoveryAction)
    }

    private var needsDestinationChoice: Bool {
        coordinator.airPlay.selectedDevice == nil && coordinator.airPlay.devices.count > 1
    }

    private var mainContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let season = coordinator.seasonPreview
                let preview = coordinator.libraryPreview
                let browsing = season != nil || preview != nil
                let showSession = coordinator.selectedURL != nil || !browsing
                if showSession {
                    if coordinator.selectedURL != nil {
                        sessionHeader.padding(.bottom, browsing ? 12 : 20)
                    }
                    session.frame(maxWidth: .infinity, minHeight: browsing ? 150 : 190)
                }
                if showSession && browsing { Divider().padding(.vertical, 12) }
                if let season {
                    seasonContinuation(season.folder, target: season.target)
                } else if let preview {
                    selectionDetail(preview)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var presentation: SessionPresentation {
        coordinator.sessionPresentation
    }

    private var sessionHeader: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(sessionEyebrow)
                .font(.subheadline)
                .foregroundStyle(coordinator.hasError ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let filename = coordinator.selectedURL?.lastPathComponent ?? ""
            let stem = coordinator.selectedURL?.deletingPathExtension().lastPathComponent ?? ""
            let unavailable = coordinator.unavailableSessionItem
            let movie = unavailable == nil ? MovieTitle(stem: stem) : nil
            let title =
                unavailable?.readableTitle
                ?? (coordinator.probeInfo == nil ? movie?.label : movie?.name) ?? stem
            Group {
                if let episode = coordinator.sessionEpisode {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: episode.series)
                            .font(.title.weight(.semibold)).lineLimit(2)
                        Text(verbatim: episode.episode)
                            .font(.headline).lineLimit(3)
                    }
                    .textSelection(.enabled)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(filename)
                } else {
                    Text.selectableFilename(title)
                        .font(.title.weight(.semibold))
                        .lineLimit(3)
                        .truncationMode(movie == nil ? .middle : .tail)
                        .accessibilityLabel(filename)
                }
            }
            .help(filename)
            .copyFilenameMenu(filename)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            if let probe = coordinator.probeInfo {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: sessionMetadata(year: movie?.year))
                        .font(.callout)
                    let format = [
                        coordinator.selectedURL.flatMap { probe.containerLabel(for: $0) },
                        movie?.release.source, probe.videoLabel, probe.sizeLabel,
                    ].compactMap { $0 }.joined(separator: " · ")
                    Text(verbatim: format)
                        .font(.subheadline)
                        .help(filename)
                }
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if coordinator.selectedAudio != nil,
                coordinator.audioOutputMode != .original || coordinator.selectedAudio?.canPassThrough == false
            {
                Text(L10n.text(coordinator.audioPlan))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var sessionEyebrow: String {
        if checkingDestination {
            return L10n.format("Comprobando autorización con %@…", coordinator.airPlay.destinationName)
        }
        if coordinator.discoveryStartTime != nil, coordinator.airPlay.isScanning {
            return L10n.text("Buscando destinos AirPlay…")
        }
        if coordinator.hasError { return L10n.text(coordinator.status) }
        switch presentation {
        case .empty:
            return ""
        case .ready:
            return coordinator.willReplayFromStart
                ? L10n.text("Reproducción terminada") : L10n.text("Lista para reproducir")
        case .playing:
            return L10n.format("Reproduciendo en %@", coordinator.airPlay.destinationName)
        case .paused:
            return L10n.format("En pausa en %@", coordinator.airPlay.destinationName)
        case .unprepared, .analyzing, .waiting, .preparing, .error:
            return L10n.text(coordinator.status)
        }
    }

    private var checkingDestination: Bool {
        presentation == .waiting && coordinator.airPlay.authorizationState == .checking
            && coordinator.discoveryStartTime == nil
    }

    private func sessionMetadata(year: String?) -> String {
        var parts = coordinator.mediaBadges
            .filter { ["resolution", "dynamic-range"].contains($0.id) }
            .map { L10n.text($0.value) }
        if let year { parts.insert(year, at: 0) }
        if let audio = coordinator.selectedAudio {
            parts.append(audio.sessionSummary(outputMode: coordinator.audioOutputMode))
        } else {
            parts.append(L10n.text("Sin audio"))
        }
        parts.append(
            coordinator.selectedSubtitle.map { L10n.format("Subtítulos: %@", $0.interpretedName) }
                ?? L10n.text("Sin subtítulos"))
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var session: some View {
        VStack(spacing: 20) {
            switch presentation {
            case .empty:
                ContentUnavailableView {
                    Label("Elige tu próxima película", systemImage: "film")
                } description: {
                    Text("Arrastra un vídeo o una carpeta a esta ventana.")
                } actions: {
                    Button("Abrir…") { coordinator.chooseVideos() }
                        .buttonStyle(.borderedProminent).focused($focusedControl, equals: .open)
                        .disabled(coordinator.libraryNeedsRecovery)
                }
            case .waiting where coordinator.discoveryStartTime != nil:
                if coordinator.airPlay.isScanning {
                    ProgressView().progressViewStyle(.linear).frame(maxWidth: 360)
                        .accessibilityLabel(Text("Buscando destinos AirPlay…"))
                } else if coordinator.discoveryNeedsRetry {
                    if !coordinator.detail.isEmpty {
                        Text(L10n.text(coordinator.detail)).foregroundStyle(.secondary)
                    }
                    Button("Reintentar búsqueda") { coordinator.retryDiscovery() }
                        .buttonStyle(.borderedProminent)
                        .focused($focusedControl, equals: .primary)
                } else if needsDestinationChoice {
                    Menu("Elige un destino AirPlay") {
                        ForEach(coordinator.airPlay.devices) { device in
                            Button(device.name) { Task { await coordinator.airPlay.selectDevice(device.id) } }
                        }
                    }
                    .focused($focusedControl, equals: .primary)
                }
                Button("Cancelar") { coordinator.stop() }
                    .focused($focusedControl, equals: .cancel)
            case .analyzing, .waiting, .preparing:
                if presentation == .preparing,
                    coordinator.preparationProgress > 0, coordinator.preparationProgress < 1
                {
                    ProgressView(value: coordinator.preparationProgress)
                        .frame(maxWidth: 360)
                        .accessibilityLabel(Text(L10n.text(coordinator.status)))
                } else {
                    ProgressView().progressViewStyle(.linear).frame(maxWidth: 360)
                        .accessibilityLabel(Text(sessionEyebrow))
                }
                if !checkingDestination || coordinator.selectedURL == nil {
                    Text(checkingDestination ? sessionEyebrow : L10n.text(coordinator.detail))
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: 360)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Cancelar") { coordinator.stop() }
                    .focused($focusedControl, equals: .cancel)
            case .unprepared, .error:
                Image(systemName: coordinator.hasError ? "exclamationmark.triangle" : "doc.text.magnifyingglass")
                    .font(.title).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(L10n.text(coordinator.detail))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 360)
                    .fixedSize(horizontal: false, vertical: true)
                if let url = coordinator.selectedURL {
                    if let missing = coordinator.unavailableSessionItem {
                        Button("Reintentar") { coordinator.reanalyzeSelection(missing.url) }
                            .buttonStyle(.borderedProminent).focused($focusedControl, equals: .primary)
                        Button("Localizar archivo…") {
                            guard coordinator.unavailableSessionItem?.id == missing.id else { return }
                            coordinator.locateLibraryFile(missing.url)
                        }
                        .buttonStyle(.link)
                    } else if coordinator.unsupportedVideoCodec != nil {
                        Button("Abrir otro vídeo…") { coordinator.chooseVideos() }
                            .buttonStyle(.borderedProminent).focused($focusedControl, equals: .primary)
                            .disabled(coordinator.libraryNeedsRecovery)
                    } else if coordinator.probeInfo == nil {
                        Button("Volver a analizar") { coordinator.reanalyzeSelection(url) }
                            .buttonStyle(.borderedProminent).focused($focusedControl, equals: .primary)
                    } else {
                        playAction
                    }
                }
            case .ready:
                playAction
            case .playing, .paused:
                transport
                if let message = coordinator.movieFileIssue ?? coordinator.trackChangeIssue
                    ?? (coordinator.hasError ? L10n.text(coordinator.detail) : nil)
                {
                    Text(message)
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: 360)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if coordinator.trackChangeIssue != nil, !showingTracks {
                Button("Mostrar audio y subtítulos", action: presentTracks)
                    .buttonStyle(.link)
            }
            if streamNeedsAttention {
                Button {
                    showingStreamInfo = true
                } label: {
                    Label("Revisa la conexión", systemImage: "exclamationmark.triangle")
                }
                .buttonStyle(.link)
            }
        }
    }

    private var playAction: some View {
        VStack(spacing: 8) {
            playDestination
            if let playHint {
                Text(playHint).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }

    private var playHint: String? {
        if coordinator.willReplayFromStart { return L10n.text("Desde el principio") }
        if coordinator.currentTime > 0 {
            return L10n.format("Continuar en %@", TimeFormatting.duration(coordinator.currentTime))
        }
        return presentation == .ready ? TimeFormatting.duration(coordinator.duration) : nil
    }

    private var playDestination: some View {
        let destination = coordinator.airPlay.selectedDevice?.name
        let title = destination.map { L10n.format("Reproducir en %@", $0) } ?? L10n.text("Reproducir por AirPlay")
        return ViewThatFits(in: .horizontal) {
            playbackButton(title).fixedSize()
            VStack(spacing: 8) {
                if let destination {
                    Text(destination)
                        .font(.callout.weight(.medium))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                }
                playbackButton(L10n.text("Reproducir"))
                    .accessibilityLabel(title)
            }
        }
        .help(title)
    }

    private func playbackButton(_ title: String) -> some View {
        Button(title) { coordinator.togglePlayback() }
            .buttonStyle(.borderedProminent)
            .focused($focusedControl, equals: .primary)
            .disabled(!coordinator.commandAvailability.canTogglePlayback)
    }

    private var transport: some View {
        VStack(spacing: 20) {
            timeline.frame(maxWidth: 440)
            if coordinator.chapters.isEmpty {
                transportControls
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 26) {
                        previousChapterButton
                        transportControls
                        nextChapterButton
                    }
                    VStack(spacing: 14) {
                        transportControls
                        HStack(spacing: 26) {
                            previousChapterButton
                            nextChapterButton
                        }
                    }
                }
            }
            if let marker = coordinator.currentChapterSkip {
                Button {
                    coordinator.skipMarkedChapter()
                } label: {
                    Label(L10n.text(marker.kind.actionTitle), systemImage: "forward.end")
                }
                .buttonStyle(.bordered)
                .help(
                    L10n.format(
                        "Marcador del archivo: %@. Saltar a %@.", marker.chapter.title,
                        TimeFormatting.duration(marker.chapter.end)))
            }
        }
    }

    private var transportControls: some View {
        HStack(spacing: 26) {
            transportButton(
                "Retroceder 10 segundos", symbol: "gobackward.10",
                disabled: !coordinator.commandAvailability.canSeek
            ) {
                coordinator.skip(by: -10)
            }
            playButton
            transportButton(
                "Avanzar 10 segundos", symbol: "goforward.10",
                disabled: !coordinator.commandAvailability.canSeek
            ) {
                coordinator.skip(by: 10)
            }
        }
    }

    private var previousChapterButton: some View {
        transportButton(
            "Capítulo anterior", symbol: "backward.end.fill",
            disabled: !coordinator.commandAvailability.canChangeChapter
        ) {
            coordinator.previousChapter()
        }
    }

    private var nextChapterButton: some View {
        transportButton(
            "Capítulo siguiente", symbol: "forward.end.fill",
            disabled: !coordinator.commandAvailability.canChangeChapter
        ) {
            coordinator.nextChapter()
        }
    }

    @ViewBuilder
    private var playButton: some View {
        if #available(macOS 26.0, *) {
            primaryTransportButton.buttonStyle(.glassProminent)
        } else {
            primaryTransportButton.buttonStyle(.borderedProminent)
        }
    }

    private var primaryTransportButton: some View {
        Button {
            coordinator.togglePlayback()
        } label: {
            Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                .font(.title3).frame(width: 26, height: 32)
        }
        .buttonBorderShape(.circle).controlSize(.large)
        .accessibilityLabel(coordinator.isPlaying ? Text("Pausa") : Text("Reproducir"))
        .help(L10n.text(coordinator.isPlaying ? "Pausa" : "Reproducir"))
        .focused($focusedControl, equals: .primary)
        .disabled(!coordinator.commandAvailability.canTogglePlayback)
    }

    private var timeline: some View {
        let session = coordinator.timelineSessionID
        let position = scrub.preview(in: session) ?? coordinator.currentTime
        return VStack(spacing: 3) {
            Slider(
                value: Binding(
                    get: { scrub.preview(in: session) ?? coordinator.currentTime },
                    set: { scrub.move(to: $0, in: session) }
                ),
                in: 0...(coordinator.duration.isFinite ? max(coordinator.duration, 1) : 1),
                onEditingChanged: { editing in
                    if editing {
                        if session == coordinator.timelineSessionID { scrub.begin(in: session) }
                    } else if let time = scrub.finish(in: session, current: coordinator.timelineSessionID) {
                        coordinator.seek(to: time)
                    }
                }
            )
            .accessibilityLabel("Posición de reproducción")
            .accessibilityValue(
                L10n.format(
                    "%@ de %@", TimeFormatting.duration(position),
                    TimeFormatting.duration(coordinator.duration))
            )
            .disabled(!coordinator.commandAvailability.canSeek)
            HStack {
                Text(TimeFormatting.duration(position))
                Spacer()
                Text(TimeFormatting.duration(coordinator.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func transportButton(
        _ title: String, symbol: String, disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2)
                .frame(width: 28, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.text(title))
        .accessibilityLabel(L10n.text(title))
        .disabled(disabled)
    }

    private func seasonContinuation(_ season: SeasonFolder, target: SeasonContinuation?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Temporada seleccionada").font(.caption).foregroundStyle(.secondary)
            Text(season.title.softWrappedFilename)
                .font(.headline)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(season.title)
                .accessibilityLabel(season.title)
                .fixedSize(horizontal: false, vertical: true)
            if let target {
                Text.selectableFilename(target.item.displayTitle)
                    .font(.subheadline)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(target.item.url.lastPathComponent)
                    .accessibilityLabel(target.item.displayTitle)
                    .accessibilityValue(target.item.url.lastPathComponent)
                    .fixedSize(horizontal: false, vertical: true)
                Text(
                    target.displayPosition > 0
                        ? L10n.format("Continuar en %@", TimeFormatting.duration(target.displayPosition))
                        : L10n.text("Desde el principio")
                )
                .font(.subheadline).foregroundStyle(.secondary)
                locateMissingSelection
                Button {
                    if coordinator.continueSeason(season.id, expecting: target.item.id) { focusedControl = .primary }
                } label: {
                    Label("Continuar temporada", systemImage: "play.fill")
                }
                .disabled(!coordinator.canContinueSeason)
                .focused($focusedControl, equals: .selection)
            } else {
                Text("Temporada completada")
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var locateMissingSelection: some View {
        if let url = coordinator.unavailableSelection {
            VStack(alignment: .leading, spacing: 3) {
                Label("Archivo no disponible", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Button("Localizar archivo…") {
                    guard coordinator.unavailableSelection == url else { return }
                    coordinator.locateLibraryFile(url)
                }
                .disabled(presentation.isBusy || coordinator.libraryNeedsRecovery)
                .buttonStyle(.link)
                .help(
                    "No se pudo acceder al archivo. Conecta el disco y vuelve a intentarlo o elige su nueva ubicación.")
            }
            .font(.callout)
        }
    }

    private func selectionDetail(_ preview: LibraryPreview) -> some View {
        let filename = preview.url.lastPathComponent
        let title = VStack(alignment: .leading, spacing: 4) {
            Text("Selección en la biblioteca")
                .font(.caption).foregroundStyle(.secondary)
            Text.selectableFilename(preview.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(3)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
                .help(filename)
                .copyFilenameMenu(filename)
                .accessibilityLabel(preview.title)
                .accessibilityValue(filename)
        }
        .accessibilityElement(children: .combine)
        let description = VStack(alignment: .leading, spacing: 6) {
            title
            locateMissingSelection
        }
        let play = Button(L10n.text(preview.playAction)) {
            guard coordinator.libraryPreview == preview else { return }
            switch preview {
            case .queued(let item): coordinator.playQueueItem(item)
            case .recent(let item): coordinator.playRecent(item)
            }
            focusedControl = .primary
        }
        .disabled(presentation.isBusy || coordinator.libraryNeedsRecovery)
        .focused($focusedControl, equals: .selection)

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) {
                description
                Spacer(minLength: 10)
                play
            }
            VStack(alignment: .leading, spacing: 12) {
                description
                play
            }
        }
    }

    private var streamNeedsAttention: Bool {
        [.tight, .insufficient, .error].contains(coordinator.streamHealthLevel)
    }
}

/// A pending decision is never an implicit conversion. Keep the action
/// visible even when the file supplies very long track names.
struct AudioPlaybackOptions: View {
    enum Choice {
        case use(AudioTrack)
        case convert(AudioOutputMode)
        case cancel
    }

    let reason: String
    let alternatives: [AudioTrack]
    let unchangedOriginalID: String?
    let offersFLAC: Bool
    let choose: (Choice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Opciones para reproducir el audio").font(.headline)
            Text(reason).fixedSize(horizontal: false, vertical: true)
            if !alternatives.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(
                        alternatives.count == 1
                            ? L10n.text("Otra pista del mismo idioma")
                            : L10n.format("Otras pistas del mismo idioma (%lld)", Int64(alternatives.count))
                    )
                    .font(.subheadline.weight(.semibold))
                    ViewThatFits(in: .vertical) {
                        rows.fixedSize(horizontal: false, vertical: true)
                        ScrollView { rows }
                    }
                    .frame(maxHeight: 200)
                }
            }
            Divider()
            Text(
                "Si conviertes el audio, se aplicará la misma opción a los episodios equivalentes de esta sesión. El permiso termina al detener o elegir otra reproducción."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancelar", role: .cancel) { choose(.cancel) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if offersFLAC {
                    Button("Convertir a FLAC sin pérdida") { choose(.convert(.losslessFLAC)) }
                }
                Button("Convertir a E-AC-3 (hasta 5.1)") { choose(.convert(.compatible)) }
            }
        }
        .padding(20)
        .frame(width: 540)
        .interactiveDismissDisabled()
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(alternatives) { track in
                if track.id != alternatives.first?.id { Divider() }
                let format = "#\(track.streamIndex) · \(track.interpretedName) · \(track.technicalDescription)"
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(format).fontWeight(.medium)
                        if let name = track.title?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                            Text(name)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .help(track.displayName)
                    Spacer(minLength: 0)
                    if track.id == unchangedOriginalID {
                        Label("En uso", systemImage: "checkmark")
                            .foregroundStyle(.secondary).fixedSize()
                    } else {
                        Button("Usar sin convertir") { choose(.use(track)) }
                            .fixedSize()
                            .accessibilityLabel(
                                L10n.format("Usar %@ sin convertir", format + " · " + track.displayName))
                    }
                }
                .padding(.vertical, 7)
            }
        }
    }
}
