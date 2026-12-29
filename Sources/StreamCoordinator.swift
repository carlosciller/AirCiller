import AVFoundation
import AppKit
import Foundation
import OSLog
import Observation
import UniformTypeIdentifiers

extension LibraryImportIssue {
    fileprivate var message: String {
        let key: String
        switch reason {
        case .empty: key = "%@: la carpeta está vacía."
        case .noVideos: key = "%@: no hay vídeos compatibles en la carpeta."
        case .unsupported: key = "%@: formato no compatible"
        case .missingFolder: key = "%@: no se encuentra la carpeta. Comprueba su ubicación."
        case .missingFile: key = "%@: archivo no disponible. Comprueba su ubicación."
        case .missingVolume: key = "%@: comprueba que la unidad esté conectada."
        case .denied: key = "%@: comprueba los permisos de lectura en Finder."
        case .unreadable: key = "%@: no se pudo leer. Comprueba que esté disponible en Finder."
        }
        return L10n.format(key, url.lastPathComponent)
    }
}

enum LibraryTab: String, CaseIterable, Identifiable {
    case playlist = "Playlist"
    case recent = "Recientes"
    var id: String { rawValue }
}

/// What the user is browsing, independent of the file in the player.
enum LibraryPreview: Equatable {
    case queued(QueueMediaItem)
    case recent(RecentMediaItem)

    var url: URL {
        switch self {
        case .queued(let item): return item.url
        case .recent(let item): return item.url
        }
    }

    var title: String {
        switch self {
        case .queued(let item): return item.displayTitle
        case .recent(let item): return item.title
        }
    }

    var playAction: String {
        switch self {
        case .queued(let item): return item.seasonID == nil ? "Reproducir esta película" : "Reproducir este episodio"
        case .recent: return "Reproducir selección"
        }
    }
}

@Observable
@MainActor
final class StreamCoordinator {
    // Local control identity, independent of the receiver's transport session.
    // Rotated even during analysis, when no AirPlay session exists yet.
    private(set) var remoteControlSessionID = UUID()
    func invalidateRemoteControlSession() {
        remoteControlSessionID = UUID()
    }
    private(set) var remoteReceiverObservation: AirPlayReceiverObservation?
    // Source time: requested session start until a trustworthy receiver sample arrives.
    @ObservationIgnored private var recoveryMoviePosition: Double?
    @ObservationIgnored private var awaitingSeekPosition = false
    private(set) var preparedPlaybackInformation: PreparedPlaybackInformation?
    private(set) var selectedURL: URL?
    private(set) var probeInfo: MediaProbe?
    private(set) var unsupportedVideoCodec: String?
    @ObservationIgnored private var probedSource: PreparedMediaCache.SourceIdentity?
    var status = "Listo"
    var detail = "Elige una película y AirCiller comprobará todas sus pistas."
    private var activeAnalysis: (id: UUID, autoStart: Bool)?
    var isAnalyzing: Bool { activeAnalysis != nil }
    private var automaticStartWait = AutomaticPlaybackStartWait()
    private(set) var discoveryStartTime: Double?
    private(set) var discoveryNeedsRetry = false
    var isWaitingToStart: Bool { automaticStartWait.isPending || discoveryStartTime != nil }
    var isPreparing = false
    var isStreaming = false
    var isPlaying = false
    var hasError = false
    var mediaDescription: String?
    var duration: Double = 0
    var currentTime: Double = 0
    @ObservationIgnored private var activeMovieTimeline: MoviePlaybackTimeline?
    private var moviePosition: Double {
        activeMovieTimeline?.sourcePosition(forPresentation: currentTime) ?? currentTime
    }
    // The local clock jumps immediately. Only an accepted receiver position
    // can make that target a bookmark, not a command echo or an old status.
    private var bookmarkPosition: Double {
        if awaitingSeekPosition, let recoveryMoviePosition { return recoveryMoviePosition }
        return moviePosition
    }
    private var movieDuration: Double { activeMovieTimeline?.sourceDuration ?? duration }
    private func presentationPosition(forMovie position: Double) -> Double {
        activeMovieTimeline?.presentationPosition(forSource: position) ?? position
    }
    var preparationProgress: Double = 0
    private(set) var demandAnalysis: MediaDemandAnalysis?
    private(set) var packagedDemandProfile: StreamDemandProfile?
    private(set) var streamTelemetry = HTTPServerTelemetry.empty
    private(set) var rebufferEvents = 0

    var audioTracks: [AudioTrack] = []
    var subtitleTracks: [SubtitleTrack] = []
    var chapters: [MediaChapter] = []
    var selectedAudioID: String?
    var selectedSubtitleID: String?
    private(set) var movieFileIssue: String?
    private(set) var trackChangeIssue: String?
    var audioDelay: Double = 0
    var subtitleDelay: Double = 0
    // The conversion dialog grants permission for this session only. It
    // must not replace the explicit output selected in the inspector.
    private var sessionAudioOutput: AudioOutputMode?
    private var inspectorAudioOutput: AudioOutputMode = .original
    var audioOutputMode: AudioOutputMode {
        get { sessionAudioOutput ?? inspectorAudioOutput }
        set {
            sessionAudioOutput = nil
            inspectorAudioOutput = newValue
        }
    }
    private(set) var preferredAudioLanguage: String =
        UserDefaults.standard.string(forKey: "preferredAudioLanguage") ?? ""
    private(set) var preferredSubtitleLanguage: String =
        UserDefaults.standard.string(forKey: "preferredSubtitleLanguage") ?? ""
    private(set) var fallbackSubtitleLanguage: String =
        UserDefaults.standard.string(forKey: "fallbackSubtitleLanguage") ?? ""
    private var remoteSessionAudioLanguage: String?
    private var remoteSessionSubtitleLanguage: String?
    var effectiveAudioLanguage: String { remoteSessionAudioLanguage ?? preferredAudioLanguage }
    var effectiveSubtitleLanguage: String { remoteSessionSubtitleLanguage ?? preferredSubtitleLanguage }

    func setRemoteLanguagePreferences(audio: String, subtitles: String, persistent: Bool) {
        if persistent {
            setPreferredAudioLanguage(audio)
            setPreferredSubtitleLanguage(subtitles)
            remoteSessionAudioLanguage = nil
            remoteSessionSubtitleLanguage = nil
        } else {
            remoteSessionAudioLanguage = audio
            remoteSessionSubtitleLanguage = subtitles
        }
    }
    private(set) var preferredSubtitleKind: SubtitleTrackPreference =
        UserDefaults.standard.string(forKey: "preferredSubtitleKind")
        .flatMap(SubtitleTrackPreference.init(rawValue:)) ?? .standard

    private(set) var recentItems: [RecentMediaItem] = HistoryStore.loadRecent()
    private(set) var queueItems: [QueueMediaItem] = HistoryStore.loadQueue()
    private(set) var seasonFolders: [SeasonFolder] = HistoryStore.loadSeasons()
    private(set) var libraryRecoveryIssues: [LibraryRecovery.Issue] = []
    private(set) var libraryRecoveryMessage = ""
    private var unreadableLists: Set<LibraryRecovery.Collection> = []
    var libraryNeedsRecovery: Bool { !unreadableLists.isEmpty }
    @ObservationIgnored private let libraryRecovery: LibraryRecovery?
    private(set) var isImportingLibrary = false
    private(set) var importedFileCount = 0
    private(set) var libraryImportMessage = ""
    private(set) var libraryImportIssues: [String] = []
    @ObservationIgnored private var libraryImportTask: Task<Void, Never>?
    @ObservationIgnored private var libraryImportID: UUID?
    @ObservationIgnored private(set) var inspectedItemCount = 0
    private struct FolderImport {
        let url: URL
        let directAdditions: Set<String>
        let queueEdit: Int
    }
    @ObservationIgnored private var pendingFolders: ArraySlice<FolderImport> = []
    @ObservationIgnored private var queueEdit = 0
    // A removal wins over scans already requested, never over a later drop.
    @ObservationIgnored private var removalsDuringImport: [String: Int] = [:]
    // The sidebar and the app-wide Move commands must agree immediately,
    // including when Undo restores items while Recents is visible.
    var libraryTab: LibraryTab = .playlist {
        didSet {
            if libraryTab == .recent { clearQueueFocus() }
        }
    }
    private var focusedQueueRow: QueueOrdering.Row?
    var focusedQueueItemID: String? {
        guard case .item(let id) = focusedQueueRow else { return nil }
        return id
    }
    var focusedQueueSeasonID: String? {
        guard case .season(let id) = focusedQueueRow else { return nil }
        return id
    }
    var focusedRecentItemID: String?
    var seasonPreview: (folder: SeasonFolder, target: SeasonContinuation?)? {
        guard libraryTab == .playlist, let id = focusedQueueSeasonID,
            let folder = seasonFolders.first(where: { $0.id == id })
        else { return nil }
        let target = continuation(forSeason: id)
        // The player already shows the live position and the resume control.
        if isStreaming, let target, selectedURL == target.item.url { return nil }
        return (folder, target)
    }

    var libraryPreview: LibraryPreview? {
        switch libraryTab {
        case .playlist:
            guard let id = focusedQueueItemID, let item = queueItems.first(where: { $0.id == id }),
                item.url != selectedURL
            else { return nil }
            return .queued(item)
        case .recent:
            guard let id = focusedRecentItemID, let item = recentItems.first(where: { $0.id == id }),
                item.url != selectedURL
            else { return nil }
            return .recent(item)
        }
    }
    @ObservationIgnored private weak var libraryUndoManager: UndoManager?
    private(set) var unavailableLibraryPaths: Set<String> = []
    /// Only offer a repair for a known failed path, never probe a drive while browsing.
    var unavailableSelection: URL? {
        guard !unavailableLibraryPaths.isEmpty else { return nil }
        let url: URL?
        if libraryTab == .playlist, let id = focusedQueueSeasonID {
            url = continuation(forSeason: id)?.item.url
        } else {
            url = libraryPreview?.url
        }
        guard let url, unavailableLibraryPaths.contains(url.path), url != unavailableSessionItem?.url,
            !(url == selectedURL && (isPreparing || isStreaming))
        else { return nil }
        return url
    }

    // A movie can have several preparation attempts in the same control
    // session. Only the command that started this one may cancel it.
    struct PlaybackRequest {
        let id = UUID()
        var declined = false
    }

    @ObservationIgnored private(set) var playbackRequest: PlaybackRequest?
    private var pendingTrackEdit: TrackSettings?
    var audioForConversion: AudioTrack? {
        guard let pendingTrackEdit else { return selectedAudio }
        return audioTracks.first { $0.id == pendingTrackEdit.audioID }
    }

    var showConversionAlert = false {
        didSet {
            if showConversionAlert && !oldValue {
                remoteConversionDecisionID = UUID()
                remoteConversionAudio = audioForConversion
            } else if !showConversionAlert {
                remoteConversionDecisionID = nil
                remoteConversionAudio = nil
                pendingTrackEdit = nil
            }
        }
    }
    private(set) var remoteConversionDecisionID: UUID?
    private var remoteConversionAudio: AudioTrack?
    private(set) var conversionReason = ""

    let player = AVPlayer()
    let network = NetworkMonitor()
    let airPlay: AirPlayController
    private let nowPlaying = SystemNowPlayingController()
    private let playbackPower = PlaybackPowerAssertion()
    private let transitionPower = PlaybackPowerAssertion()
    private var playlistAudioConsent = PlaylistAudioConsent()
    #if AIRCILLER_UI_CHECKS
        @ObservationIgnored var captureHLSRequestForChecks:
            ((Double, AudioTrack?, SubtitleTrack?, AudioOutputMode) -> Void)?
        func setSyntheticMediaForChecks(_ info: MediaProbe, url: URL) {
            precondition(CommandLine.arguments.contains("--skip-device-scan"))
            selectedURL = url
            probedSource = Self.movieSource(url)
            _ = acceptProbe(info)
        }
        func beginSyntheticPlaybackSessionForChecks(preparedInformation: PreparedPlaybackInformation? = nil) {
            precondition(CommandLine.arguments.contains("--skip-device-scan"))
            activeSessionID = UUID()
            recoveryMoviePosition = moviePosition
            playbackPower.begin()
            isStreaming = true
            preparedPlaybackInformation = preparedInformation
        }
        var playbackPowerIsActiveForChecks: Bool { playbackPower.isActive || transitionPower.isActive }

        func directStartupCheckpointForChecks(after suspension: @MainActor () async -> Void) async throws {
            guard let sessionID = activeSessionID else { preconditionFailure("Requires a synthetic session") }
            await suspension()
            try requireCurrentStreamSession(sessionID)
        }

        func beginSyntheticAuthorizationRenewalForChecks() {
            precondition(CommandLine.arguments.contains("--skip-device-scan"))
            authorizationRenewalSessionID = remoteControlSessionID
            transitionPower.begin()
        }
    #endif
    private let playbackLogger = Logger(subsystem: "local.carlosciller.AirCiller", category: "Playback")
    @ObservationIgnored private let launchOptions = AirCillerLaunchOptions()

    @ObservationIgnored private var server: LocalHTTPServer?
    @ObservationIgnored private var ffmpegProcess: Process?
    @ObservationIgnored private var ffmpegLog: ProcessLogBuffer?
    @ObservationIgnored private var temporaryDirectory: AirCillerStorage.SessionDirectory?
    @ObservationIgnored private var startupTrace: PlaybackStartupTrace?
    @ObservationIgnored private var startupSpans: [PlaybackStartupTrace.Stage: PlaybackStartupTrace.SpanToken] = [:]
    @ObservationIgnored private var startupUsedCache = false
    // While HLS children run, their owning task removes the directory only after
    // cancellation has joined them. Stop can detach the session immediately.
    @ObservationIgnored private var preparingHLSDirectory: URL?

    var startupDiagnostics: String {
        let http = streamTelemetry.requests.diagnostics
        guard let trace = startupTrace, activeSessionID == nil || trace.sessionID == activeSessionID
        else { return http }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(trace.snapshot()),
            let json = String(data: data, encoding: .utf8)
        else { return http }
        let scope = activeSessionID == nil ? "Last" : "Current"
        return "\n\n\(scope) HLS startup timing (AirPlay start and any client GET; not video output)\n"
            + "Base cache hit: \(startupUsedCache)\n" + json + http
    }

    var activePreparedDirectory: URL? { temporaryDirectory?.url }
    #if AIRCILLER_PLAYBACK_CHECKS
        func playbackCheckPrepareBitmap() throws {
            guard airPlay.playbackCheckLocalOnly, let url = selectedURL, let info = probeInfo,
                selectedSubtitle?.usesBitmapOCR == true, selectedAudio?.canPassThrough == true,
                audioOutputMode == .original, (45...180).contains(info.duration)
            else { throw PlaybackCheckFailure.unsupportedFixture }
            if info.isHDR {
                beginDirectHDRSubtitleStreaming(url: url, info: info, requestedTime: 0)
            } else {
                beginStreaming(url: url, info: info, requestedTime: 0)
            }
        }

        @ObservationIgnored var onPlaybackCheckLoad: ((URL) -> Void)?
        // Only the opt-in runner owns this disposable cache. Nil keeps checks cold.
        @ObservationIgnored var playbackCheckPreparedMediaCache: PreparedMediaCache?
        @ObservationIgnored var playbackCheckDirectCacheHit: Bool?
        var playbackCheckStartupSnapshot: PlaybackStartupTrace.Snapshot? { startupTrace?.snapshot() }
        var playbackCheckUsedPreparedMediaCache: Bool { startupUsedCache }
        var playbackCheckPreparationProcessIsRunning: Bool { ffmpegProcess?.isRunning == true }
        var playbackCheckRuntimeIsIdle: Bool {
            server == nil && ffmpegProcess == nil && streamTask == nil && activeSessionID == nil
                && player.currentItem == nil && !airPlay.isSessionActive
                && !isPreparing && !isStreaming && !isPlaying
                && !isWaitingToStart
        }
    #endif
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private let authorizationPreflight = PlaybackAuthorizationPreflight()
    @ObservationIgnored private var authorizationRetryPolicy = AirPlayAuthorizationRetryPolicy()
    @ObservationIgnored private var authorizationRenewalSessionID: UUID?
    @ObservationIgnored private let mediaAnalysisTasks = MediaAnalysisTasks()
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?
    @ObservationIgnored private var itemEndObserver: NSObjectProtocol?
    @ObservationIgnored private var itemErrorObserver: NSObjectProtocol?
    @ObservationIgnored private var itemStatusObservation: NSKeyValueObservation?
    @ObservationIgnored private var pendingStartTime: Double = 0
    @ObservationIgnored private var lastHistorySave = -TimeInterval.infinity
    @ObservationIgnored private var removedCurrentRecent = false
    @ObservationIgnored private weak var removedPlayback: RemovedPlayback?
    @ObservationIgnored private var activeSessionID: UUID?
    var timelineSessionID: UUID? { isStreaming ? activeSessionID : nil }
    @ObservationIgnored private var lastRebufferEvent = -TimeInterval.infinity

    init(
        libraryRecovery: LibraryRecovery? = LibraryRecovery.production(),
        credentialStore: AirPlayCredentialStore = AirPlayCredentialStore()
    ) {
        airPlay = AirPlayController(credentialStore: credentialStore)
        self.libraryRecovery = libraryRecovery
        refreshLibraryRecovery()
        seasonFolders = HistoryStore.recoveringSeasons(queue: queueItems, stored: seasonFolders)
        #if !AIRCILLER_PLAYBACK_CHECKS && !AIRCILLER_UI_CHECKS
            Self.cleanupStaleBuffers()
        #endif
        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true

        airPlay.onDiscoverySettled = { [weak self] in self?.finishDiscoveryStart() }
        airPlay.onReceiverPlaybackUpdate = { [weak self] observation in
            guard let self else { return }
            let previous = self.remoteReceiverObservation
            self.remoteReceiverObservation = observation
            if let position = observation.position {
                let pending = self.awaitingSeekPosition
                self.awaitingSeekPosition = false
                self.recoveryMoviePosition =
                    self.activeMovieTimeline?.sourcePosition(forPresentation: position) ?? position
                // The paused clock does not tick. Persist an accepted pause
                // or seek now, never a command echo or an unchanged heartbeat.
                if self.isStreaming, !observation.playing,
                    pending || previous?.playing != false || previous?.position != position
                {
                    self.saveCurrentPosition(force: true)
                }
            }
        }
        airPlay.onPlaybackUpdate = { [weak self] position, reportedDuration, playing in
            guard let self else { return }
            let previousState = self.isPlaying
            let previousPosition = self.currentTime
            if reportedDuration.isFinite, reportedDuration > 0 {
                self.duration = reportedDuration
            }
            if position.isFinite {
                self.currentTime = min(self.duration, max(0, position))
            }
            let playbackAdvanced = position.isFinite && position > previousPosition + 0.05
            self.isPlaying = playing
            let queueIndex = self.selectedURL.flatMap { selectedURL in
                self.queueItems.firstIndex(where: { $0.path == selectedURL.path })
            }
            self.nowPlaying.update(
                title: self.selectedURL?.deletingPathExtension().lastPathComponent ?? "AirCiller",
                duration: self.duration,
                position: self.currentTime,
                playing: playing,
                queueIndex: queueIndex,
                queueCount: queueIndex == nil ? nil : self.queueItems.count
            )
            if self.isStreaming, previousState != playing || (playing && playbackAdvanced) {
                self.status =
                    playing
                    ? L10n.format(
                        "Reproduciendo en %@", self.airPlay.destinationName)
                    : L10n.format("En pausa en %@", self.airPlay.destinationName)
                if previousState != playing {
                    self.detail =
                        playing
                        ? L10n.text("Se ha reanudado la película desde el receptor.")
                        : L10n.text("La pausa del mando se ha sincronizado con AirCiller.")
                } else if playbackAdvanced {
                    self.detail = L10n.text("La reproducción está sincronizada con el receptor.")
                }
            }
            if playing { self.saveCurrentPosition(force: false) }
        }
        airPlay.onPlaybackWaiting = { [weak self] isRebuffering in
            guard let self, isRebuffering else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if now - self.lastRebufferEvent >= 3 {
                self.rebufferEvents += 1
                self.lastRebufferEvent = now
            }
            self.status = L10n.format("%@ está cargando el vídeo…", self.airPlay.destinationName)
            self.detail = "AirCiller mantiene el stream original y está midiendo el margen real de la red local."
        }
        airPlay.onPlaybackEnded = { [weak self] in
            self?.playbackFinished()
        }
        airPlay.onPlaybackStopped = { [weak self] in
            self?.playbackStoppedByReceiver()
        }
        airPlay.onPlaybackError = { [weak self] message in
            guard let self else { return }
            self.interruptPlayback()
            self.presentError(
                title: L10n.format("No se pudo reproducir en %@", self.airPlay.destinationName),
                detail: message)
        }

        airPlay.onAuthorizationRequired = { [weak self] _ in
            guard let self else { return }
            self.interruptPlayback()
            self.requestAuthorizationRenewal(retryAt: self.moviePosition)
        }
        airPlay.onPairingSucceeded = { [weak self] shouldResumePlayback in
            guard let self, shouldResumePlayback, self.selectedURL != nil else { return }
            self.authorizationRenewalSessionID = nil
            self.continueStart(at: self.pendingStartTime)
        }
        airPlay.onPairingCancelled = { [weak self] in
            guard let self else { return }
            let owner = self.authorizationRenewalSessionID
            self.authorizationRenewalSessionID = nil
            guard owner == self.remoteControlSessionID,
                self.activeSessionID == nil, !self.isAnalyzing, !self.isWaitingToStart,
                !self.showConversionAlert
            else { return }
            self.transitionPower.end()
            self.isPreparing = false
            self.status = "Operación cancelada."
            self.detail = "El vídeo se enviará sin recodificar. Elige las pistas y pulsa Reproducir."
        }

        nowPlaying.onPlay = { [weak self] in
            guard let self, self.isStreaming, !self.isPlaying else { return }
            self.airPlay.resume()
        }
        nowPlaying.onPause = { [weak self] in
            guard let self, self.isStreaming, self.isPlaying else { return }
            self.airPlay.pause()
        }
        nowPlaying.onToggle = { [weak self] in
            guard let self, self.isStreaming else { return }
            self.togglePlayback()
        }
        nowPlaying.onStop = { [weak self] in
            self?.stop()
        }
        nowPlaying.onSeek = { [weak self] position in
            self?.seek(to: position)
        }
        nowPlaying.onSkip = { [weak self] interval in
            self?.skip(by: interval)
        }

        #if !AIRCILLER_PLAYBACK_CHECKS && !AIRCILLER_UI_CHECKS
            Task { [weak self] in
                guard let self else { return }
                if !self.launchOptions.skipsDeviceScan {
                    await self.airPlay.refreshDevices()
                }
                if let directTestURL = self.launchOptions.directAirPlayTestURL {
                    do {
                        self.playbackPower.begin()
                        self.isPreparing = true
                        self.status = "Prueba AirPlay directa…"
                        self.detail = L10n.format("Esperando la confirmación de %@.", self.airPlay.destinationName)
                        try await self.airPlay.startPlayback(
                            on: self.airPlay.selectedDeviceID, url: directTestURL, position: 0)
                        self.isPreparing = false
                        self.isStreaming = true
                        self.isPlaying = true
                        self.status = L10n.format(
                            "Prueba reproduciéndose en %@", self.airPlay.destinationName)
                        self.detail = "El receptor ha confirmado una duración válida."
                    } catch {
                        self.playbackPower.end()
                        self.isPreparing = false
                        self.presentError(title: "Falló la prueba AirPlay directa", detail: error.localizedDescription)
                        self.playbackLogger.error("Prueba directa: \(error.localizedDescription, privacy: .private)")
                    }
                } else if let autostartURL = self.launchOptions.autostartFileURL {
                    self.loadVideo(autostartURL, autoStart: true)
                }
            }

        #endif

        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stop(resetStatus: false)
            }
        }

    }

    isolated deinit {
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        if let itemEndObserver { NotificationCenter.default.removeObserver(itemEndObserver) }
        if let itemErrorObserver { NotificationCenter.default.removeObserver(itemErrorObserver) }
    }

    var selectedAudio: AudioTrack? {
        audioTracks.first(where: { $0.id == selectedAudioID })
    }

    var commandAvailability: PlaybackCommandAvailability {
        PlaybackCommandAvailability(
            hasFile: selectedURL != nil,
            hasProbe: probeInfo != nil,
            isAnalyzing: isAnalyzing,
            isWaitingToStart: isWaitingToStart,
            isPreparing: isPreparing,
            isStreaming: isStreaming,
            isCheckingAuthorization: airPlay.authorizationState == .checking,
            isPairing: airPlay.isPairingPresented,
            isAwaitingConversion: showConversionAlert,
            duration: duration,
            hasChapters: !chapters.isEmpty
        )
    }

    /// Keep a single uninterrupted busy interval when preparation hands
    /// control to a code prompt, a track decision or a paused stream.
    var defersUpdateChecks: Bool {
        commandAvailability.canStop || isImportingLibrary || airPlay.isResettingAuthorization
    }

    var selectedSubtitle: SubtitleTrack? {
        subtitleTracks.first(where: { $0.id == selectedSubtitleID })
    }

    var trackSettings: TrackSettings {
        get {
            TrackSettings(
                audioID: selectedAudioID, subtitleID: selectedSubtitleID,
                audioDelay: audioDelay, subtitleDelay: subtitleDelay, audioOutputMode: audioOutputMode
            )
        }
        set {
            if selectedAudioID != newValue.audioID || audioOutputMode != newValue.audioOutputMode {
                playlistAudioConsent.reset()
                audioOutputMode = newValue.audioOutputMode
            }
            selectedAudioID = newValue.audioID
            selectedSubtitleID = newValue.subtitleID
            audioDelay = newValue.audioDelay
            subtitleDelay = newValue.subtitleDelay
        }
    }

    var sessionPresentation: SessionPresentation {
        SessionPresentation(
            hasFile: selectedURL != nil, hasProbe: probeInfo != nil,
            hasError: hasError, isAnalyzing: isAnalyzing,
            isWaiting: isWaitingToStart || airPlay.authorizationState == .checking
                || airPlay.isPairingPresented || showConversionAlert,
            isPreparing: isPreparing, isStreaming: isStreaming, isPlaying: isPlaying
        )
    }

    var diagnosticPlaybackRoute: String {
        guard probeInfo != nil else { return "not prepared" }
        return probeInfo?.isHDR == true && selectedSubtitle != nil
            ? "direct MP4 (HDR with selectable subtitle)"
            : "HLS/fMP4 VOD"
    }

    var mediaBadges: [MediaBadge] {
        guard let probeInfo else { return [] }
        var badges: [MediaBadge] = []

        let width = probeInfo.width ?? 0
        let height = probeInfo.height ?? 0
        let resolution = MediaPresentation.resolutionLabel(width: probeInfo.width, height: probeInfo.height)
        let dimensions =
            width > 0 && height > 0
            ? "\(width) × \(height)" : L10n.text("Dimensiones desconocidas")
        badges.append(MediaBadge(id: "resolution", label: "Resolución", value: resolution, detail: dimensions))

        if probeInfo.isDolbyVision {
            let profile = MediaPresentation.dolbyVisionProfile(
                probeInfo.dolbyVisionProfile,
                compatibilityID: probeInfo.dolbyVisionCompatibilityID
            )
            badges.append(
                MediaBadge(
                    id: "dynamic-range",
                    label: "Rango dinámico",
                    value: "Dolby Vision",
                    detail: profile
                ))
        } else if probeInfo.isHDR {
            let format = probeInfo.colorTransfer?.lowercased() == "arib-std-b67" ? "HLG" : "HDR10"
            badges.append(
                MediaBadge(
                    id: "dynamic-range",
                    label: "Rango dinámico",
                    value: format,
                    detail: "Alto rango dinámico"
                ))
        } else {
            badges.append(
                MediaBadge(
                    id: "dynamic-range",
                    label: "Rango dinámico",
                    value: "SDR",
                    detail: "Rango estándar"
                ))
        }

        if let audio = selectedAudio {
            let value = audio.isAtmos ? "Dolby Atmos" : (audio.channelDescription ?? "Audio")
            let detail =
                audio.isAtmos
                ? [audio.codecDisplayName, audio.channelDescription].compactMap { $0 }.joined(separator: " · ")
                : audio.codecDisplayName
            badges.append(
                MediaBadge(
                    id: "audio",
                    label: "Audio",
                    value: value,
                    detail: detail
                ))
        } else {
            badges.append(
                MediaBadge(id: "audio", label: "Audio", value: "Sin audio", detail: "No hay pista seleccionada"))
        }

        if !subtitleTracks.isEmpty {
            let selected = selectedSubtitle?.displayName ?? "Desactivados"
            badges.append(
                MediaBadge(
                    id: "subtitles",
                    label: "Subtítulos",
                    value: subtitleTracks.count == 1
                        ? L10n.text("1 pista")
                        : L10n.format("%lld pistas", Int64(subtitleTracks.count)),
                    detail: selected
                ))
        } else {
            badges.append(
                MediaBadge(
                    id: "subtitles",
                    label: "Subtítulos",
                    value: "Sin pistas",
                    detail: "No disponibles"
                ))
        }
        return badges
    }

    var videoPlan: String {
        if unsupportedVideoCodec != nil { return L10n.text("Formato de vídeo no compatible") }
        return L10n.text(probeInfo == nil ? "Vídeo sin analizar" : "Vídeo · copia exacta, sin recodificar")
    }

    var audioPlan: String {
        guard let selectedAudio else { return L10n.text("Sin audio") }
        switch audioOutputMode {
        case .losslessFLAC:
            return L10n.text("Audio · conversión elegida a FLAC sin pérdida")
        case .original:
            return selectedAudio.canPassThrough
                ? L10n.format(
                    "Audio · %@, sin recodificar", selectedAudio.technicalDescription)
                : L10n.format(
                    "Audio · %@, requiere conversión autorizada", selectedAudio.technicalDescription)
        case .compatible:
            return L10n.text("Audio · conversión elegida a E-AC-3 (hasta 5.1)")
        case .stereo:
            return L10n.text("Audio · conversión elegida a AAC estéreo")
        }
    }

    var canOfferLosslessAudioConversion: Bool {
        var settings = pendingTrackEdit ?? trackSettings
        settings.audioOutputMode = .losslessFLAC
        return settings.hasSupportedAudioOutput(audio: audioForConversion, isHDR: probeInfo?.isHDR)
    }

    var subtitlePlan: String {
        guard let subtitle = selectedSubtitle else { return L10n.text("Subtítulos · desactivados") }
        if subtitle.usesBitmapOCR {
            return probeInfo?.isHDR == true
                ? L10n.format(
                    "Subtítulos · %@, OCR local a texto seleccionable dentro del MP4", subtitle.displayName)
                : L10n.format(
                    "Subtítulos · %@, OCR local bajo demanda a WebVTT", subtitle.displayName)
        }
        guard subtitle.isSelectable else {
            return L10n.format("Subtítulos · %@, no compatibles todavía", subtitle.displayName)
        }
        if probeInfo?.isHDR == true {
            return subtitle.usesAdvancedTextStyling
                ? L10n.format(
                    "Subtítulos · %@, integrados en el MP4 con estilo simplificado", subtitle.displayName)
                : L10n.format("Subtítulos · %@, integrados en el MP4", subtitle.displayName)
        }
        return subtitle.usesAdvancedTextStyling
            ? L10n.format("Subtítulos · %@, WebVTT con posición nativa", subtitle.displayName)
            : L10n.format("Subtítulos · %@, convertidos a WebVTT", subtitle.displayName)
    }

    var streamDemandProfile: StreamDemandProfile? {
        if let packagedDemandProfile { return packagedDemandProfile }
        guard let probeInfo else { return nil }
        guard let demandAnalysis else {
            return StreamDemandAnalyzer.estimatedProfile(probe: probeInfo)
        }

        let audioStreamIndex: Int?
        let fixedAudioBitsPerSecond: Double?
        switch audioOutputMode {
        case .losslessFLAC:
            audioStreamIndex = selectedAudio?.streamIndex
            fixedAudioBitsPerSecond = nil
        case .original:
            audioStreamIndex = selectedAudio?.streamIndex
            fixedAudioBitsPerSecond = nil
        case .compatible:
            audioStreamIndex = nil
            fixedAudioBitsPerSecond = selectedAudio == nil ? nil : 640_000
        case .stereo:
            audioStreamIndex = nil
            fixedAudioBitsPerSecond = selectedAudio == nil ? nil : 256_000
        }
        return demandAnalysis.profile(
            videoStreamIndex: probeInfo.videoStreamIndex,
            audioStreamIndex: audioStreamIndex,
            fixedAudioBitsPerSecond: fixedAudioBitsPerSecond
        )
    }

    var streamHealthLevel: StreamHealthLevel {
        StreamHealth.level(
            capacity: streamTelemetry.observedCapacityBitsPerSecond,
            demand: streamDemandProfile,
            unexpectedErrors: streamTelemetry.unexpectedErrors
        )
    }

    func setPreferredAudioLanguage(_ language: String) {
        preferredAudioLanguage = language
        UserDefaults.standard.set(language, forKey: "preferredAudioLanguage")
    }

    func setPreferredSubtitleLanguage(_ language: String) {
        preferredSubtitleLanguage = language
        UserDefaults.standard.set(language, forKey: "preferredSubtitleLanguage")
    }

    func setFallbackSubtitleLanguage(_ language: String) {
        fallbackSubtitleLanguage = language
        UserDefaults.standard.set(language, forKey: "fallbackSubtitleLanguage")
    }

    func automaticSubtitleTrack(in tracks: [SubtitleTrack]) -> SubtitleTrack? {
        SubtitleTrackSelection.preferredTrack(
            in: tracks, language: effectiveSubtitleLanguage, preference: preferredSubtitleKind,
            // A remote session's explicit language must not inherit a different saved fallback.
            fallbackLanguage: remoteSessionSubtitleLanguage == nil ? fallbackSubtitleLanguage : "")
    }

    func setPreferredSubtitleKind(_ preference: SubtitleTrackPreference) {
        preferredSubtitleKind = preference
        UserDefaults.standard.set(preference.rawValue, forKey: "preferredSubtitleKind")
    }

    func refreshLibraryRecovery() {
        guard canRestoreLibrary, let libraryRecovery else { return }
        let issues = libraryRecovery.inspect()
        let blocked = Set(
            issues.map(\.collection).filter {
                !HistoryStore.canWrite(LibraryRecovery.key($0), defaults: libraryRecovery.defaults)
            })
        let recovered = unreadableLists.subtracting(blocked)
        // Retry may find a list repaired outside AirCiller. Replace its
        // in-memory fallback before any edit can overwrite the good data.
        // A missing archive alone never invalidates a readable list.
        if recovered.contains(.queue) {
            queueItems = HistoryStore.loadQueue(defaults: libraryRecovery.defaults)
            clearQueueFocus()
        }
        if recovered.contains(.recent) {
            recentItems = HistoryStore.loadRecent(defaults: libraryRecovery.defaults)
            focusedRecentItemID = nil
        }
        if recovered.contains(.queue) || recovered.contains(.seasons) {
            let stored =
                recovered.contains(.seasons)
                ? HistoryStore.loadSeasons(defaults: libraryRecovery.defaults) : seasonFolders
            seasonFolders = HistoryStore.recoveringSeasons(queue: queueItems, stored: stored)
            focusedQueueRow = visibleQueueRow(focusedQueueRow)
        }
        if !recovered.isEmpty {
            libraryUndoManager?.removeAllActions(withTarget: self)
        }
        libraryRecoveryMessage =
            issues.isEmpty && !libraryRecoveryIssues.isEmpty
            ? L10n.text("La biblioteca vuelve a estar disponible.") : ""
        libraryRecoveryIssues = issues
        unreadableLists = blocked
    }

    var canRestoreLibrary: Bool {
        !isAnalyzing && !isPreparing && !isStreaming && !isImportingLibrary && !isWaitingToStart
    }

    func restoreLibrary(_ issue: LibraryRecovery.Issue, resolution: LibraryRecovery.Resolution) {
        guard canRestoreLibrary, let libraryRecovery else { return }
        do {
            try libraryRecovery.restore(issue, resolution: resolution)
            refreshLibraryRecovery()
            if issue.collection == .seasons, case .reset = resolution {
                libraryRecoveryMessage = L10n.text(
                    "Se han reconstruido las temporadas a partir de la playlist. El progreso y los archivos originales no han cambiado."
                )
            } else {
                libraryRecoveryMessage = L10n.format(
                    "Se ha recuperado %@. Las demás listas y los archivos originales no han cambiado.",
                    LibraryRecovery.collectionName(issue.collection))
            }
        } catch {
            refreshLibraryRecovery()
            guard !libraryRecoveryIssues.isEmpty else { return }
            libraryRecoveryMessage = L10n.text(
                "No se ha restaurado la lista. Los datos han cambiado o no se ha podido conservar la copia. Revisa la recuperación e inténtalo de nuevo."
            )
        }
    }

    func confirmLibraryRestore(_ issue: LibraryRecovery.Issue, resolution: LibraryRecovery.Resolution) {
        guard canRestoreLibrary else { return }
        let alert = libraryRestoreAlert(issue, resolution: resolution)
        if alert.runModal() == .alertFirstButtonReturn { restoreLibrary(issue, resolution: resolution) }
    }

    func libraryRestoreAlert(_ issue: LibraryRecovery.Issue, resolution: LibraryRecovery.Resolution) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = L10n.format("¿Restaurar %@?", LibraryRecovery.collectionName(issue.collection))
        switch resolution {
        case .checkpoint:
            alert.informativeText = L10n.format(
                "Se sustituirá únicamente esta lista por la copia del %@. Los cambios posteriores a esa copia no se recuperarán. Se conservarán los datos dañados y no se tocarán tus películas.",
                issue.checkpoint?.savedAt.formatted(date: .abbreviated, time: .shortened) ?? "")
            alert.addButton(withTitle: L10n.text("Restaurar copia"))
        case .reset where issue.collection == .seasons:
            alert.messageText = L10n.text("¿Reconstruir las temporadas?")
            alert.informativeText = L10n.text(
                "AirCiller volverá a agrupar los episodios de la playlist y abrirá las carpetas. Se conservarán el progreso, los archivos originales y una copia de los datos dañados."
            )
            alert.addButton(withTitle: L10n.text("Reconstruir temporadas"))
        case .reset:
            alert.informativeText = L10n.text(
                "Esta lista empezará vacía. Se conservarán los datos dañados para su revisión. Las demás listas y tus películas no se modificarán."
            )
            alert.addButton(withTitle: L10n.text("Empezar vacía"))
        case .keepEntries:
            alert.messageText = L10n.format(
                "¿Guardar la selección en %@?", LibraryRecovery.collectionName(issue.collection))
            alert.informativeText = L10n.text(
                "Se conservará la entrada que has elegido para cada archivo repetido. Las demás entradas de ese archivo quedarán en la copia de recuperación. Tus películas no se modificarán."
            )
            alert.addButton(withTitle: L10n.text("Guardar selección"))
        }
        alert.addButton(withTitle: L10n.text("Cancelar"))
        return alert
    }

    func showLibraryRecoveryFiles() {
        guard let directory = libraryRecovery?.archive.directory else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: directory.path)
    }

    func chooseVideos() { chooseLibraryFiles(openFirst: true) }
    func addToQueue() { chooseLibraryFiles(openFirst: false) }

    private func chooseLibraryFiles(openFirst: Bool) {
        guard !libraryNeedsRecovery else { return }
        let panel = NSOpenPanel()
        panel.title = L10n.text(openFirst ? "Elige vídeos o carpetas" : "Añadir a la playlist")
        panel.prompt = L10n.text(openFirst ? "Abrir" : "Añadir")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = MediaFileTypes.contentTypes
        guard panel.runModal() == .OK else { return }
        handleURLs(panel.urls, analyzeFirst: openFirst)
    }

    func handleURLs(_ urls: [URL], analyzeFirst: Bool = true) {
        guard !libraryNeedsRecovery, !urls.isEmpty else { return }
        if !isImportingLibrary {
            libraryImportIssues.removeAll()
            importedFileCount = 0
            inspectedItemCount = 0
        }
        var videos: [URL] = []
        var folders: [URL] = []
        var firstReadable: URL?
        var requested = Set<URL>()
        for raw in urls {
            guard raw.isFileURL else {
                libraryImportIssues.append(LibraryImportIssue(url: raw, reason: .unsupported).message)
                continue
            }
            let url = raw.standardizedFileURL
            // Only deduplicate this delivery. A later drop may find new files.
            guard requested.insert(url).inserted else { continue }
            do {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
                if values.isDirectory == true {
                    folders.append(url)
                    continue
                }
                guard MediaFileTypes.accepts(url), values.isRegularFile == true || values.isSymbolicLink == true else {
                    libraryImportIssues.append(LibraryImportIssue(url: url, reason: .unsupported).message)
                    continue
                }
                if values.isSymbolicLink == true {
                    let target = try FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
                    guard target[.type] as? FileAttributeType == .typeRegular else {
                        libraryImportIssues.append(LibraryImportIssue(url: url, reason: .unsupported).message)
                        continue
                    }
                }
                guard FileManager.default.isReadableFile(atPath: url.path) else {
                    throw CocoaError(.fileReadNoPermission)
                }

                unavailableLibraryPaths.remove(url.path)
                videos.append(url)
                if firstReadable == nil { firstReadable = url }
            } catch {
                // An explicit movie URL is still a useful, locatable Playlist entry.
                let keep = !url.hasDirectoryPath && MediaFileTypes.accepts(url)
                if keep {
                    videos.append(url)
                    unavailableLibraryPaths.insert(url.path)
                }
                libraryImportIssues.append(
                    LibraryImportIssue.failure(error, at: url, directory: url.hasDirectoryPath).message)
            }
        }
        let direct = enqueue(videos)
        if !folders.isEmpty {
            let paths = Set(direct.map(\.path))
            for url in folders {
                pendingFolders.append(FolderImport(url: url, directAdditions: paths, queueEdit: queueEdit))
            }
        }
        if !pendingFolders.isEmpty, !isImportingLibrary {
            importLibraryFolders()
        } else if !isImportingLibrary {
            finishImportReceipt()
        }
        guard analyzeFirst, let firstReadable, pendingFolders.isEmpty,
            !commandAvailability.canStop
        else { return }
        loadVideo(firstReadable, autoStart: false)
    }

    private func finishImportReceipt(cancelled: Bool = false) {
        if !cancelled, importedFileCount == 0, libraryImportIssues.count == 1 {
            libraryImportMessage = libraryImportIssues[0]
            return
        }
        var parts: [String] = []
        if cancelled { parts.append(L10n.text("Importación cancelada")) }
        if importedFileCount > 0 || (!cancelled && !libraryImportIssues.isEmpty) {
            parts.append(
                L10n.format(
                    importedFileCount == 1 ? "%lld archivo añadido" : "%lld archivos añadidos", Int64(importedFileCount)
                ))
        }
        if !libraryImportIssues.isEmpty {
            parts.append(
                L10n.format(
                    libraryImportIssues.count == 1 ? "%lld aviso" : "%lld avisos", Int64(libraryImportIssues.count)))
        }
        libraryImportMessage =
            parts.isEmpty ? L10n.text("No hay archivos nuevos que añadir") : parts.joined(separator: " · ")
    }

    func dismissImportReceipt() {
        guard !isImportingLibrary else { return }
        libraryImportMessage = ""
        libraryImportIssues.removeAll()
    }

    func cancelLibraryImport() {
        guard isImportingLibrary else { return }
        pendingFolders.removeAll()
        removalsDuringImport.removeAll()
        libraryImportID = nil
        libraryImportTask?.cancel()
        libraryImportTask = nil
        isImportingLibrary = false
        finishImportReceipt(cancelled: true)
    }

    private func reportImportProgress(_ count: Int, for importID: UUID) {
        guard libraryImportID == importID, count > inspectedItemCount else { return }
        inspectedItemCount = count
        libraryImportMessage = L10n.format(
            count == 1 ? "%lld elemento revisado" : "%lld elementos revisados", Int64(count))
    }

    private func importLibraryFolders() {
        let importID = UUID()
        libraryImportID = importID
        isImportingLibrary = true
        libraryImportMessage = L10n.text("Añadiendo archivos…")
        // Standalone files are admitted immediately, independently of folder enumeration.
        libraryImportTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.libraryImportID == importID {
                    self.libraryImportID = nil
                    self.libraryImportTask = nil
                    self.pendingFolders = []
                    self.removalsDuringImport.removeAll()
                    self.isImportingLibrary = false
                }
            }
            while !self.pendingFolders.isEmpty {
                guard !Task.isCancelled, self.libraryImportID == importID else { return }
                let folder = self.pendingFolders.removeFirst()
                let url = folder.url
                let offset = self.inspectedItemCount
                let worker = Task.detached(priority: .userInitiated) {
                    try SeasonFolderImporter.scan(url) { [weak self] count in
                        Task { @MainActor [weak self] in
                            self?.reportImportProgress(offset + count, for: importID)
                        }
                    }
                }
                do {
                    let result = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                    guard self.libraryImportID == importID else { return }
                    // The worker can finish before its last progress callback.
                    self.reportImportProgress(offset + result.inspectedFiles, for: importID)
                    if !self.unavailableLibraryPaths.isEmpty {
                        self.unavailableLibraryPaths.subtract(result.movies.lazy.map(\.path))
                    }
                    self.enqueue(result.movies, seasonByMovie: result.seasonByMovie, from: folder)
                    self.libraryImportIssues.append(contentsOf: result.issues.map(\.message))
                } catch is CancellationError {
                    return
                } catch {
                    self.libraryImportIssues.append(
                        LibraryImportIssue.failure(error, at: url, directory: true).message)
                }
            }
            // Cancel can run before this task even begins, leaving the loop empty.
            guard self.libraryImportID == importID else { return }
            self.finishImportReceipt()
        }
    }

    func setSeasonExpanded(_ id: String, expanded: Bool) {
        guard !libraryNeedsRecovery else { return }
        guard let index = seasonFolders.firstIndex(where: { $0.id == id }), seasonFolders[index].isExpanded != expanded
        else { return }
        seasonFolders[index].isExpanded = expanded
        if !expanded { focusedQueueRow = visibleQueueRow(focusedQueueRow) }
        HistoryStore.saveSeasons(seasonFolders)
    }

    func setWatched(_ item: QueueMediaItem, watched: Bool) {
        setWatched([item], watched: watched)
    }

    func setWatched(_ items: [QueueMediaItem], watched: Bool) {
        let changes = Dictionary(items.map { ($0.id, Optional(watched)) }, uniquingKeysWith: { first, _ in first })
        applyWatchStates(changes, actionName: watched ? "Marcar como visto" : "Marcar como pendiente")
    }

    // Undo only the edited flags. Playback can save newer positions before Undo.
    private func applyWatchStates(_ changes: [String: Bool?], actionName: String) {
        guard !libraryNeedsRecovery, !changes.isEmpty else { return }
        var items = queueItems
        var previous: [String: Bool?] = [:]
        for index in items.indices {
            let id = items[index].id
            guard let value = changes[id], items[index].watched != value else { continue }
            // An unset flag from an older library is distinct from an absent key.
            previous.updateValue(items[index].watched, forKey: id)
            items[index].watched = value
        }
        guard !previous.isEmpty else { return }
        libraryUndoManager?.registerUndo(withTarget: self) { [previous] coordinator in
            MainActor.assumeIsolated { coordinator.applyWatchStates(previous, actionName: actionName) }
        }
        libraryUndoManager?.setActionName(L10n.text(actionName))
        queueItems = items
        HistoryStore.saveQueue(items)
    }

    func removeSeason(_ id: String) {
        guard !libraryNeedsRecovery else { return }
        let previousItems = queueItems
        queueItems.removeAll { $0.seasonID == id }
        guard previousItems.count != queueItems.count else { return }
        HistoryStore.saveQueue(queueItems)
        registerQueueUndo(before: previousItems, actionName: "Quitar de la playlist", removedSeason: id)
        focusedQueueRow = visibleQueueRow(focusedQueueRow)
    }

    func ungroupSeason(_ id: String) {
        guard !isImportingLibrary else { return }
        let members = Set(queueItems.filter { $0.seasonID == id }.map(\.id))
        setSeasonMembership(id, members: members, grouped: false)
    }

    private func setSeasonMembership(_ id: String, members: Set<String>, grouped: Bool) {
        guard !libraryNeedsRecovery, !members.isEmpty else { return }
        var updated = queueItems
        for index in updated.indices where members.contains(updated[index].id) {
            guard updated[index].seasonID == (grouped ? nil : id) else { continue }
            updated[index].seasonID = grouped ? id : nil
        }
        guard updated != queueItems else { return }
        libraryUndoManager?.registerUndo(withTarget: self) { coordinator in
            MainActor.assumeIsolated { coordinator.setSeasonMembership(id, members: members, grouped: !grouped) }
        }
        libraryUndoManager?.setActionName(L10n.text("Desagrupar"))
        // Membership edits must also preserve the exact playback order of
        // legacy playlists with interleaved seasons. The outline groups rows.
        queueItems = updated
        if grouped {
            if let focus = focusedQueueItemID, members.contains(focus) { focusQueueSeason(id) }
        } else if focusedQueueSeasonID == id {
            focusedQueueRow = queueItems.first { members.contains($0.id) }.map { .item($0.id) }
        }
        HistoryStore.saveQueue(queueItems)
    }

    func chooseExternalSubtitle(onIssue: (String) -> Void) -> SubtitleTrack? {
        guard let movie = selectedURL else { return nil }
        let panel = NSOpenPanel()
        panel.title = L10n.text("Añadir subtítulos")
        panel.prompt = L10n.text("Añadir")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = ["srt", "ass", "ssa", "vtt", "sup", "idx", "sub"].compactMap { extensionName in
            UTType(filenameExtension: extensionName)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return registerExternalSubtitle(url, for: movie, onIssue: onIssue)
    }

    func registerDownloadedSubtitle(_ url: URL, result: OpenSubtitlesSearchResult, for movie: URL) -> SubtitleTrack? {
        guard movie == selectedURL, url.isFileURL, url.pathExtension.uppercased() == result.format else { return nil }
        let track = SubtitleTrack(
            streamIndex: nil, codec: MediaProbeService.externalCodec(for: url),
            language: LanguageNames.canonical(result.language), title: nil,
            isDefault: false, isForced: result.isForced, isHearingImpaired: result.isHearingImpaired,
            externalPath: url.path, downloadName: result.trackName)
        if let existing = subtitleTracks.first(where: { $0.id == track.id }) { return existing }
        subtitleTracks.append(track)
        return track
    }

    func registerExternalSubtitle(
        _ url: URL, for movie: URL? = nil, onIssue: (String) -> Void = { _ in }
    ) -> SubtitleTrack? {
        guard let selectedURL, movie == nil || movie == selectedURL else { return nil }
        guard url.isFileURL else {
            onIssue(L10n.text("No se pudieron añadir los subtítulos"))
            return nil
        }
        do {
            let tracks = try MediaProbeService.externalTracks(
                url: url, movieStem: selectedURL.deletingPathExtension().lastPathComponent)
            guard let choice = tracks.first(where: \.isDefault) ?? tracks.first else { return nil }
            if let issue = choice.externalFileIssue() {
                onIssue(issue)
                return nil
            }
            if choice.bitmapCompanionPath != nil {
                // Both halves refer to the same set of tracks. Refresh that
                // set in place, never replace an applied selection by index.
                let path = choice.externalPath
                if let active = selectedSubtitle, active.externalPath == path,
                    !tracks.contains(where: { $0.id == active.id })
                {
                    onIssue(L10n.text("El índice VobSub ha cambiado. Elige otra pista antes de volver a añadirlo."))
                    return nil
                }
                let index = subtitleTracks.firstIndex(where: { $0.externalPath == path }) ?? subtitleTracks.endIndex
                subtitleTracks.removeAll { $0.externalPath == path }
                subtitleTracks.insert(contentsOf: tracks, at: index)
            } else if let existing = subtitleTracks.first(where: { $0.id == choice.id }) {
                return existing
            } else {
                subtitleTracks.append(choice)
            }
            return choice
        } catch {
            onIssue(error.localizedDescription)
            return nil
        }
    }

    func playRecent(_ item: RecentMediaItem) {
        playLibraryItem(item.url)
    }

    // Resolve a movie symlink again on each request. The cache's own
    // storage must still reject symlinks.
    private static func movieSource(_ url: URL) -> PreparedMediaCache.SourceIdentity? {
        if let source = try? PreparedMediaCache.SourceIdentity(url) { return source }
        return try? PreparedMediaCache.SourceIdentity(url.resolvingSymlinksInPath())
    }

    private func clearAnalysis() {
        probeInfo = nil
        unsupportedVideoCodec = nil
        probedSource = nil
        audioTracks = []
        subtitleTracks = []
        chapters = []
        selectedAudioID = nil
        selectedSubtitleID = nil
        audioDelay = 0
        subtitleDelay = 0
        audioOutputMode = .original
        mediaDescription = nil
        duration = 0
        demandAnalysis = nil
        resetStreamSessionMetrics()
    }

    // Install only probes which can feed one of the two copy-only routes.
    // Unknown formats never need bitrate analysis, discovery or authorization.
    private func acceptProbe(_ info: MediaProbe) -> Bool {
        guard ["h264", "hevc"].contains(info.videoCodec.lowercased()) else {
            clearAnalysis()
            playlistAudioConsent.reset()
            unsupportedVideoCodec = info.videoCodec
            let name =
                switch info.videoCodec.lowercased() {
                case "mpeg2video": "MPEG-2"
                case "mpeg4": "MPEG-4 Part 2"
                case "unknown", "": L10n.text("un formato desconocido")
                default: info.videoCodec.uppercased()
                }
            presentError(
                title: "Formato de vídeo no compatible",
                detail: L10n.format(
                    "Este vídeo usa %@. Elige una copia en H.264 o HEVC. AirCiller no convierte el vídeo.", name)
            )
            return false
        }
        unsupportedVideoCodec = nil
        probeInfo = info
        audioTracks = info.audioTracks
        subtitleTracks = info.subtitleTracks
        return true
    }

    // A missing successor must not leave the completed movie's tracks and
    // Play command attached to the new error. Do not mark the successor as opened.
    private func selectUnpreparedMovie(_ url: URL, startingAt requestedStart: Double? = nil) {
        removedPlayback = nil
        selectedURL = url
        removedCurrentRecent = false
        clearAnalysis()
        let queued = queueItems.first(where: { $0.path == url.path })
        currentTime =
            requestedStart
            ?? LibraryProgress.resumePosition(
                queued: queued, recent: recentItems.first(where: { $0.path == url.path }))
    }

    func loadVideo(
        _ url: URL, autoStart: Bool, startingAt requestedStart: Double? = nil,
        continuingPlaylist: Bool = false
    ) {
        guard !libraryNeedsRecovery else { return }
        #if AIRCILLER_PLAYBACK_CHECKS
            onPlaybackCheckLoad?(url)
        #endif
        let commandLineSubtitleIndex = autoStart ? launchOptions.subtitleStreamIndex : nil
        mediaAnalysisTasks.cancelAll()
        if autoStart { transitionPower.begin() }
        stop(resetStatus: false, preservingPlaylist: continuingPlaylist, preservingTransition: autoStart)
        selectUnpreparedMovie(url, startingAt: requestedStart)
        hasError = false
        status = "Analizando la película…"
        detail = "Comprobando duración, Dolby Vision, HDR, audio, subtítulos y capítulos."
        let analysisID = UUID()
        if autoStart { playbackRequest = PlaybackRequest() }
        activeAnalysis = (analysisID, autoStart)
        touchRecent(url: url, duration: 0, position: currentTime)

        mediaAnalysisTasks.replacePrimary(
            with: Task { [weak self] in
                guard let self else { return }
                do {
                    let source = Self.movieSource(url)
                    let info = try await MediaProbeService.probe(url: url)
                    try Task.checkCancellation()
                    guard let analysis = self.activeAnalysis, analysis.id == analysisID else { return }
                    let automaticStartID = analysis.autoStart ? self.automaticStartWait.begin() : nil
                    self.activeAnalysis = nil
                    self.probedSource = source
                    guard self.validateMovieSource(url), self.acceptProbe(info) else {
                        if let automaticStartID { self.automaticStartWait.finish(automaticStartID) }
                        return
                    }
                    self.chapters = info.chapters
                    if !self.effectiveAudioLanguage.isEmpty,
                        let preferredAudio = AudioTrackSelection.preferredTrack(
                            in: info.audioTracks,
                            language: self.effectiveAudioLanguage
                        )
                    {
                        self.selectedAudioID = preferredAudio.id
                    } else {
                        self.selectedAudioID =
                            (info.audioTracks.first(where: \.isDefault) ?? info.audioTracks.first)?.id
                    }
                    if let commandLineSubtitleIndex {
                        self.selectedSubtitleID =
                            info.subtitleTracks.first(where: {
                                $0.streamIndex == commandLineSubtitleIndex
                            })?.id
                    } else if !self.effectiveSubtitleLanguage.isEmpty {
                        self.selectedSubtitleID =
                            self.automaticSubtitleTrack(in: info.subtitleTracks)?.id
                    }
                    self.duration = info.duration
                    if LibraryProgress.restartsAtBeginning(self.currentTime, duration: info.duration) {
                        self.currentTime = 0
                    }
                    self.mediaDescription = info.displayDescription
                    self.startDemandAnalysis(url: url, probe: info)
                    self.status = "Lista para reproducir"
                    self.detail =
                        info.isDolbyVision
                        ? "Dolby Vision se mantendrá intacto. Elige las pistas y pulsa Reproducir."
                        : "El vídeo se enviará sin recodificar. Elige las pistas y pulsa Reproducir."
                    self.touchRecent(url: url, duration: info.duration, position: self.currentTime)
                    if let automaticStartID {
                        await self.startAfterNetworkSettles(waitID: automaticStartID)
                    }
                } catch is CancellationError {
                    if self.activeAnalysis?.id == analysisID {
                        self.activeAnalysis = nil
                        self.transitionPower.end()
                    }
                    return
                } catch {
                    guard !Task.isCancelled, self.activeAnalysis?.id == analysisID else { return }
                    self.activeAnalysis = nil
                    self.hasError = true
                    self.transitionPower.end()
                    self.status = "No se pudo analizar la película"
                    self.detail = error.localizedDescription
                }
            })
    }

    // A natural ending parks the clock at the duration. Even a manual seek
    // into the credits must still start from the point the user chose.
    var willReplayFromStart: Bool {
        !isStreaming && duration > 0 && currentTime >= duration
    }

    func start() {
        if willReplayFromStart { currentTime = 0 }
        start(at: moviePosition)
    }

    func start(at requestedTime: Double) {
        start(at: requestedTime, request: PlaybackRequest())
    }

    private func start(at requestedTime: Double, request: PlaybackRequest) {
        guard discoveryStartTime == nil else { return }
        playbackRequest = request
        remoteReceiverObservation = nil
        cancelAuthorizationPreflight()
        authorizationRetryPolicy.reset()
        continueStart(at: requestedTime)
    }

    private func startAfterNetworkSettles(waitID: UUID) async {
        defer { automaticStartWait.finish(waitID) }
        guard !Task.isCancelled, automaticStartWait.id == waitID else { return }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !network.isReady, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled, automaticStartWait.id == waitID else { return }
        }
        guard !Task.isCancelled, automaticStartWait.finish(waitID), let playbackRequest else { return }
        start(at: moviePosition, request: playbackRequest)
    }

    private func startDemandAnalysis(url: URL, probe: MediaProbe) {
        mediaAnalysisTasks.replaceDemand(
            with: Task { [weak self] in
                guard let self else { return }
                do {
                    let analysis = try await StreamDemandAnalyzer.analyze(
                        url: url,
                        duration: probe.duration
                    )
                    try Task.checkCancellation()
                    guard self.selectedURL == url else { return }
                    self.demandAnalysis = analysis
                } catch is CancellationError {
                    return
                } catch {
                    self.playbackLogger.warning(
                        "No se pudieron calcular los picos del archivo: \(error.localizedDescription, privacy: .private)"
                    )
                }
            })
    }

    private func continueStart(at requestedTime: Double) {
        guard let selectedURL, let info = probeInfo else { return }
        guard validateMovieSource(selectedURL) else { return }
        guard validateSubtitleSource(selectedSubtitleID) else { return }
        guard airPlay.selectedDevice != nil else {
            discoveryStartTime = requestedTime
            hasError = false
            status = "Buscando destinos AirPlay…"
            detail = ""
            if !airPlay.isScanning {
                if airPlay.devices.count > 1 {
                    finishDiscoveryStart()
                } else {
                    retryDiscovery()
                }
            }
            return
        }
        guard network.isReady else {
            presentError(
                title: "No hay una red local preparada",
                detail: "Conecta el Mac y el receptor a la misma red y vuelve a intentarlo."
            )
            return
        }
        if airPlay.needsAuthorizationLookup {
            status = "Comprobando autorización de AirPlay…"
            detail = "AirCiller continuará automáticamente cuando macOS confirme el acceso seguro."
            checkPlaybackAccess(for: selectedURL, at: requestedTime) { controller in
                try await controller.refreshAuthorization()
            }
            return
        }
        if let subtitle = selectedSubtitle, let reason = subtitle.unsupportedReason {
            presentError(title: "Esta pista no puede enviarse todavía", detail: reason)
            return
        }
        if audioOutputMode == .original, let audio = selectedAudio,
            let authorized = playlistAudioConsent.authorizedOutput(
                for: audio, isDirectMP4: info.isHDR && selectedSubtitle != nil, audioDelay: audioDelay)
        {
            sessionAudioOutput = authorized
        }
        guard trackSettings.hasSupportedAudioOutput(audio: selectedAudio, isHDR: info.isHDR) else {
            presentError(
                title: "Conversión de audio no disponible",
                detail:
                    "La conversión a FLAC necesita una pista compatible con precisión y canales conocidos y la ruta HLS. Elige otra salida de audio."
            )
            return
        }
        if let audio = selectedAudio,
            audioOutputMode == .original,
            !audio.canPassThrough
        {
            pendingStartTime = requestedTime
            requestAudioConversion(for: audio)
            return
        }
        if airPlay.needsAuthorizationValidation {
            status = L10n.format("Comprobando autorización con %@…", airPlay.destinationName)
            detail = "Se comprueba el acceso antes de preparar la película."
            checkPlaybackAccess(for: selectedURL, at: requestedTime) { controller in
                try await controller.validateAuthorization()
            }
            return
        }
        if airPlay.requiresPairing {
            requestAuthorizationRenewal(retryAt: requestedTime)
            return
        }
        if info.isHDR, selectedSubtitle != nil {
            if let storageError = Self.storagePreflightError(fileSize: info.fileSize, sizeMultiplier: 1.12) {
                presentError(title: "No hay espacio temporal suficiente", detail: storageError)
                return
            }
            beginDirectHDRSubtitleStreaming(url: selectedURL, info: info, requestedTime: requestedTime)
        } else {
            beginStreaming(url: selectedURL, info: info, requestedTime: requestedTime)
        }
    }

    private func checkPlaybackAccess(
        for movie: URL, at requestedTime: Double,
        operation: @escaping @MainActor (AirPlayController) async throws -> Void
    ) {
        let destinationID = airPlay.selectedDeviceID
        pendingStartTime = requestedTime
        isPreparing = true
        authorizationPreflight.start { [airPlay] in
            // Discovery can finish before this task even begins.
            guard airPlay.selectedDeviceID == destinationID else { throw DirectAirPlayError.destinationChanged }
            try await operation(airPlay)
            guard airPlay.selectedDeviceID == destinationID else { throw DirectAirPlayError.destinationChanged }
        } onSuccess: { [weak self] in
            guard let self, self.selectedURL == movie else { return }
            self.isPreparing = false
            self.continueStart(at: requestedTime)
        } onFailure: { [weak self] error in
            guard let self, self.selectedURL == movie else { return }
            self.isPreparing = false
            self.handleStartFailure(error, title: "No se pudo comprobar la autorización", retryAt: requestedTime)
        }
    }

    private func finishDiscoveryStart() {
        guard let time = discoveryStartTime, !airPlay.isScanning else { return }
        if airPlay.selectedDevice == nil, airPlay.devices.count > 1, airPlay.scanError == nil {
            discoveryNeedsRetry = false
            status = "Elige un destino AirPlay"
            return
        }
        guard airPlay.selectedDevice != nil, airPlay.scanError == nil else {
            discoveryNeedsRetry = true
            status =
                airPlay.scanError == nil
                ? "No se encontraron destinos AirPlay" : "No se pudieron buscar destinos AirPlay"
            detail = airPlay.scanError ?? ""
            return
        }
        discoveryStartTime = nil
        discoveryNeedsRetry = false
        continueStart(at: time)
    }

    func retryDiscovery() {
        guard discoveryStartTime != nil, !airPlay.isScanning else { return }
        discoveryNeedsRetry = false
        status = "Buscando destinos AirPlay…"
        detail = ""
        Task { [weak self] in
            guard let self, self.discoveryStartTime != nil else { return }
            await self.airPlay.refreshDevices()
        }
    }

    private func requestAudioConversion(for audio: AudioTrack, edit: TrackSettings? = nil) {
        pendingTrackEdit = edit
        conversionReason = L10n.format(
            "La pista %@ necesita conversión. E-AC-3 tiene pérdida y admite hasta 5.1 canales. El vídeo y el archivo original no cambian.",
            audio.codec.uppercased())
        if canOfferLosslessAudioConversion {
            conversionReason = L10n.text(
                "Esta pista necesita conversión para reproducirse. FLAC conserva las muestras y todos los canales; E-AC-3 añade pérdida y admite hasta 5.1 canales. Los objetos Atmos no se conservan. El vídeo y el archivo original no cambiarán."
            )
        } else if audio.codec.lowercased().hasPrefix("pcm_") {
            conversionReason = L10n.text(
                "El envío de PCM original no está validado en esta ruta de AirCiller. E-AC-3 añade pérdida. Para conservar las muestras, cancela y elige FLAC sin pérdida en las opciones de audio, si está disponible. El vídeo y el archivo original no cambiarán."
            )
        } else if audio.codec.lowercased() == "flac" {
            conversionReason = L10n.format(
                "La distribución de canales FLAC (%@) no se conserva con el empaquetado actual. Elige otra pista o autoriza convertir solo el audio a E-AC-3. No se cambiará el vídeo ni el archivo original.",
                audio.channelLayout ?? L10n.text("Desconocido"))
        }
        if edit == nil {
            transitionPower.begin()
            status = "Esperando autorización de audio"
            detail = "Autoriza la conversión en el Mac para continuar la playlist."
        }
        showConversionAlert = true
    }

    private func acceptAudioChoice(_ apply: (AudioTrack) -> Void) {
        guard showConversionAlert, let audio = remoteConversionAudio, audio == audioForConversion else { return }
        let edit = pendingTrackEdit
        showConversionAlert = false
        guard let selectedURL, validateMovieSource(selectedURL) else {
            playbackRequest?.declined = true
            return
        }
        if let edit {
            // The network, source or available space may have changed while
            // the sheet was open. Do not grant consent for a rejected edit.
            trackChangeIssue = trackEditIssue(edit)?.message
            guard trackChangeIssue == nil else {
                playbackRequest?.declined = true
                return
            }
            trackSettings = edit
        }
        apply(audio)
        if edit != nil {
            // Use the movie clock at acceptance, not when the panel opened.
            start(at: moviePosition, request: playbackRequest ?? PlaybackRequest())
        } else {
            continueStart(at: pendingStartTime)
        }
    }

    func confirmAudioConversion(to mode: AudioOutputMode = .compatible, rememberForPlaylist: Bool = true) {
        guard mode == .compatible || (mode == .losslessFLAC && canOfferLosslessAudioConversion)
        else { return }
        acceptAudioChoice { audio in
            if rememberForPlaylist {
                playlistAudioConsent.authorize(audio: audio, output: mode)
            } else {
                playlistAudioConsent.reset()
            }
            sessionAudioOutput = mode
        }
    }

    var unchangedOriginalID: String? {
        guard var edit = pendingTrackEdit, let selectedAudio, selectedAudio.canPassThrough else { return nil }
        // Keep the action if this same soundtrack would also change a
        // subtitle, a delay or an explicitly converted output.
        edit.audioID = selectedAudio.id
        return edit == trackSettings ? selectedAudio.id : nil
    }

    func useOriginalAlternative(_ track: AudioTrack) {
        guard audioForConversion?.originalAlternatives(in: audioTracks).contains(track) == true else { return }
        if track.id == unchangedOriginalID {
            cancelAudioConversion()
            return
        }
        acceptAudioChoice { _ in
            playlistAudioConsent.reset()
            selectedAudioID = track.id
            audioOutputMode = .original
        }
    }

    func cancelAudioConversion() {
        guard showConversionAlert else { return }
        let editing = pendingTrackEdit != nil
        showConversionAlert = false
        playbackRequest?.declined = true
        if editing { return }
        playlistAudioConsent.reset()
        transitionPower.end()
        status = "Conversión cancelada"
        detail = "No se ha cambiado ni reproducido nada. Puedes elegir otra pista de audio."
    }

    func resolveRemoteConversion(decisionID: UUID, approve: Bool, equivalentEpisodes: Bool) -> Bool {
        guard showConversionAlert, remoteConversionDecisionID == decisionID,
            let expectedAudio = remoteConversionAudio, expectedAudio == audioForConversion
        else { return false }
        if approve {
            confirmAudioConversion(to: .compatible, rememberForPlaylist: equivalentEpisodes)
        } else {
            cancelAudioConversion()
        }
        return true
    }

    // Track IDs are stream indices in one particular file. Do not send them
    // (or a conversion decision) to a replacement at the same path.
    private func validateMovieSource(_ url: URL) -> Bool {
        let current = Self.movieSource(url)
        if let current, current == probedSource {
            movieFileIssue = nil
            unavailableLibraryPaths.remove(url.path)
            return true
        }
        let missing = current == nil
        trackChangeIssue = nil
        if isStreaming {
            movieFileIssue = L10n.text(
                missing
                    ? "Falta el vídeo original. Vuelve a conectar el disco y aplica los cambios de nuevo."
                    : "El vídeo original ha cambiado. Para cambiar de pista, detén la reproducción y vuelve a abrirlo.")
        } else {
            if missing { unavailableLibraryPaths.insert(url.path) }
            mediaAnalysisTasks.cancelAll()
            playlistAudioConsent.reset()
            clearAnalysis()
            presentError(
                title: missing ? "No se encuentra el archivo" : "El archivo ha cambiado",
                detail: missing
                    ? "Puede haberse movido o eliminado." : "Vuelve a analizar el vídeo para comprobar sus pistas."
            )
        }
        return false
    }

    private func subtitleSourceIssue(_ id: String?) -> String? {
        guard let id else { return nil }
        guard let track = subtitleTracks.first(where: { $0.id == id }) else {
            return L10n.text("La pista de subtítulos ya no está disponible. Elige otra en Audio y subtítulos.")
        }
        return track.externalFileIssue()
    }

    private func validateSubtitleSource(_ id: String?) -> Bool {
        trackChangeIssue = subtitleSourceIssue(id)
        guard let trackChangeIssue else { return true }
        if !isStreaming {
            presentError(title: "No se pueden leer los subtítulos", detail: trackChangeIssue)
        }
        return false
    }

    enum TrackEditIssue {
        case missingTrack(String)
        case unavailable(String)

        var message: String {
            switch self {
            case .missingTrack(let text), .unavailable(let text): text
            }
        }
    }

    private func trackEditIssue(_ settings: TrackSettings) -> TrackEditIssue? {
        if let reason = subtitleSourceIssue(settings.subtitleID)
            ?? subtitleTracks.first(where: { $0.id == settings.subtitleID })?.unsupportedReason
        {
            return .missingTrack(reason)
        }
        let audio = audioTracks.first { $0.id == settings.audioID }
        if settings.audioID != nil, audio == nil {
            return .missingTrack(
                L10n.text("La pista de audio ya no está disponible. Elige otra en Audio y subtítulos."))
        }
        guard settings.hasSupportedAudioOutput(audio: audio, isHDR: probeInfo?.isHDR) else {
            return .unavailable(
                L10n.text("No se puede aplicar esta salida de audio. Elige otro formato o restablece la sincronía."))
        }
        guard isStreaming else { return nil }
        guard network.isReady, airPlay.selectedDevice != nil else {
            return .unavailable(L10n.text("Comprueba la conexión y vuelve a aplicar los cambios."))
        }
        if let info = probeInfo, info.isHDR, settings.subtitleID != nil,
            let reason = Self.storagePreflightError(fileSize: info.fileSize, sizeMultiplier: 1.12)
        {
            return .unavailable(reason)
        }
        return nil
    }

    @discardableResult
    func applyTrackSettings(
        _ proposed: TrackSettings? = nil, onTrackIssue: (TrackEditIssue) -> Void = { _ in }
    ) -> Bool {
        if let proposed, !commandAvailability.canEditTracks || proposed == trackSettings { return false }
        let settings = proposed ?? trackSettings
        guard probeInfo != nil, let selectedURL, validateMovieSource(selectedURL) else { return false }
        // A rejected draft is not a failed Play. Only the editor (or remote
        // caller) needs to know; keep any existing session error intact.
        if let reason = trackEditIssue(settings) {
            onTrackIssue(reason)
            return false
        }
        trackChangeIssue = nil
        if let proposed {
            if isStreaming, proposed.audioOutputMode == .original,
                let audio = audioTracks.first(where: { $0.id == proposed.audioID }), !audio.canPassThrough
            {
                playbackRequest = PlaybackRequest()
                requestAudioConversion(for: audio, edit: proposed)
                return true
            }
            trackSettings = proposed
        }
        if isStreaming || isPreparing {
            let target = moviePosition
            status = "Aplicando pistas…"
            detail = "Se preparará de nuevo la película completa y continuará desde el mismo punto."
            start(at: target)
        } else {
            hasError = false
            status = "Pistas preparadas"
            detail = "Los cambios se aplicarán al iniciar la reproducción."
        }
        return true
    }

    func togglePlayback() {
        guard commandAvailability.canTogglePlayback else { return }
        guard isStreaming else {
            start()
            return
        }
        if isPlaying {
            if airPlay.pause() {
                status = L10n.format("Pausando en %@…", airPlay.destinationName)
                detail = "AirCiller actualizará el estado cuando el receptor confirme la pausa."
            }
        } else {
            if airPlay.resume() {
                status = L10n.format("Reanudando en %@…", airPlay.destinationName)
                detail = "AirCiller actualizará el estado cuando el receptor confirme la reproducción."
            }
        }
    }

    func seek(to time: Double) {
        guard commandAvailability.canSeek, time.isFinite else { return }
        let target = min(max(time, 0), max(duration - 0.5, 0))
        currentTime = target
        if isStreaming {
            status = L10n.format("Saltando a %@…", TimeFormatting.duration(target))
            detail = "Cambiando de posición…"
            awaitingSeekPosition = true
            airPlay.seek(to: target)
        }
    }

    func skip(by seconds: Double) {
        seek(to: currentTime + seconds)
    }

    func previousChapter() {
        guard commandAvailability.canChangeChapter else { return }
        let target = chapters.last(where: { $0.start < moviePosition - 3 })?.start ?? 0
        seek(to: presentationPosition(forMovie: target))
    }

    func nextChapter() {
        guard commandAvailability.canChangeChapter else { return }
        guard let target = chapters.first(where: { $0.start > moviePosition + 1 })?.start else { return }
        seek(to: presentationPosition(forMovie: target))
    }

    var currentChapterSkip: ChapterSkip? {
        guard isStreaming, commandAvailability.canSeek else { return nil }
        return ChapterSkip.current(at: moviePosition, chapters: chapters, duration: movieDuration)
    }

    @discardableResult
    func skipMarkedChapter() -> Bool {
        guard let marker = currentChapterSkip else { return false }
        seek(to: presentationPosition(forMovie: marker.chapter.end))
        return true
    }

    func stop(resetStatus: Bool = true, preservingPlaylist: Bool = false, preservingTransition: Bool = false) {
        remoteControlSessionID = UUID()
        remoteReceiverObservation = nil
        preparedPlaybackInformation = nil
        sessionAudioOutput = nil
        if !preservingPlaylist {
            playlistAudioConsent.reset()
            remoteSessionAudioLanguage = nil
            remoteSessionSubtitleLanguage = nil
        }
        if !preservingTransition { transitionPower.end() }
        saveStoppedPosition()
        activeAnalysis = nil
        automaticStartWait.cancel()
        discoveryStartTime = nil
        discoveryNeedsRetry = false
        mediaAnalysisTasks.cancelAll()
        cancelAuthorizationPreflight()
        airPlay.cancelPairing()
        showConversionAlert = false
        cleanupRuntime()
        if resetStatus {
            airPlay.cancelAuthorizationLookup()
            hasError = false
            status = selectedURL == nil ? "Listo" : "Detenido"
            detail =
                selectedURL == nil
                ? "Elige una película y AirCiller comprobará todas sus pistas."
                : "No queda ningún proceso reproduciendo en segundo plano."
        }
    }

    func playQueueItem(_ item: QueueMediaItem) {
        playLibraryItem(item.url)
    }

    // Remote callers cannot use a modal Locate File alert on the Mac.
    func requestRemotePlayback(_ item: QueueMediaItem, fromBeginning: Bool) -> Bool {
        playLibraryItem(item.url, action: fromBeginning ? .restart : .play, offerToLocate: false)
    }

    var playbackStartPending: Bool {
        activeAnalysis?.autoStart == true || isWaitingToStart || isPreparing || showConversionAlert
            || airPlay.isPairingPresented
    }

    private enum LibraryPlay: Equatable {
        case play
        case continueSeason(at: Double)
        case restart
    }

    @discardableResult
    private func playLibraryItem(_ url: URL, action: LibraryPlay = .play, offerToLocate: Bool = true) -> Bool {
        guard !libraryNeedsRecovery else { return false }
        if selectedURL == url, action != .restart {
            if isStreaming {
                if !isPlaying { togglePlayback() }
                return true
            }
            if isAnalyzing {
                // A first Play during the initial probe promotes it to autoplay.
                // Subsequent clicks must not restart that same probe.
                if activeAnalysis?.autoStart == false {
                    transitionPower.begin()
                    playbackRequest = PlaybackRequest()
                    activeAnalysis?.autoStart = true
                }
                return true
            }
            if playbackStartPending { return true }
        }
        guard libraryFileExists(url, offerToLocate: offerToLocate) else { return false }
        let position: Double? =
            switch action {
            case .play: nil
            case .continueSeason(let time): time
            case .restart: 0
            }
        if selectedURL == url, probeInfo != nil, let probedSource, Self.movieSource(url) == probedSource {
            // Restart ends session permission, not the inspector's choices for this file.
            if action == .restart { stop() }
            let watched = queueItems.first(where: { $0.path == url.path })?.watched == true
            let resume = position ?? (watched ? 0 : moviePosition)
            currentTime = LibraryProgress.restartsAtBeginning(resume, duration: movieDuration) ? 0 : resume
            removedCurrentRecent = false
            touchRecent(url: url, duration: movieDuration, position: currentTime)
            start()
            return true
        }
        loadVideo(url, autoStart: true, startingAt: position)
        return true
    }

    var libraryAnalysis: LibraryProgress.Analysis? {
        guard let selectedURL, let probeInfo else { return nil }
        return .init(path: selectedURL.path, duration: probeInfo.duration)
    }

    func continuation(forSeason id: String) -> SeasonContinuation? {
        guard seasonFolders.contains(where: { $0.id == id }) else { return nil }
        return SeasonContinuation.target(
            seasonID: id, items: queueItems, recent: recentItems, analysis: libraryAnalysis)
    }

    var canContinueSeason: Bool {
        !libraryNeedsRecovery && !isAnalyzing && !isPreparing && !isWaitingToStart
            && airPlay.authorizationState != .checking && !airPlay.isPairingPresented && !showConversionAlert
    }

    @discardableResult
    func continueSeason(_ id: String, expecting itemID: String? = nil) -> Bool {
        guard canContinueSeason, let target = continuation(forSeason: id),
            itemID == nil || itemID == target.item.id
        else { return false }
        return playLibraryItem(target.item.url, action: .continueSeason(at: target.position))
    }

    func playQueueItemFromBeginning(_ item: QueueMediaItem) {
        playLibraryItem(item.url, action: .restart)
    }

    func playRecentFromBeginning(_ item: RecentMediaItem) {
        playLibraryItem(item.url, action: .restart)
    }

    func removeQueueItem(_ item: QueueMediaItem) {
        guard !libraryNeedsRecovery, queueItems.contains(where: { $0.id == item.id }) else { return }
        let previousItems = queueItems
        let next = focusedQueueItemID == item.id ? focusedQueueOrder?.neighbourAfterRemoval : focusedQueueRow
        queueItems.removeAll { $0.id == item.id }
        HistoryStore.saveQueue(queueItems)
        registerQueueUndo(before: previousItems, actionName: "Quitar de la playlist")
        focusedQueueRow = visibleQueueRow(next)
    }

    func setLibraryUndoManager(_ manager: UndoManager?) {
        guard libraryUndoManager !== manager else { return }
        libraryUndoManager?.removeAllActions(withTarget: self)
        libraryUndoManager = manager
    }

    // Only the Undo actions own this bookmark. Removing an entry does not
    // stop playback, and the same opening can be removed from both lists.
    @MainActor private final class RemovedPlayback {
        let path: String
        var position: Double = 0
        var duration: Double = 0
        var finished = false

        init(path: String) { self.path = path }
    }

    private func playbackRemovedBy<Item>(_ edit: LibraryListUndo<Item>) -> RemovedPlayback? where Item.ID == String {
        guard !edit.restoredItems.isEmpty, let path = selectedURL?.path,
            edit.restoredItems.contains(where: { $0.id == path })
        else { return nil }
        if let removedPlayback { return removedPlayback }
        let playback = RemovedPlayback(path: path)
        removedPlayback = playback
        return playback
    }

    private func rememberRemovedPlayback() {
        guard let removedPlayback, movieDuration > 0 else { return }
        removedPlayback.position = bookmarkPosition
        removedPlayback.duration = movieDuration
    }

    private func registerQueueUndo(before items: [QueueMediaItem], actionName: String, removedSeason: String? = nil) {
        guard let edit = LibraryListUndo(before: items, after: queueItems) else { return }
        registerQueueUndo(edit, focus: focusedQueueRow, actionName: actionName, removedSeason: removedSeason)
    }

    private func registerQueueUndo(
        _ edit: LibraryListUndo<QueueMediaItem>, focus: QueueOrdering.Row?, actionName: String, removedSeason: String?
    ) {
        // A manual move or removal (including Undo/Redo) wins over a pending scan.
        queueEdit &+= 1
        if isImportingLibrary {
            for item in edit.restoredItems { removalsDuringImport[item.path] = queueEdit }
            if let removedSeason {
                // Removing a season also excludes episodes the scan has yet to discover.
                removalsDuringImport[removedSeason] = edit.restoredItems.isEmpty ? nil : queueEdit
            }
        }
        libraryUndoManager?.registerUndo(withTarget: self) { [playback = playbackRemovedBy(edit)] coordinator in
            MainActor.assumeIsolated {
                coordinator.registerQueueUndo(
                    edit.inverse(in: coordinator.queueItems), focus: coordinator.focusedQueueRow,
                    actionName: actionName,
                    removedSeason: removedSeason
                )
                coordinator.rememberRemovedPlayback()
                coordinator.queueItems = edit.applying(to: coordinator.queueItems) { item in
                    guard let playback, playback.path == item.id, playback.duration > 0 else { return item }
                    var restored = item
                    restored.lastPosition = playback.position
                    restored.duration = playback.duration
                    if playback.finished { restored.watched = true }
                    return restored
                }
                coordinator.focusedQueueRow = coordinator.visibleQueueRow(focus)
                HistoryStore.saveQueue(coordinator.queueItems)
            }
        }
        libraryUndoManager?.setActionName(L10n.text(actionName))
    }

    private func registerRecentUndo(before items: [RecentMediaItem], focus: String?, actionName: String) {
        guard let edit = LibraryListUndo(before: items, after: recentItems) else { return }
        registerRecentUndo(edit, focus: focus, actionName: actionName)
    }

    private func registerRecentUndo(_ edit: LibraryListUndo<RecentMediaItem>, focus: String?, actionName: String) {
        libraryUndoManager?.registerUndo(withTarget: self) { [playback = playbackRemovedBy(edit)] coordinator in
            MainActor.assumeIsolated {
                coordinator.applyRecentUndo(edit, focus: focus, actionName: actionName, playback: playback)
            }
        }
        libraryUndoManager?.setActionName(L10n.text(actionName))
    }

    private func applyRecentUndo(
        _ edit: LibraryListUndo<RecentMediaItem>, focus: String?, actionName: String, playback: RemovedPlayback?
    ) {
        registerRecentUndo(edit.inverse(in: recentItems), focus: focusedRecentItemID, actionName: actionName)
        rememberRemovedPlayback()
        recentItems = edit.applying(to: recentItems, maximumCount: HistoryStore.maximumRecentItems) { item in
            guard let playback, playback.path == item.id, playback.duration > 0 else { return item }
            var restored = item
            restored.duration = playback.duration
            restored.lastPosition =
                LibraryProgress.restartsAtBeginning(playback.position, duration: playback.duration)
                ? 0 : playback.position
            return restored
        }
        focusedRecentItemID = focus.flatMap { id in recentItems.contains { $0.id == id } ? id : nil }
        saveEditedRecents()
    }

    // Removing the current entry lasts for this opening, including late
    // analysis and Stop. Undo restores the latest position, not a stale one.
    private func saveEditedRecents() {
        if let selectedURL {
            removedCurrentRecent = !recentItems.contains { $0.path == selectedURL.path }
        }
        HistoryStore.saveRecent(recentItems)
    }

    // Folding a season isn't an undoable edit. Restore focus to the visible
    // parent if an episode was folded away since the edit.
    private func visibleQueueRow(_ row: QueueOrdering.Row?) -> QueueOrdering.Row? {
        guard libraryTab == .playlist else { return nil }
        switch row {
        case .item(let id):
            guard let item = queueItems.first(where: { $0.id == id }) else { return nil }
            if let seasonID = item.seasonID, seasonFolders.contains(where: { $0.id == seasonID && !$0.isExpanded }) {
                return .season(seasonID)
            }
            return row
        case .season(let id):
            guard seasonFolders.contains(where: { $0.id == id }), queueItems.contains(where: { $0.seasonID == id })
            else { return nil }
            return row
        case nil:
            return nil
        }
    }

    func focusQueueItem(_ item: QueueMediaItem) {
        guard let row = visibleQueueRow(.item(item.id)) else { return }
        focusedQueueRow = row
    }

    @discardableResult
    func setDisplayTitle(_ text: String?, for id: String) -> Bool {
        // A pending scan preserves existing rows, including explicit additions
        // from the same drop. Undo and an already open editor can finish safely.
        guard !libraryNeedsRecovery,
            let index = queueItems.firstIndex(where: { $0.id == id })
        else { return false }
        let value = text.flatMap(EpisodePresentation.validCorrection)
        guard text == nil || value != nil else { return false }
        let previous = queueItems[index].displayTitleOverride
        guard previous != value else { return true }
        libraryUndoManager?.registerUndo(withTarget: self) { coordinator in
            MainActor.assumeIsolated { _ = coordinator.setDisplayTitle(previous, for: id) }
        }
        libraryUndoManager?.setActionName(L10n.text("Editar nombre mostrado"))
        queueItems[index].displayTitleOverride = value
        HistoryStore.saveQueue(queueItems)
        return true
    }

    func focusQueueSeason(_ id: String) {
        guard let row = visibleQueueRow(.season(id)) else { return }
        focusedQueueRow = row
    }

    func clearQueueFocus() {
        focusedQueueRow = nil
    }

    private var focusedQueueOrder: QueueOrdering? {
        guard libraryTab == .playlist, !libraryNeedsRecovery, let focusedQueueRow else { return nil }
        return QueueOrdering(queueItems, row: focusedQueueRow)
    }

    var canMoveFocusedQueueItemUp: Bool { focusedQueueOrder?.canMoveUp == true }
    var canMoveFocusedQueueItemDown: Bool { focusedQueueOrder?.canMoveDown == true }

    @discardableResult
    func moveFocusedQueueItem(by offset: Int) -> Bool {
        applyQueueOrder(focusedQueueOrder?.moving(by: offset))
    }

    @discardableResult
    func moveQueueRow(_ row: QueueOrdering.Row, before destinationID: String?) -> Bool {
        guard libraryTab == .playlist, !libraryNeedsRecovery else { return false }
        return applyQueueOrder(QueueOrdering(queueItems, row: row)?.moving(before: destinationID))
    }

    private func applyQueueOrder(_ reordered: [QueueMediaItem]?) -> Bool {
        guard let reordered, reordered != queueItems else { return false }
        let previousItems = queueItems
        queueItems = reordered
        HistoryStore.saveQueue(queueItems)
        registerQueueUndo(before: previousItems, actionName: "Ordenar la playlist")
        return true
    }

    func clearQueue() {
        guard !libraryNeedsRecovery, !isImportingLibrary else { return }
        playlistAudioConsent.reset()
        let previousItems = queueItems
        queueItems.removeAll()
        HistoryStore.saveQueue(queueItems)
        registerQueueUndo(before: previousItems, actionName: "Vaciar la playlist")
        clearQueueFocus()
    }

    func removeRecent(_ item: RecentMediaItem) {
        guard !libraryNeedsRecovery else { return }
        guard let removedIndex = recentItems.firstIndex(where: { $0.id == item.id }) else { return }
        let previousItems = recentItems
        let previousFocus = focusedRecentItemID
        recentItems.removeAll(where: { $0.id == item.id })
        if focusedRecentItemID == item.id {
            let replacementIndex = min(removedIndex, max(recentItems.count - 1, 0))
            focusedRecentItemID =
                recentItems.indices.contains(replacementIndex) ? recentItems[replacementIndex].id : nil
        }
        saveEditedRecents()
        registerRecentUndo(before: previousItems, focus: previousFocus, actionName: "Quitar de Recientes")
    }

    func clearRecent() {
        guard !libraryNeedsRecovery else { return }
        let previousItems = recentItems
        let previousFocus = focusedRecentItemID
        recentItems.removeAll()
        focusedRecentItemID = nil
        saveEditedRecents()
        registerRecentUndo(before: previousItems, focus: previousFocus, actionName: "Borrar historial")
    }

    var sessionEpisode: EpisodePresentation.SessionTitle? {
        guard let url = selectedURL, unavailableSessionItem == nil else { return nil }
        return EpisodePresentation.sessionTitle(for: url, in: queueItems)
    }

    var unavailableSessionItem: QueueMediaItem? {
        guard let url = selectedURL, probeInfo == nil, !isAnalyzing, unavailableLibraryPaths.contains(url.path)
        else { return nil }
        return queueItems.first { $0.path == url.path }
    }

    func reanalyzeSelection(_ url: URL) {
        guard url == selectedURL, !libraryNeedsRecovery, probeInfo == nil, !isAnalyzing,
            !unavailableLibraryPaths.contains(url.path) || libraryFileExists(url)
        else { return }
        loadVideo(url, autoStart: false)
    }

    private func libraryFileExists(_ url: URL, offerToLocate: Bool = true) -> Bool {
        guard HistoryStore.isAvailable(url) else {
            unavailableLibraryPaths.insert(url.path)
            if offerToLocate {
                let alert = NSAlert()
                alert.messageText = L10n.text("Archivo no disponible")
                alert.informativeText = L10n.format(
                    "No se puede abrir %@. Conecta el disco o localiza el archivo. Se conservan su lugar en la biblioteca y el progreso guardado.",
                    url.lastPathComponent)
                alert.addButton(withTitle: L10n.text("Cancelar"))
                alert.addButton(withTitle: L10n.text("Localizar archivo…"))
                if alert.runModal() == .alertSecondButtonReturn { locateLibraryFile(url) }
            }
            return false
        }
        unavailableLibraryPaths.remove(url.path)
        return true
    }

    func locateLibraryFile(_ oldURL: URL) {
        guard !libraryNeedsRecovery else { return }
        guard !(selectedURL?.path == oldURL.path && (isPreparing || isStreaming)) else {
            let alert = NSAlert()
            alert.messageText = L10n.text("Detén esta película antes de localizar su archivo")
            alert.runModal()
            return
        }
        let panel = NSOpenPanel()
        panel.title = L10n.text("Localizar archivo…")
        panel.message = L10n.text(
            "Elige la misma película. Se conservarán el orden y el progreso; no empezará a reproducirse.")
        panel.prompt = L10n.text("Localizar")
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = MediaFileTypes.contentTypes
        guard panel.runModal() == .OK, let newURL = panel.url,
            MediaFileTypes.accepts(newURL),
            HistoryStore.isAvailable(newURL),
            !(selectedURL?.path == oldURL.path && (isPreparing || isStreaming))
        else { return }
        guard let relocated = HistoryStore.relocating(from: oldURL, to: newURL, recent: recentItems, queue: queueItems)
        else {
            let alert = NSAlert()
            alert.messageText = L10n.text("No se ha cambiado la biblioteca")
            alert.informativeText = L10n.text(
                "El destino ya está en la biblioteca o la entrada original ha cambiado. No se ha combinado ni eliminado ninguna entrada."
            )
            alert.runModal()
            return
        }
        // Relinking changes entry identity; an older Undo must not resurrect the obsolete path.
        if oldURL.path != newURL.path { libraryUndoManager?.removeAllActions(withTarget: self) }
        recentItems = relocated.recent
        queueItems = relocated.queue
        if focusedQueueItemID == oldURL.path { focusedQueueRow = .item(newURL.path) }
        if focusedRecentItemID == oldURL.path { focusedRecentItemID = newURL.path }
        unavailableLibraryPaths.remove(oldURL.path)
        unavailableLibraryPaths.remove(newURL.path)
        HistoryStore.saveRecent(recentItems)
        HistoryStore.saveQueue(queueItems)
        if selectedURL?.path == oldURL.path {
            // Re-probe the explicit replacement without saving the old path back into history.
            selectedURL = newURL
            loadVideo(newURL, autoStart: false)
        }
    }

    private func reportOCRProgress(
        completed: Int,
        total: Int,
        sessionID: UUID,
        baseProgress: Double,
        span: Double
    ) {
        guard activeSessionID == sessionID, total > 0 else { return }
        let boundedCompleted = min(max(completed, 0), total)
        let fraction = Double(boundedCompleted) / Double(total)
        preparationProgress = baseProgress + (span * fraction)
        status = L10n.format(
            "Leyendo subtítulos gráficos… %lld/%lld", Int64(boundedCompleted), Int64(total))
        detail =
            boundedCompleted == total
            ? "OCR local terminado. Creando la pista WebVTT seleccionable."
            : "Apple Vision está reconociendo la pista gráfica localmente."
    }

    private func prepareStreamSession(
        requestedTime: Double,
        duration: Double,
        status preparationStatus: String,
        detail preparationDetail: String
    ) -> (id: UUID, startTime: Double, destinationID: String?) {
        cleanupRuntime(preservingRequest: true)
        resetStreamSessionMetrics()

        let sessionID = UUID()
        activeSessionID = sessionID
        playbackPower.begin()
        transitionPower.end()
        let startTime = min(max(requestedTime, 0), max(duration - 0.5, 0))
        recoveryMoviePosition = startTime
        currentTime = startTime
        isPreparing = true
        isStreaming = false
        isPlaying = false
        hasError = false
        preparationProgress = 0
        status = L10n.text(preparationStatus)
        detail = L10n.text(preparationDetail)
        // A discovery result may change the picker while preparing the movie.
        // That is not a request to send it to the newly discovered receiver.
        return (sessionID, startTime, airPlay.selectedDeviceID)
    }

    private func beginDirectHDRSubtitleStreaming(url: URL, info: MediaProbe, requestedTime: Double) {
        // Capture ownership before suspending. A new selection may start its own
        // analysis while this session waits for the old ffprobe process to exit.
        let cancelledDemand = mediaAnalysisTasks.cancelDemand()
        let session = prepareStreamSession(
            requestedTime: requestedTime,
            duration: info.duration,
            status: "Preparando HDR con subtítulos…",
            detail: "Creando un MP4 de inicio rápido con el vídeo intacto y la pista de texto elegida."
        )
        let sessionID = session.id
        let startTime = session.startTime

        let audio = selectedAudio
        let subtitle = selectedSubtitle
        let outputMode = audioOutputMode
        let chosenAudioDelay = audioDelay
        let chosenSubtitleDelay = subtitleDelay

        streamTask = Task { [weak self] in
            guard let self else { return }
            var sessionDirectory: AirCillerStorage.SessionDirectory?
            var sessionServer: LocalHTTPServer?
            var sessionProcess: Process?
            do {
                await cancelledDemand?.value
                let folder = try self.createSessionDirectory(for: sessionID)
                sessionDirectory = folder
                let directory = folder.url

                var preparedSubtitle = subtitle
                if let subtitle, subtitle.usesBitmapOCR {
                    self.status = "Leyendo subtítulos gráficos…"
                    self.detail =
                        "Apple Vision reconoce la pista gráfica localmente. La película y el vídeo HDR permanecen intactos."
                    self.preparationProgress = 0.04
                    preparedSubtitle = try await SubtitleService.materializeDirectTrack(
                        subtitle,
                        videoURL: url,
                        videoDuration: info.duration,
                        outputDirectory: directory,
                        ocrProgress: { [weak self] completed, total in
                            Task { @MainActor [weak self] in
                                self?.reportOCRProgress(
                                    completed: completed,
                                    total: total,
                                    sessionID: sessionID,
                                    baseProgress: 0.04,
                                    span: 0.06
                                )
                            }
                        }
                    )
                    try Task.checkCancellation()
                    guard self.activeSessionID == sessionID else { throw CancellationError() }
                }

                let outputURL = directory.appendingPathComponent("movie.mp4")
                #if AIRCILLER_PLAYBACK_CHECKS
                    let cache: PreparedMediaCache? = self.playbackCheckPreparedMediaCache
                #else
                    let cache: PreparedMediaCache? = AirCillerStorage.preparedMediaCache
                    try? await cache?.setLimitBytes(AirCillerStorage.preparedMediaCacheLimitBytes)
                #endif
                try self.requireCurrentStreamSession(sessionID)
                let cacheKey = try? Self.directCacheKey(
                    input: url, probe: info, audio: audio, outputMode: outputMode,
                    audioDelay: chosenAudioDelay, originalSubtitle: subtitle,
                    preparedSubtitle: preparedSubtitle, subtitleDelay: chosenSubtitleDelay)
                let preparation = try await DirectPreparationCache.prepare(
                    directory: directory, cache: cache, key: cacheKey,
                    build: {
                        try self.requireCurrentStreamSession(sessionID)
                        let build = try Self.makeDirectFileProcess(
                            input: url,
                            output: outputURL,
                            probe: info,
                            audio: audio,
                            outputMode: outputMode,
                            audioDelay: chosenAudioDelay,
                            subtitle: preparedSubtitle,
                            subtitleDelay: chosenSubtitleDelay
                        )
                        let process = build.process
                        sessionProcess = process
                        self.ffmpegProcess = process
                        self.ffmpegLog = build.log
                        try process.run()
                        build.didStart()
                        let exitTask = Task {
                            try await CancellableProcess(process).waitForExit()
                        }
                        try await self.waitForVODCompletion(
                            build,
                            exitTask: exitTask,
                            expectedDuration: info.duration,
                            sessionID: sessionID
                        )
                        build.closePipes()
                        try self.requireCurrentStreamSession(sessionID)
                        if self.activeSessionID == sessionID {
                            self.ffmpegProcess = nil
                            self.ffmpegLog = nil
                        }

                        self.status = "Ajustando la cabecera HDR…"
                        self.detail =
                            "Conservando Dolby Vision/HDR y colocando la duración y el índice al principio del MP4."
                        self.preparationProgress = 0.93
                        let isHDR10CompatibleDolbyVision =
                            info.dolbyVisionProfile == 8 && info.dolbyVisionCompatibilityID == 1
                        if info.colorTransfer?.lowercased() == "smpte2084"
                            && (!info.isDolbyVision || isHDR10CompatibleDolbyVision)
                        {
                            try HDRConfigurationInjector.injectStaticMetadataIntoDirectFile(
                                outputURL, allowHDR10Boxes: !info.isDolbyVision)
                        }
                    },
                    validate: {
                        try self.requireCurrentStreamSession(sessionID)
                        self.status = "Comprobando HDR y subtítulos…"
                        self.detail = "Verificando duración, vídeo, audio y pista de texto dentro del MP4."
                        self.preparationProgress = 0.96
                        let prepared = try await MediaProbeService.probe(url: outputURL)
                        try self.requireCurrentStreamSession(sessionID)
                        if info.isDolbyVision, !prepared.isDolbyVision {
                            throw AirCillerError.invalidVODPackage(
                                "El MP4 preparado no conserva los metadatos Dolby Vision."
                            )
                        }
                        if !info.isDolbyVision, info.isHDR, !prepared.isHDR {
                            throw AirCillerError.invalidVODPackage(
                                "El MP4 preparado no conserva los metadatos HDR."
                            )
                        }
                        guard abs(prepared.duration - info.duration) <= max(15, info.duration * 0.002) else {
                            throw AirCillerError.invalidVODPackage(
                                L10n.format(
                                    "El MP4 preparado dura %@, no %@.",
                                    TimeFormatting.duration(prepared.duration),
                                    TimeFormatting.duration(info.duration))
                            )
                        }
                        if audio != nil, prepared.audioTracks.isEmpty {
                            throw AirCillerError.invalidVODPackage(
                                "El MP4 preparado no contiene la pista de audio elegida.")
                        }
                        if subtitle != nil, prepared.subtitleTracks.isEmpty {
                            throw AirCillerError.invalidVODPackage(
                                "El MP4 preparado no contiene la pista de subtítulos seleccionada.")
                        }
                        return prepared
                    })
                try self.requireCurrentStreamSession(sessionID)
                let prepared = preparation.probe
                #if AIRCILLER_PLAYBACK_CHECKS
                    self.playbackCheckDirectCacheHit = preparation.usedCache
                #endif
                self.packagedDemandProfile = try StreamDemandAnalyzer.directFileProfile(
                    fileURL: outputURL,
                    duration: prepared.duration,
                    peakRatio: self.streamDemandProfile?.variabilityRatio
                )

                let localServer = self.makeLocalServer(
                    rootDirectory: directory,
                    sessionID: sessionID
                )
                sessionServer = localServer
                self.server = localServer
                let baseURL = try await localServer.start()
                let playbackURL = baseURL.appendingPathComponent("movie.mp4")
                try Task.checkCancellation()
                guard self.activeSessionID == sessionID else { throw CancellationError() }

                let item = try await DirectPlayerPreflight.item(
                    file: outputURL, servedAt: playbackURL, duration: prepared.duration,
                    tolerance: max(2.5, info.duration * 0.002), hasSubtitle: subtitle != nil
                ) {
                    try self.requireCurrentStreamSession(sessionID)
                }
                try self.requireCurrentStreamSession(sessionID)
                // Admit only after the existing HTTP/AVPlayer duration and
                // subtitle checks. Cache hits are immutable and never reinjected.
                if !preparation.usedCache, let cache, let cacheKey {
                    _ = try await cache.store(key: cacheKey, from: directory)
                    try self.requireCurrentStreamSession(sessionID)
                }
                self.observe(item: item)
                self.player.replaceCurrentItem(with: item)
                let playableStartTime = min(startTime, max(0, prepared.duration - 0.5))
                self.currentTime = playableStartTime
                if playableStartTime > 0.05 { await self.seekPlayer(to: playableStartTime) }
                try self.requireCurrentStreamSession(sessionID)
                self.player.pause()

                self.preparedPlaybackInformation = PreparedPlaybackInformation(
                    route: .directMP4, audio: audio, outputMode: outputMode, subtitle: subtitle)
                self.status = L10n.format(
                    "Conectando con %@…", self.airPlay.destinationName)
                self.detail = "Enviando HDR y la pista de subtítulos integrada por AirPlay 2."
                try await self.airPlay.startPlayback(
                    on: session.destinationID,
                    url: playbackURL,
                    position: playableStartTime,
                    duration: prepared.duration,
                    title: self.selectedURL?.deletingPathExtension().lastPathComponent
                )
                try self.requireCurrentStreamSession(sessionID)
                self.status = L10n.format("Conectando con %@…", self.airPlay.destinationName)
                self.detail = "Comprobando el acceso al vídeo."
                try await self.waitForMediaAccess(sessionID: sessionID)
                try self.requireCurrentStreamSession(sessionID)
                self.authorizationRetryPolicy.reset()

                self.duration = prepared.duration
                self.isPreparing = false
                self.isStreaming = true
                self.isPlaying = true
                self.preparationProgress = 1
                self.status = L10n.format(
                    "Reproduciendo en %@", self.airPlay.destinationName)
                self.detail = L10n.format(
                    "HDR/Dolby Vision · %@ · vídeo intacto · subtítulos integrados.",
                    TimeFormatting.duration(prepared.duration))
            } catch is CancellationError {
                Self.cleanupLocalResources(process: sessionProcess, server: sessionServer, directory: sessionDirectory)
            } catch {
                if self.activeSessionID == sessionID {
                    self.cleanupRuntime()
                } else {
                    Self.cleanupLocalResources(
                        process: sessionProcess, server: sessionServer, directory: sessionDirectory)
                    return
                }
                self.handleStartFailure(error, title: "No se pudo iniciar HDR con subtítulos", retryAt: startTime)
            }
        }
    }

    /// Asset loads and seeks can finish after Stop or a replacement movie.
    /// Revalidate ownership before touching the shared player or its observers.
    private func requireCurrentStreamSession(_ sessionID: UUID) throws {
        try Task.checkCancellation()
        guard activeSessionID == sessionID else { throw CancellationError() }
    }

    private func createSessionDirectory(for sessionID: UUID) throws -> AirCillerStorage.SessionDirectory {
        try requireCurrentStreamSession(sessionID)
        let directory = try AirCillerStorage.SessionDirectory()
        temporaryDirectory = directory
        return directory
    }

    private func beginStreaming(url: URL, info: MediaProbe, requestedTime: Double) {
        let session = prepareStreamSession(
            requestedTime: requestedTime,
            duration: info.duration,
            status: "Preparando la película completa…",
            detail: "El vídeo se conserva sin recodificar."
        )
        let sessionID = session.id
        let startTime = session.startTime
        // Segment sizes provide the final HLS demand profile. Do not compete
        // with remuxing by scanning every source packet at the same time.
        mediaAnalysisTasks.cancelDemand()
        startupTrace = PlaybackStartupTrace(sessionID: sessionID)

        let audio = selectedAudio
        let subtitle = selectedSubtitle
        let outputMode = audioOutputMode
        let chosenAudioDelay = audioDelay
        let chosenSubtitleDelay = subtitleDelay
        let usesDirectHDRRendition = info.isHDR
        #if AIRCILLER_UI_CHECKS
            if let captureHLSRequestForChecks {
                captureHLSRequestForChecks(startTime, audio, subtitle, outputMode)
                return
            }
        #endif

        streamTask = Task { [weak self] in
            guard let self else { return }
            var sessionDirectory: AirCillerStorage.SessionDirectory?
            var sessionServer: LocalHTTPServer?
            do {
                let folder = try self.createSessionDirectory(for: sessionID)
                sessionDirectory = folder
                let directory = folder.url

                self.preparingHLSDirectory = directory
                guard let ffmpegURL = Executables.find("ffmpeg") else { throw AirCillerError.ffmpegMissing }
                #if AIRCILLER_PLAYBACK_CHECKS
                    let cache: PreparedMediaCache? = self.playbackCheckPreparedMediaCache
                #else
                    let cache: PreparedMediaCache? = AirCillerStorage.preparedMediaCache
                    _ = try? await cache?.setLimitBytes(AirCillerStorage.preparedMediaCacheLimitBytes)
                #endif
                let prepared = try await HLSPreparationService.prepare(
                    input: url, probe: info, audio: audio, outputMode: outputMode,
                    audioDelay: chosenAudioDelay, subtitle: subtitle, subtitleDelay: chosenSubtitleDelay,
                    outputDirectory: directory, ffmpegURL: ffmpegURL, cache: cache,
                    observer: { [weak self] event in
                        self?.handleHLSPreparation(event, sessionID: sessionID, expectedDuration: info.duration)
                    }
                )
                try Task.checkCancellation()
                guard self.activeSessionID == sessionID else { throw CancellationError() }
                self.preparingHLSDirectory = nil
                let packagedDuration = prepared.duration
                self.packagedDemandProfile = prepared.demandProfile

                self.beginStartupStage(.localServer, sessionID: sessionID)
                let localServer = self.makeLocalServer(
                    rootDirectory: directory,
                    sessionID: sessionID
                )
                sessionServer = localServer
                self.server = localServer
                let baseURL = try await localServer.start()
                self.endStartupStage(.localServer, sessionID: sessionID)
                self.beginStartupStage(.localAsset, sessionID: sessionID)
                try Task.checkCancellation()
                guard self.activeSessionID == sessionID else { throw CancellationError() }

                let playbackFile = usesDirectHDRRendition ? "video.m3u8" : "master.m3u8"
                let playbackURL = baseURL.appendingPathComponent(playbackFile)
                let item = AVPlayerItem(url: playbackURL)
                item.preferredForwardBufferDuration = 12
                let isPlayable = try await item.asset.load(.isPlayable)
                try Task.checkCancellation()
                guard self.activeSessionID == sessionID else { throw CancellationError() }
                guard isPlayable else {
                    throw AirCillerError.invalidVODPackage("AVPlayer no reconoce el paquete como reproducible.")
                }
                let playerDuration = try await item.asset.load(.duration).seconds
                try Task.checkCancellation()
                guard self.activeSessionID == sessionID else { throw CancellationError() }
                guard playerDuration.isFinite, playerDuration > 0 else {
                    throw AirCillerError.invalidVODPackage("AVPlayer no ha recibido una duración final válida.")
                }
                guard abs(playerDuration - packagedDuration) <= max(2.5, info.duration * 0.002) else {
                    throw AirCillerError.invalidVODPackage(
                        L10n.format(
                            "AVPlayer recibe %@, no la duración completa del archivo.",
                            TimeFormatting.duration(playerDuration))
                    )
                }
                if subtitle != nil {
                    guard let group = try await item.asset.loadMediaSelectionGroup(for: .legible),
                        let option = group.options.first
                    else {
                        throw AirCillerError.invalidVODPackage(
                            "AVPlayer no encuentra la pista de subtítulos WebVTT preparada."
                        )
                    }
                    try Task.checkCancellation()
                    guard self.activeSessionID == sessionID else { throw CancellationError() }
                    item.select(option, in: group)
                }
                self.observe(item: item)
                self.player.replaceCurrentItem(with: item)
                let timelineInfo = try HLSAudioTimelineInfo.load(directory: directory)
                self.activeMovieTimeline = timelineInfo.map {
                    MoviePlaybackTimeline(
                        sourceDuration: $0.sourceDuration, presentationDuration: $0.presentationDuration,
                        videoContentOffset: $0.videoContentOffset)
                }
                let playableStartTime = min(
                    self.presentationPosition(forMovie: startTime), max(0, packagedDuration - 0.5))
                self.currentTime = playableStartTime
                if playableStartTime > 0.05 {
                    await self.seekPlayer(to: playableStartTime)
                }
                try Task.checkCancellation()
                guard self.activeSessionID == sessionID else { throw CancellationError() }
                self.player.pause()

                self.endStartupStage(.localAsset, sessionID: sessionID)
                self.preparedPlaybackInformation = PreparedPlaybackInformation(
                    route: .hls, audio: audio, outputMode: outputMode, subtitle: subtitle)
                self.beginStartupStage(.airPlay, sessionID: sessionID)
                self.status = L10n.format(
                    "Conectando con %@…", self.airPlay.destinationName)
                self.detail = "Enviando la orden directamente por AirPlay y esperando confirmación real de duración."
                try await self.airPlay.startPlayback(
                    on: session.destinationID,
                    url: playbackURL,
                    position: playableStartTime,
                    duration: packagedDuration,
                    title: self.selectedURL?.deletingPathExtension().lastPathComponent
                )
                self.endStartupStage(.airPlay, sessionID: sessionID)
                try Task.checkCancellation()
                guard self.activeSessionID == sessionID else { throw CancellationError() }
                self.beginStartupStage(.receiverRequest, sessionID: sessionID)
                self.status = L10n.format("Conectando con %@…", self.airPlay.destinationName)
                self.detail = "Comprobando el acceso al vídeo."
                try await self.waitForMediaAccess(sessionID: sessionID)
                self.endStartupStage(.receiverRequest, sessionID: sessionID)
                self.startupTrace?.finish(.receiverMediaRequest, sessionID: sessionID)
                self.authorizationRetryPolicy.reset()

                self.duration = packagedDuration
                self.isPreparing = false
                self.isStreaming = true
                self.isPlaying = true
                self.preparationProgress = 1
                self.status = L10n.format(
                    "Reproduciendo en %@", self.airPlay.destinationName)
                self.detail =
                    outputMode == .losslessFLAC
                    ? L10n.format(
                        "VOD completo · %@ · vídeo intacto · audio convertido a FLAC sin pérdida.",
                        TimeFormatting.duration(packagedDuration))
                    : usesDirectHDRRendition
                        ? (subtitle == nil
                            ? L10n.format(
                                "HDR/Dolby Vision · %@ · vídeo y audio intactos.",
                                TimeFormatting.duration(packagedDuration))
                            : L10n.format(
                                "HDR/Dolby Vision · %@ · vídeo y audio intactos · subtítulos WebVTT.",
                                TimeFormatting.duration(packagedDuration)))
                        : L10n.format(
                            "VOD completo · %@ · control AirPlay directo.",
                            TimeFormatting.duration(packagedDuration))
            } catch is CancellationError {
                self.startupTrace?.finish(.cancelled, sessionID: sessionID)
                if self.preparingHLSDirectory == sessionDirectory?.url { self.preparingHLSDirectory = nil }
                Self.cleanupLocalResources(
                    process: nil,
                    server: sessionServer,
                    directory: sessionDirectory
                )
                return
            } catch {
                self.startupTrace?.finish(.failed, sessionID: sessionID)
                if self.preparingHLSDirectory == sessionDirectory?.url { self.preparingHLSDirectory = nil }
                if self.activeSessionID == sessionID {
                    self.cleanupRuntime()
                } else {
                    Self.cleanupLocalResources(
                        process: nil,
                        server: sessionServer,
                        directory: sessionDirectory
                    )
                    return
                }
                self.handleStartFailure(error, title: "No se pudo iniciar la reproducción", retryAt: startTime)
            }
        }
    }

    private func beginStartupStage(_ stage: PlaybackStartupTrace.Stage, sessionID: UUID) {
        guard activeSessionID == sessionID else { return }
        startupSpans[stage] = startupTrace?.begin(stage, sessionID: sessionID)
    }

    private func endStartupStage(_ stage: PlaybackStartupTrace.Stage, sessionID: UUID) {
        guard activeSessionID == sessionID else { return }
        startupTrace?.end(startupSpans.removeValue(forKey: stage), sessionID: sessionID)
    }

    // FFmpeg's instantaneous speed fluctuates at startup. It cannot predict
    // subtitle work, validation or a receiver's first request.
    func reportPackagingProgress(seconds: Double, duration: Double) {
        guard preparationProgress < 0.90 else { return }
        status = "Preparando la película…"
        detail = "El vídeo se conserva sin recodificar."
        guard seconds.isFinite, seconds > 0, duration.isFinite, duration > 0 else { return }
        preparationProgress = max(preparationProgress, min(1, seconds / duration) * 0.88)
    }

    private func handleHLSPreparation(
        _ event: HLSPreparationEvent, sessionID: UUID, expectedDuration: Double
    ) {
        guard activeSessionID == sessionID else { return }
        switch event {
        case .began(let stage):
            beginStartupStage(stage, sessionID: sessionID)
            if stage == .validation {
                status = "Comprobando la película preparada…"
                detail = "Comprobando la duración y la sincronización de las pistas."
                preparationProgress = 0.96
            } else if stage == .subtitles, selectedSubtitle?.usesBitmapOCR == true {
                status = "Leyendo subtítulos gráficos…"
                detail = "Apple Vision reconoce la pista gráfica localmente y la convierte en WebVTT seleccionable."
                preparationProgress = 0.91
            }
        case .ended(let stage):
            endStartupStage(stage, sessionID: sessionID)
            if stage == .packaging {
                preparationProgress = 0.90
                if let selectedSubtitle, !selectedSubtitle.usesBitmapOCR {
                    status = "Alineando subtítulos…"
                    detail = "Ajustando los subtítulos al vídeo."
                }
            }
        case .packagingProgress(let seconds, _):
            reportPackagingProgress(seconds: seconds, duration: expectedDuration)

        case .ocrProgress(let completed, let total):
            reportOCRProgress(completed: completed, total: total, sessionID: sessionID, baseProgress: 0.91, span: 0.04)
        case .process(let build):
            ffmpegProcess = build?.process
            ffmpegLog = build?.log
        case .cacheHit:
            startupUsedCache = true
        }
    }

    private func seekPlayer(to seconds: Double) async {
        await withCheckedContinuation { continuation in
            player.seek(
                to: CMTime(seconds: seconds, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            ) { _ in
                continuation.resume()
            }
        }
    }

    private func observe(item: AVPlayerItem) {
        clearItemObservers()
        let sessionID = activeSessionID
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID, self.player.currentItem === item else { return }
                self.presentPlaybackFailure(item.error)
            }
        }
        itemEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID, self.player.currentItem === item else { return }
                self.playbackFinished()
            }
        }
        itemErrorObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemNewErrorLogEntry,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID, self.player.currentItem === item else { return }
                self.recordErrorLog(for: item)
                if let error = item.error {
                    self.presentPlaybackFailure(error)
                }
            }
        }
    }

    private func recordErrorLog(for item: AVPlayerItem) {
        guard let event = item.errorLog()?.events.last else {
            playbackLogger.error("AVPlayer notificó un error sin entrada de diagnóstico")
            return
        }
        playbackLogger.error(
            "AVPlayer status=\(event.errorStatusCode, privacy: .public) domain=\(event.errorDomain, privacy: .public) comment=\(event.errorComment ?? "-", privacy: .private) uri=\(event.uri ?? "-", privacy: .private)"
        )
    }

    private func presentPlaybackFailure(_ error: Error?) {
        playbackLogger.error("Fallo de reproducción: \(error?.localizedDescription ?? "sin motivo", privacy: .private)")
        hasError = true
        status =
            player.isExternalPlaybackActive
            ? L10n.format("No se pudo reproducir en %@", airPlay.destinationName)
            : "No se pudo reproducir la película"
        let raw = error?.localizedDescription ?? "El dispositivo no ha indicado el motivo exacto."
        if raw.localizedCaseInsensitiveContains("format") || raw.localizedCaseInsensitiveContains("codec") {
            detail = L10n.format("La pista elegida no es compatible con el dispositivo. %@", raw)
        } else if raw.localizedCaseInsensitiveContains("network") || raw.localizedCaseInsensitiveContains("server") {
            detail = L10n.format(
                "Se perdió la conexión local. Comprueba que el Mac y el receptor sigan en la misma red. %@",
                raw)
        } else {
            detail = L10n.format("Motivo comunicado por el reproductor: %@", raw)
        }
    }

    private func playbackFinished() {
        guard activeSessionID != nil else { return }
        awaitingSeekPosition = false
        currentTime = duration
        removedPlayback?.finished = true
        saveCurrentPosition(force: true)
        if let selectedURL, let index = queueItems.firstIndex(where: { $0.path == selectedURL.path }) {
            queueItems[index].watched = true
            HistoryStore.saveQueue(queueItems)
        }
        transitionPower.begin()
        cleanupRuntime()
        if let selectedURL,
            let currentIndex = queueItems.firstIndex(where: { $0.path == selectedURL.path }),
            queueItems.indices.contains(currentIndex + 1)
        {
            let next = queueItems[currentIndex + 1]
            guard libraryFileExists(next.url, offerToLocate: false) else {
                stop(resetStatus: false)
                selectUnpreparedMovie(next.url)
                if focusedQueueItemID == queueItems[currentIndex].id { focusQueueItem(next) }
                presentError(
                    title: "Archivo no disponible",
                    detail:
                        "No se ha podido abrir el siguiente archivo. Conecta el disco y reinténtalo o elige su nueva ubicación."
                )
                return
            }
            loadVideo(next.url, autoStart: true, continuingPlaylist: true)
        } else {
            transitionPower.end()
            playlistAudioConsent.reset()
            sessionAudioOutput = nil
            status = "Reproducción terminada"
            detail = "No hay otro título después en la playlist."
        }
    }

    private func playbackStoppedByReceiver() {
        playlistAudioConsent.reset()
        sessionAudioOutput = nil
        transitionPower.end()
        saveStoppedPosition()
        cleanupRuntime()
        status = L10n.format("Reproducción detenida desde %@", airPlay.destinationName)
        detail = "Puedes continuar desde la última posición guardada."
    }

    @discardableResult
    private func enqueue(
        _ urls: [URL], seasonByMovie: [String: String] = [:], from folder: FolderImport? = nil
    ) -> [QueueMediaItem] {
        guard !libraryNeedsRecovery, !urls.isEmpty else { return [] }
        var existing = queueItems
        var overlapping: [String: QueueMediaItem] = [:]
        // A file dropped with its folder is already usable. Fold it into this
        // scan's episode order without reclassifying anything from older drops.
        if let folder, !folder.directAdditions.isEmpty, folder.queueEdit == queueEdit, !seasonByMovie.isEmpty {
            existing.removeAll { item in
                guard item.seasonID == nil, folder.directAdditions.contains(item.path), seasonByMovie[item.path] != nil
                else { return false }
                overlapping[item.path] = item
                return true
            }
        }
        var knownPaths = Set(existing.map(\.path))
        var knownSeasons = Set(seasonFolders.map(\.id))
        var additions: [QueueMediaItem] = []
        var newFolders: [SeasonFolder] = []
        for url in urls where knownPaths.insert(url.path).inserted {
            let season = seasonByMovie[url.path]
            if let folder, !removalsDuringImport.isEmpty {
                if let change = removalsDuringImport[url.path], change > folder.queueEdit { continue }
                if let season, let change = removalsDuringImport[season], change > folder.queueEdit { continue }
            }
            if let season, knownSeasons.insert(season).inserted {
                newFolders.append(
                    SeasonFolder(
                        path: season, title: url.deletingLastPathComponent().lastPathComponent, isExpanded: true))
            }
            var item =
                overlapping[url.path]
                ?? QueueMediaItem(path: url.path, title: url.deletingPathExtension().lastPathComponent)
            item.seasonID = season
            additions.append(item)
        }
        guard !additions.isEmpty else { return [] }
        if !newFolders.isEmpty {
            seasonFolders.append(contentsOf: newFolders)
            HistoryStore.saveSeasons(seasonFolders)
        }
        queueItems = QueueOrdering.appending(additions, to: existing)
        if !overlapping.isEmpty { focusedQueueRow = visibleQueueRow(focusedQueueRow) }

        importedFileCount += additions.count - overlapping.count
        HistoryStore.saveQueue(queueItems)
        return additions
    }

    private func touchRecent(url: URL, duration: Double, position: Double) {
        guard !removedCurrentRecent else { return }
        if let index = recentItems.firstIndex(where: { $0.path == url.path }) {
            recentItems[index].title = url.deletingPathExtension().lastPathComponent
            recentItems[index].lastOpened = Date()
            recentItems[index].lastPosition = position
            if duration > 0 { recentItems[index].duration = duration }
        } else {
            // Browsing order stays stable on reopen. Evict by last use, with
            // the tail losing ties, before inserting even after a clock change.
            if recentItems.count >= HistoryStore.maximumRecentItems,
                let oldest = recentItems.indices.reversed().min(by: {
                    recentItems[$0].lastOpened < recentItems[$1].lastOpened
                })
            {
                recentItems.remove(at: oldest)
            }
            recentItems.insert(
                RecentMediaItem(
                    path: url.path,
                    title: url.deletingPathExtension().lastPathComponent,
                    lastOpened: Date(),
                    lastPosition: position,
                    duration: duration
                ),
                at: 0
            )
        }
        if let focusedRecentItemID, !recentItems.contains(where: { $0.id == focusedRecentItemID }) {
            self.focusedRecentItemID = nil
        }
        HistoryStore.saveRecent(recentItems)
    }

    private var recentPosition: Double {
        LibraryProgress.restartsAtBeginning(moviePosition, duration: movieDuration) ? 0 : moviePosition
    }

    private func saveStoppedPosition() {
        if awaitingSeekPosition { currentTime = presentationPosition(forMovie: bookmarkPosition) }
        saveCurrentPosition(force: true)
    }

    private func interruptPlayback() {
        // The slider can be ahead of the receiver. Save before cleanup drops
        // the confirmed position and converts the clock back to movie time.
        if isStreaming, let recoveryMoviePosition {
            currentTime = presentationPosition(forMovie: recoveryMoviePosition)
            saveCurrentPosition(force: true)
        }
        cleanupRuntime()
    }

    private func saveCurrentPosition(force: Bool) {
        guard let selectedURL, duration > 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !force, awaitingSeekPosition || now - lastHistorySave < 5 { return }
        lastHistorySave = now
        rememberRemovedPlayback()
        let position = moviePosition
        let originalDuration = movieDuration
        let storedPosition = recentPosition
        if let index = queueItems.firstIndex(where: { $0.path == selectedURL.path }) {
            queueItems[index].lastPosition = position
            queueItems[index].duration = originalDuration
            HistoryStore.saveQueue(queueItems)
        }
        if let index = recentItems.firstIndex(where: { $0.path == selectedURL.path }) {
            recentItems[index].lastPosition = storedPosition
            recentItems[index].duration = originalDuration
            recentItems[index].lastOpened = Date()
        } else {
            touchRecent(url: selectedURL, duration: originalDuration, position: storedPosition)
            return
        }
        HistoryStore.saveRecent(recentItems)
    }

    private func presentError(title: String, detail: String) {
        transitionPower.end()
        hasError = true
        status = title
        self.detail = detail
    }

    private func handleStartFailure(_ error: Error, title: String, retryAt: Double) {
        switch error {
        case DirectAirPlayError.authorizationRequired:
            requestAuthorizationRenewal(retryAt: retryAt)
        case DirectAirPlayError.destinationChanged:
            presentError(
                title: error.localizedDescription,
                detail: "Elige dónde quieres ver el vídeo y vuelve a pulsar Reproducir.")
        default:
            presentError(title: title, detail: error.localizedDescription)
        }
    }

    private func requestAuthorizationRenewal(retryAt: Double) {
        guard authorizationRetryPolicy.beginRenewal() else {
            presentError(
                title: L10n.format("No se pudo autorizar en %@", airPlay.destinationName),
                detail: "No se pedirán más códigos. Comprueba el receptor y pulsa Reproducir para intentarlo de nuevo."
            )
            return
        }
        cancelAuthorizationPreflight()
        pendingStartTime = retryAt
        isPreparing = false
        isStreaming = false
        isPlaying = false
        preparationProgress = 0
        hasError = false
        status = L10n.format("Autorizar AirCiller en %@", airPlay.destinationName)
        detail = "Si aparece un código en el receptor, introdúcelo aquí para continuar."
        authorizationRenewalSessionID = remoteControlSessionID
        airPlay.beginPairing(resumePlayback: true)
    }

    private func cancelAuthorizationPreflight() {
        authorizationPreflight.cancel()
    }

    private func resetStreamSessionMetrics() {
        startupTrace = nil
        startupSpans.removeAll()
        startupUsedCache = false
        packagedDemandProfile = nil
        streamTelemetry = .empty
        rebufferEvents = 0
        lastRebufferEvent = -TimeInterval.infinity
    }

    func localReadFailed(_ reason: String, sessionID: UUID) {
        guard activeSessionID == sessionID else { return }
        playbackLogger.error("El servidor local dejó de leer la película: \(reason, privacy: .private)")
        interruptPlayback()
        presentError(
            title: "La transmisión local se ha detenido",
            detail:
                "No se pudo leer el vídeo preparado. Pulsa Reproducir para reintentarlo desde la última posición confirmada."
        )
    }

    private func makeLocalServer(rootDirectory: URL, sessionID: UUID) -> LocalHTTPServer {
        LocalHTTPServer(
            rootDirectory: rootDirectory,
            telemetryClientAddress: airPlay.selectedDevice?.address,
            deliveryFailureHandler: { [weak self] technicalReason in
                Task { @MainActor [weak self] in
                    self?.localReadFailed(technicalReason, sessionID: sessionID)
                }
            },
            telemetryHandler: { [weak self] telemetry in
                Task { @MainActor [weak self] in
                    guard let self, self.activeSessionID == sessionID else { return }
                    self.streamTelemetry = telemetry
                }
            }
        )
    }

    private func waitForMediaAccess(sessionID: UUID) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(20))
        while activeSessionID == sessionID {
            if streamTelemetry.hasConfirmedMediaRequest {
                return
            }
            if clock.now >= deadline {
                airPlay.stop(silently: true)
                throw AirCillerError.noMediaRequest
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw CancellationError()
    }

    private func cleanupRuntime(preservingRequest: Bool = false) {
        movieFileIssue = nil
        trackChangeIssue = nil
        if !preservingRequest { playbackRequest = nil }
        if pendingTrackEdit != nil { showConversionAlert = false }
        awaitingSeekPosition = false
        recoveryMoviePosition = nil
        preparedPlaybackInformation = nil
        if let activeMovieTimeline {
            currentTime = activeMovieTimeline.sourcePosition(forPresentation: currentTime)
            duration = activeMovieTimeline.sourceDuration
            self.activeMovieTimeline = nil
        }
        if let activeSessionID { startupTrace?.finish(.cancelled, sessionID: activeSessionID) }
        activeSessionID = nil
        streamTask?.cancel()
        streamTask = nil
        // A terminal receiver event can arrive before startup returns. Detach
        // the paused player before shutting down its server and removing files.
        clearItemObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
        airPlay.stop(silently: true)
        playbackPower.end()
        isPreparing = false
        isStreaming = false
        isPlaying = false
        if let process = ffmpegProcess {
            CancellableProcess(process).terminate()
        }
        ffmpegProcess = nil
        ffmpegLog = nil
        server?.stop()
        server = nil
        if let directory = temporaryDirectory?.url, directory != preparingHLSDirectory {
            try? FileManager.default.removeItem(at: directory)
        }
        preparingHLSDirectory = nil
        temporaryDirectory = nil
        preparationProgress = 0
        nowPlaying.clear()
    }

    private func clearItemObservers() {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        if let itemEndObserver { NotificationCenter.default.removeObserver(itemEndObserver) }
        if let itemErrorObserver { NotificationCenter.default.removeObserver(itemErrorObserver) }
        itemEndObserver = nil
        itemErrorObserver = nil
    }

    nonisolated private static func cleanupLocalResources(
        process: Process?,
        server: LocalHTTPServer?,
        directory: AirCillerStorage.SessionDirectory?
    ) {
        if let process { CancellableProcess(process).terminate() }
        server?.stop()
        if let directory { try? FileManager.default.removeItem(at: directory.url) }
    }

    private func waitForVODCompletion(
        _ build: VODBuildProcess,
        exitTask: Task<Int32, Error>,
        expectedDuration: Double,
        sessionID: UUID
    ) async throws {
        defer { exitTask.cancel() }
        while build.process.isRunning {
            try Task.checkCancellation()
            guard activeSessionID == sessionID else { throw CancellationError() }
            reportPackagingProgress(seconds: build.progress.seconds, duration: expectedDuration)

            try await Task.sleep(for: .milliseconds(200))
        }

        let status = try await exitTask.value
        guard status == 0 else {
            throw AirCillerError.ffmpegStopped(build.log.snapshot)
        }
        preparationProgress = 0.90
    }

    nonisolated private static func directCacheKey(
        input: URL, probe: MediaProbe, audio: AudioTrack?, outputMode: AudioOutputMode,
        audioDelay: Double, originalSubtitle: SubtitleTrack?, preparedSubtitle: SubtitleTrack?, subtitleDelay: Double
    ) throws -> PreparedMediaCache.Key {
        guard let engine = Executables.find("ffmpeg") else { throw AirCillerError.ffmpegMissing }
        var dependencies: [URL] = []
        if let path = originalSubtitle?.externalPath {
            let source = URL(fileURLWithPath: path)
            dependencies.append(source)
            if originalSubtitle?.codec.lowercased() == "dvd_subtitle" {
                dependencies.append(try ExternalVobSub(url: source).bitmapURL)
            }
        }
        var arguments = DirectFileCommandBuilder.arguments(
            input: input, output: URL(fileURLWithPath: "/movie.mp4"), probe: probe,
            audio: audio, outputMode: outputMode, audioDelay: audioDelay,
            subtitle: preparedSubtitle, subtitleDelay: subtitleDelay)
        var recognizedText: Data?
        if originalSubtitle?.usesBitmapOCR == true, let path = preparedSubtitle?.externalPath {
            recognizedText = try Data(contentsOf: URL(fileURLWithPath: path))
            arguments = arguments.map { $0 == path ? "<recognized-subtitle>" : $0 }
        }
        return try PreparedMediaCache.makeDirectKey(
            source: input, engineURL: engine, arguments: arguments,
            subtitleInputs: dependencies, recognizedText: recognizedText)
    }

    nonisolated private static func makeDirectFileProcess(
        input: URL,
        output: URL,
        probe: MediaProbe,
        audio: AudioTrack?,
        outputMode: AudioOutputMode,
        audioDelay: Double,
        subtitle: SubtitleTrack?,
        subtitleDelay: Double
    ) throws -> VODBuildProcess {
        guard let ffmpegURL = Executables.find("ffmpeg") else {
            throw AirCillerError.ffmpegMissing
        }
        let process = Process()
        process.executableURL = ffmpegURL
        process.arguments = DirectFileCommandBuilder.arguments(
            input: input,
            output: output,
            probe: probe,
            audio: audio,
            outputMode: outputMode,
            audioDelay: audioDelay,
            subtitle: subtitle,
            subtitleDelay: subtitleDelay
        )

        let errorPipe = Pipe()
        let log = ProcessLogBuffer()
        errorPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            log.append(text)
        }
        process.standardError = errorPipe
        let progressPipe = Pipe()
        let progress = ProcessProgressBuffer()
        progressPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            progress.append(text)
        }
        process.standardOutput = progressPipe
        return VODBuildProcess(
            process: process,
            log: log,
            progress: progress,
            errorPipe: errorPipe,
            progressPipe: progressPipe
        )
    }

    nonisolated private static func storagePreflightError(
        fileSize: Int64?,
        sizeMultiplier: Double
    ) -> String? {
        guard let fileSize, fileSize > 0,
            let values = try? FileManager.default.attributesOfFileSystem(
                forPath: FileManager.default.temporaryDirectory.path
            ),
            let free = (values[.systemFreeSize] as? NSNumber)?.int64Value
        else {
            return nil
        }
        let required = max(fileSize + 768_000_000, Int64(Double(fileSize) * sizeMultiplier))
        guard free < required else { return nil }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return L10n.format(
            "Para conservar el vídeo sin recodificar hacen falta aproximadamente %@ libres; ahora hay %@. AirCiller no borrará ni reducirá nada silenciosamente.",
            formatter.string(fromByteCount: required),
            formatter.string(fromByteCount: free))
    }

    nonisolated private static func cleanupStaleBuffers() {
        try? AirCillerStorage.clearPreparedMedia()
        _ = try? AirCillerStorage.pruneSubtitleCache()
    }
}
