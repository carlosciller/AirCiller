import AppKit
import CryptoKit
import Foundation

/// Run only as an isolated check bundle with a fresh, UUID-suffixed preferences domain.
@main
struct LibraryCoordinatorSmokeTest {
    @MainActor
    static func main() async throws {
        let prefix = "local.airciller.LibraryCoordinatorCheck."
        guard let domain = Bundle.main.bundleIdentifier, domain.hasPrefix(prefix),
            UUID(uuidString: String(domain.dropFirst(prefix.count))) != nil,
            CommandLine.arguments.contains("--skip-device-scan"),
            !CommandLine.arguments.contains("--autostart"),
            !CommandLine.arguments.contains("--airplay-test")
        else { throw Failure(message: "Requires a fresh isolated bundle and --skip-device-scan") }
        let defaults = UserDefaults.standard
        guard defaults.persistentDomain(forName: domain) == nil else {
            throw Failure(message: "Refusing to overwrite an existing preferences domain")
        }
        defer { defaults.removePersistentDomain(forName: domain) }
        if CommandLine.arguments.contains("--startup-cancellation-only") {
            try await DirectStartupCancellationCheck.run()
            return
        }
        if CommandLine.arguments.contains("--authorization-reset-only") {
            try await AuthorizationResetCheck.run()
            return
        }
        if CommandLine.arguments.contains("--remote-settings-only") {
            try checkUnchangedRemoteSettings()
            return
        }
        if CommandLine.arguments.contains("--interrupted-seek-only") {
            try checkInterruptedSeek()
            return
        }
        if CommandLine.arguments.contains("--library-recovery-only") {
            try verifyRecoveryIntegration()
            return
        }
        if CommandLine.arguments.contains("--recent-history-only") {
            RecentHistoryCoordinatorCheck.run()
            return
        }
        if CommandLine.arguments.contains("--season-continuation-only") {
            try SeasonContinuationCoordinatorCheck.run()
            return
        }
        try await verifyFolderChoices()
        if CommandLine.arguments.contains("--folder-choices-only") { return }
        try checkInterruptedSeek()
        try checkReceiverPresentation()
        try await checkDiscoveryStart()
        try await AuthorizationResetCheck.run()
        try SubtitlePreferenceCoordinatorCheck.run()
        try await DirectStartupCancellationCheck.run()
        try SeasonContinuationCoordinatorCheck.run()
        RecentHistoryCoordinatorCheck.run()
        ChapterSkipCoordinatorCheck.run()
        PreparedPlaybackInformationCheck.run()
        try EpisodePresentationCheck.run()
        try checkUnchangedRemoteSettings()
        let queue = ["a", "b", "c"].map {
            QueueMediaItem(path: "/synthetic-library/\($0).mkv", title: $0)
        }
        let recent = queue.enumerated().map { index, item in
            RecentMediaItem(
                path: item.path, title: item.title, lastOpened: Date(timeIntervalSince1970: 100),
                lastPosition: Double(index + 1) * 10, duration: 900)
        }
        HistoryStore.saveQueue(queue)
        HistoryStore.saveRecent(recent)
        let coordinator = StreamCoordinator()
        let remote = RemotePlaybackControl(coordinator: coordinator, installationKey: Data(repeating: 7, count: 32))
        let gatewayInstallation = UUID()
        let gatewayKey = Data(repeating: 9, count: 32)
        let gateway = try RemoteCommandGateway(
            coordinator: coordinator, installationID: gatewayInstallation,
            key: gatewayKey)
        let gatewayCipher = try RemoteCommandCipher(key: gatewayKey, installationID: gatewayInstallation)
        let gatewayNow = Date()
        func sealedCommand(_ command: RemoteCommand, session: UUID) throws -> Data {
            try gatewayCipher.seal(
                .init(
                    operationID: UUID(), sessionID: session,
                    expiresAt: gatewayNow.addingTimeInterval(30), command: command))
        }
        let gatewayStatus = try gateway.receive(try sealedCommand(.status, session: UUID()), now: gatewayNow)
        try require(gatewayStatus.disposition == "result", "authenticated status bootstraps session")
        let identitySession = coordinator.remoteControlSessionID
        do {
            _ = try gateway.receive(
                try sealedCommand(.stop, session: identitySession),
                expectedOperationID: UUID(), now: gatewayNow)
            throw Failure(message: "mismatched delivery reached the coordinator")
        } catch RemoteCommandGateway.Failure.deliveryIdentityMismatch {}
        try require(
            coordinator.remoteControlSessionID == identitySession,
            "delivery identity is checked before Stop rotates the real session")
        try require(
            gatewayStatus.snapshot.position == nil && gatewayStatus.snapshot.receiverObservedAt == nil,
            "missing receiver timing is not reported as observed zero")
        let gatewaySearch = try gateway.receive(
            try sealedCommand(.search(query: "a"), session: gatewayStatus.snapshot.sessionID), now: gatewayNow)
        try require(gatewaySearch.items?.count == 1, "authenticated gateway searches actual coordinator")
        let pauseEnvelope = try sealedCommand(.pause, session: gatewayStatus.snapshot.sessionID)
        let rejectedPause = try gateway.receive(pauseEnvelope, now: gatewayNow)
        let repeatedPause = try gateway.receive(pauseEnvelope, now: gatewayNow)
        try require(
            rejectedPause.disposition == "rejected" && repeatedPause.disposition == "duplicate",
            "failed authenticated operation is not executed twice")
        var tamperedEnvelope = pauseEnvelope
        tamperedEnvelope[tamperedEnvelope.startIndex] ^= 1
        do {
            _ = try gateway.receive(tamperedEnvelope, now: gatewayNow)
            throw Failure(message: "tampered gateway request accepted")
        } catch is CryptoKitError {}
        let remoteMatches = try remote.search("a")
        try require(remoteMatches.count == 1 && remoteMatches[0].title == "a", "remote searches production library")
        do {
            try remote.dispatch(
                .play(itemID: remoteMatches[0].id, fromBeginning: false),
                sessionID: remote.snapshot().sessionID)
            throw Failure(message: "remote accepted missing local media")
        } catch RemotePlaybackControl.Failure.missingItem {}
        let remoteSession = remote.snapshot().sessionID
        let savedPreferences = remote.preferences()
        try remote.dispatch(.setLanguages(audio: "jpn", subtitles: "spa", persistent: false), sessionID: remoteSession)
        try require(
            remote.preferences().audio == "jpn" && remote.preferences().subtitles == "spa"
                && remote.preferences().savedAudio == savedPreferences.savedAudio
                && remote.preferences().savedSubtitles == savedPreferences.savedSubtitles,
            "session languages do not overwrite saved preferences")
        do {
            try remote.dispatch(.selectReceiver(id: UUID()), sessionID: remoteSession)
            throw Failure(message: "remote selected an unknown receiver")
        } catch RemotePlaybackControl.Failure.unavailable {}
        coordinator.subtitleTracks = [
            SubtitleTrack(
                streamIndex: nil, codec: "subrip", language: "spa", title: "Spanish",
                isDefault: false, isForced: false, isHearingImpaired: false,
                externalPath: "/private/synthetic-subtitles.srt")
        ]
        let remoteTracks = remote.tracks()
        try require(
            remoteTracks.count == 1 && UUID(uuidString: remoteTracks[0].id) != nil,
            "remote subtitle identity is opaque")
        let trackJSON = String(decoding: try JSONEncoder().encode(remoteTracks), as: UTF8.self)
        try require(
            !trackJSON.contains("/private") && !trackJSON.contains(".srt"),
            "remote tracks do not disclose external paths")
        coordinator.subtitleTracks = []
        let conversionTrack = AudioTrack(
            streamIndex: 1, codec: "truehd", profile: nil,
            channels: 6, channelLayout: "5.1(side)", language: "jpn", title: "Japanese", isDefault: true)
        coordinator.audioTracks = [conversionTrack]
        coordinator.selectedAudioID = conversionTrack.id
        coordinator.showConversionAlert = true
        let firstDecision = coordinator.remoteConversionDecisionID!
        try require(coordinator.defersUpdateChecks, "Updates must wait for an audio decision")
        try require(
            !coordinator.resolveRemoteConversion(decisionID: UUID(), approve: false, equivalentEpisodes: false),
            "unknown conversion decision rejected")
        coordinator.showConversionAlert = false
        coordinator.showConversionAlert = true
        let secondDecision = coordinator.remoteConversionDecisionID!
        try require(firstDecision != secondDecision, "new conversion prompt has a new identity")
        try require(
            !coordinator.resolveRemoteConversion(decisionID: firstDecision, approve: true, equivalentEpisodes: true),
            "retired conversion decision cannot authorize a new prompt")
        let declinedOperation = try gateway.receive(
            try sealedCommand(
                .resolveConversion(decisionID: secondDecision, approve: false, equivalentEpisodes: false),
                session: remoteSession), now: gatewayNow)
        try require(
            !coordinator.showConversionAlert && coordinator.remoteConversionDecisionID == nil,
            "remote decline dismisses the actual pending conversion")
        try require(!coordinator.defersUpdateChecks, "Declining a conversion releases the update gate")
        let declinedState = try gateway.receive(
            try sealedCommand(.operation(id: declinedOperation.operationID), session: remoteSession), now: gatewayNow)
        try require(declinedState.code == "declined", "declined conversion does not wait for receiver playback")
        let cancelDeclined = try gateway.receive(
            try sealedCommand(.cancelOperation(id: declinedOperation.operationID), session: remoteSession),
            now: gatewayNow)
        try require(
            cancelDeclined.code == "operation_not_cancellable" && coordinator.remoteControlSessionID == remoteSession,
            "completed conversion decline cannot cancel the session")
        coordinator.audioTracks = []
        coordinator.selectedAudioID = nil
        try require(remote.snapshot().phase == "idle", "remote observes the real idle coordinator")
        do {
            try remote.dispatch(.pause, sessionID: remoteSession)
            throw Failure(message: "remote pause accepted without a stream")
        } catch RemotePlaybackControl.Failure.unavailable {}
        try remote.dispatch(.stop, sessionID: remoteSession)
        try require(
            remote.preferences().audio == savedPreferences.savedAudio
                && remote.preferences().subtitles == savedPreferences.savedSubtitles,
            "Stop clears scoped language overrides")
        try require(remote.snapshot().sessionID != remoteSession, "Stop rotates remote session")
        do {
            try remote.dispatch(.stop, sessionID: remoteSession)
            throw Failure(message: "obsolete remote Stop accepted")
        } catch RemotePlaybackControl.Failure.staleSession {}
        let manager = UndoManager()
        manager.groupsByEvent = false
        coordinator.setLibraryUndoManager(manager)
        // Synthetic playback flags prove library actions leave the session fields alone.
        coordinator.isStreaming = true
        coordinator.isPlaying = true
        coordinator.currentTime = 42
        coordinator.duration = 900
        coordinator.focusQueueItem(queue[1])

        action(manager) { coordinator.removeQueueItem(queue[1]) }
        try require(coordinator.queueItems.map(\.id) == [queue[0].id, queue[2].id], "production remove")
        try require(coordinator.focusedQueueItemID == queue[2].id, "production remove focus")
        manager.undo()
        try require(
            coordinator.queueItems == queue && coordinator.focusedQueueItemID == queue[1].id, "production undo remove")
        manager.redo()
        try require(coordinator.queueItems.count == 2, "production redo remove")
        manager.undo()

        action(manager) { _ = coordinator.moveFocusedQueueItem(by: -1) }
        try require(
            coordinator.queueItems.map(\.id) == [queue[1].id, queue[0].id, queue[2].id], "production keyboard move")
        manager.undo()
        try require(coordinator.queueItems == queue, "production keyboard move undo")
        action(manager) { coordinator.moveQueueRow(.item(queue[2].id), before: queue[0].id) }
        try require(coordinator.queueItems.first == queue[2], "production drag move")
        manager.undo()
        try require(coordinator.queueItems == queue, "production drag move undo")
        action(manager) { coordinator.clearQueue() }
        try require(coordinator.queueItems.isEmpty && coordinator.focusedQueueItemID == nil, "production clear")
        manager.undo()
        try require(
            coordinator.queueItems == queue && coordinator.focusedQueueItemID == queue[1].id, "production clear undo")

        coordinator.focusedRecentItemID = recent[1].id
        action(manager) { coordinator.removeRecent(recent[1]) }
        try require(
            coordinator.recentItems.count == 2 && coordinator.focusedRecentItemID == recent[2].id,
            "production recent remove")
        manager.undo()
        try require(
            coordinator.recentItems == recent && coordinator.focusedRecentItemID == recent[1].id,
            "production recent undo")
        action(manager) { coordinator.clearRecent() }
        try require(
            coordinator.recentItems.isEmpty && coordinator.focusedRecentItemID == nil, "production recent clear")
        manager.undo()
        try require(
            coordinator.recentItems == recent && coordinator.focusedRecentItemID == recent[1].id,
            "production recent clear undo")
        try require(HistoryStore.loadQueue() == queue && HistoryStore.loadRecent() == recent, "production persistence")
        try require(
            coordinator.selectedURL == nil && coordinator.isStreaming && coordinator.isPlaying
                && coordinator.currentTime == 42 && coordinator.duration == 900
                && !coordinator.airPlay.isScanning && !coordinator.airPlay.isSessionActive,
            "library actions preserve playback fields without starting a receiver session")
        action(manager) { coordinator.clearRecent() }
        manager.removeAllActions()
        // These synchronous calls exercise the real opening boundary. No actor yield
        // occurs before Stop cancels analysis, so no probe or receiver is started.
        for index in 0...HistoryStore.maximumRecentItems {
            if index == HistoryStore.maximumRecentItems {
                coordinator.focusedRecentItemID = coordinator.recentItems.last?.id
            }
            coordinator.loadVideo(
                URL(fileURLWithPath: "/synthetic-library/opened-\(index).mkv"),
                autoStart: false, startingAt: Double(index) * 10)
            coordinator.duration = 900
        }
        coordinator.stop()
        let boundedRecent = coordinator.recentItems
        try require(
            boundedRecent.count == HistoryStore.maximumRecentItems
                && boundedRecent.first?.title == "opened-30"
                && boundedRecent.last?.title == "opened-1",
            "31st opening trims the live history at the same boundary as persistence")
        try require(coordinator.focusedRecentItemID == nil, "trimmed row does not retain stale selection")
        try require(HistoryStore.loadRecent() == boundedRecent, "live and reloaded history are identical")

        let tail = boundedRecent[boundedRecent.count - 1]
        coordinator.loadVideo(tail.url, autoStart: false, startingAt: 211)
        coordinator.duration = 900
        coordinator.stop()
        try require(
            coordinator.recentItems.map(\.id) == boundedRecent.map(\.id)
                && coordinator.recentItems.last?.lastPosition == 211
                && coordinator.recentItems.last?.duration == 900,
            "reopening the oldest retained entry preserves order and its newest progress")

        let removedRecent = coordinator.recentItems[5]
        action(manager) { coordinator.removeRecent(removedRecent) }
        coordinator.loadVideo(
            URL(fileURLWithPath: "/synthetic-library/latest.mkv"), autoStart: false, startingAt: 123)
        coordinator.duration = 900
        coordinator.stop()
        let filledRecent = coordinator.recentItems
        manager.undo()
        try require(
            coordinator.recentItems == filledRecent && coordinator.recentItems.count == HistoryStore.maximumRecentItems
                && !coordinator.recentItems.contains { $0.id == removedRecent.id }
                && coordinator.recentItems.first?.lastPosition == 123
                && coordinator.recentItems.last?.lastPosition == 211,
            "Undo at a refilled limit retains current entries and their latest progress")
        try require(HistoryStore.loadRecent() == coordinator.recentItems, "bounded Undo persistence")
        try require(
            !coordinator.isAnalyzing && !coordinator.isPlaying && !coordinator.isStreaming
                && !coordinator.airPlay.isScanning && !coordinator.airPlay.isSessionActive,
            "bounded opening checks finish without analysis or a receiver session")
        let imported = URL(fileURLWithPath: "/synthetic-library/season episode 01.mkv")
        coordinator.handleURLs([imported])
        try require(
            coordinator.queueItems.contains { $0.path == imported.path },
            "single opening enters Playlist before analysis")
        try require(HistoryStore.loadQueue() == coordinator.queueItems, "single opening persists before analysis")
        coordinator.stop()
        coordinator.isStreaming = true
        coordinator.isPlaying = true
        let sessionURL = coordinator.selectedURL
        let sessionStatus = coordinator.status
        let sessionDetail = coordinator.detail
        let nextImport = URL(fileURLWithPath: "/synthetic-library/season episode 02.mkv")
        coordinator.handleURLs([nextImport, imported])
        try require(
            coordinator.queueItems.filter { $0.path == imported.path }.count == 1, "import duplicate stays unique")
        try require(
            coordinator.queueItems.contains { $0.path == nextImport.path }, "import during playback enters Playlist")
        try require(
            coordinator.selectedURL == sessionURL && coordinator.isStreaming && coordinator.isPlaying
                && coordinator.status == sessionStatus && coordinator.detail == sessionDetail,
            "import preserves active session and its presentation")
        try require(HistoryStore.loadQueue() == coordinator.queueItems, "active-session import persists")
        let externalName = URL(fileURLWithPath: "/Volumes/External/Temporada - El niño & capítulo 01.mkv")
        coordinator.handleURLs([externalName, URL(fileURLWithPath: "/synthetic-library/notes.txt")])
        try require(
            coordinator.queueItems.contains { $0.path == externalName.path }
                && coordinator.libraryImportIssues.count == 2
                && coordinator.libraryImportIssues.contains { $0.contains("notes.txt") }
                && coordinator.unavailableLibraryPaths.contains(externalName.path),
            "mixed admission retains an offline filename and reports both the absent volume and unsupported item")
        try require(
            coordinator.selectedURL == sessionURL && coordinator.isStreaming && coordinator.isPlaying,
            "mixed rejection does not interrupt playback")
        let restoredCoordinator = StreamCoordinator()
        try require(
            restoredCoordinator.queueItems == coordinator.queueItems,
            "admitted files survive a new coordinator before analysis succeeds")
        coordinator.isStreaming = false
        coordinator.isPlaying = false
        coordinator.showConversionAlert = true
        let pendingDecision = coordinator.remoteConversionDecisionID
        let pendingSession = coordinator.remoteControlSessionID
        let waitingImport = URL(fileURLWithPath: "/synthetic-library/added-while-awaiting-audio.mkv")
        coordinator.handleURLs([waitingImport])
        try require(
            coordinator.queueItems.contains { $0.path == waitingImport.path }
                && coordinator.selectedURL == sessionURL && coordinator.showConversionAlert
                && coordinator.remoteConversionDecisionID == pendingDecision
                && coordinator.remoteControlSessionID == pendingSession,
            "adding a movie preserves the pending audio decision and current session")
        coordinator.handleURLs([URL(fileURLWithPath: "/synthetic-library/unsupported.txt")])
        try require(
            coordinator.showConversionAlert && coordinator.status == sessionStatus
                && coordinator.detail == sessionDetail,
            "rejected input reports an import issue without replacing a pending playback prompt")
        coordinator.showConversionAlert = false
        let legacy = Data("[{\"path\":\"/legacy.mkv\",\"title\":\"Legacy\"}]".utf8)
        let decoded = try JSONDecoder().decode([QueueMediaItem].self, from: legacy)
        try require(
            decoded.count == 1 && decoded[0].seasonID == nil && decoded[0].watched == nil,
            "legacy Playlist decodes without discarding entries")
        var episode = decoded[0]
        episode.seasonID = "/season"
        episode.lastPosition = 120
        episode.duration = 600
        episode.watched = true
        let encodedEpisode = try JSONEncoder().encode(episode)
        let decodedEpisode = try JSONDecoder().decode(QueueMediaItem.self, from: encodedEpisode)
        try require(
            decodedEpisode == episode,
            "episode state survives encoding")
        let season = SeasonFolder(path: "/season", title: "Season 1", isExpanded: false)
        HistoryStore.saveSeasons([season])
        try require(HistoryStore.loadSeasons() == [season], "season expansion persists")
        try await verifySeasonIntegration(coordinator, manager: manager)
        coordinator.setLibraryUndoManager(nil)
        try require(!manager.canUndo && !manager.canRedo, "detaching window removes only library history")
        if let fixturePath = ProcessInfo.processInfo.environment["AIRCILLER_REMOTE_NETWORK_FIXTURE"] {
            let configuration = try JSONDecoder().decode(
                PrivateRemoteConfiguration.self,
                from: Data(contentsOf: URL(fileURLWithPath: fixturePath)))
            let networkCoordinator = StreamCoordinator()
            let originalSession = networkCoordinator.remoteControlSessionID
            let wrongPin = PrivateRemoteConfiguration(
                endpoint: configuration.endpoint,
                agentToken: configuration.agentToken, commandKey: configuration.commandKey,
                installationID: configuration.installationID, certificateSHA256: String(repeating: "0", count: 64))
            let rejectedClient = try PrivateRemoteClient(configuration: wrongPin, coordinator: networkCoordinator)
            rejectedClient.start()
            for _ in 0..<50 {
                if rejectedClient.lastTransportErrorCode != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            rejectedClient.stop()
            // The delegate explicitly cancels the authentication challenge on
            // a pin mismatch; URLSession reports that as cancellation (-999).
            try require(
                rejectedClient.lastTransportErrorCode == NSURLErrorCancelled
                    && networkCoordinator.remoteControlSessionID == originalSession,
                "wrong certificate pin rejected without executing any command; transport code \(rejectedClient.lastTransportErrorCode ?? 0)"
            )
            let client = try PrivateRemoteClient(configuration: configuration, coordinator: networkCoordinator)
            client.start()
            defer { client.stop() }
            for _ in 0..<150 {
                if networkCoordinator.remoteControlSessionID != originalSession { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            try require(
                networkCoordinator.remoteControlSessionID != originalSession,
                "real TLS relay delivered Stop to the production coordinator; transport code \(client.lastTransportErrorCode ?? 0)"
            )
            // Allow the asynchronous result post to complete before tearing down.
            try await Task.sleep(for: .milliseconds(500))
            print("Private remote TLS integration: OK")
        }
        try await verifyImportReceipts()
        try verifyRecoveryIntegration()
        print("Production coordinator library Undo/Redo, selection, persistence and session-state preservation: OK")
    }

    @MainActor
    private static func verifyRecoveryIntegration() throws {
        let defaults = UserDefaults.standard
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("RecoveryCoordinator-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let item = QueueMediaItem(
            path: "/synthetic/Series/Episode.mkv", title: "Episode", seasonID: "/synthetic/Series",
            lastPosition: 123, duration: 600, watched: false, displayTitleOverride: "Pilot")
        let folder = SeasonFolder(path: "/synthetic/Series", title: "Series", isExpanded: true)
        HistoryStore.saveSeasons([])
        let emptyIndex = defaults.data(forKey: HistoryStore.seasonsKey)
        HistoryStore.saveQueue([item])
        let recovery = LibraryRecovery(defaults: defaults, archive: .init(directory: root))
        try require(recovery.inspect().isEmpty, "valid coordinator library has recovery copy")
        let damaged = Data("broken".utf8)
        defaults.set(damaged, forKey: HistoryStore.queueKey)
        let coordinator = StreamCoordinator(libraryRecovery: recovery)
        try require(coordinator.libraryNeedsRecovery && coordinator.queueItems.isEmpty, "startup exposes recovery")
        coordinator.handleURLs([URL(fileURLWithPath: "/synthetic/New.mkv")], analyzeFirst: false)
        coordinator.clearQueue()
        coordinator.loadVideo(item.url, autoStart: false)
        try require(
            coordinator.queueItems.isEmpty && coordinator.selectedURL == nil
                && defaults.data(forKey: HistoryStore.queueKey) == damaged,
            "imports, clear and activation cannot conceal unresolved recovery")
        let issue = coordinator.libraryRecoveryIssues.first { $0.collection == .queue }!
        coordinator.isPreparing = true
        coordinator.restoreLibrary(issue, resolution: .checkpoint)
        try require(coordinator.libraryNeedsRecovery, "busy restore is refused")
        coordinator.isPreparing = false
        coordinator.restoreLibrary(issue, resolution: .checkpoint)
        try require(
            !coordinator.libraryNeedsRecovery && coordinator.queueItems == [item]
                && !coordinator.libraryRecoveryMessage.isEmpty,
            "explicit idle restore updates real coordinator and reports scope")
        try require(!coordinator.isAnalyzing && !coordinator.isStreaming, "recovery does not start playback")
        try require(
            coordinator.seasonFolders == [folder] && defaults.data(forKey: HistoryStore.seasonsKey) == emptyIndex,
            "restored episodes appear grouped immediately without writing the unaffected folder index")

        var closed = folder
        closed.isExpanded = false
        HistoryStore.saveSeasons([closed])
        try require(recovery.inspect().isEmpty, "checkpoint captures the folded season")
        let playlist = defaults.data(forKey: HistoryStore.queueKey)
        let recents = defaults.data(forKey: HistoryStore.recentKey)
        defaults.set(damaged, forKey: HistoryStore.seasonsKey)
        let damagedIndex = StreamCoordinator(libraryRecovery: recovery)
        damagedIndex.focusQueueItem(item)
        guard let indexIssue = damagedIndex.libraryRecoveryIssues.first(where: { $0.collection == .seasons }) else {
            throw Failure(message: "missing damaged season index")
        }
        damagedIndex.restoreLibrary(indexIssue, resolution: .checkpoint)
        try require(
            damagedIndex.seasonFolders == [closed] && damagedIndex.focusedQueueSeasonID == closed.id,
            "restoring a folded season keeps its selection visible")
        defaults.set(Data("broken again".utf8), forKey: HistoryStore.seasonsKey)
        damagedIndex.refreshLibraryRecovery()
        guard let resetIssue = damagedIndex.libraryRecoveryIssues.first(where: { $0.collection == .seasons }) else {
            throw Failure(message: "missing second season incident")
        }
        let alert = damagedIndex.libraryRestoreAlert(resetIssue, resolution: .reset)
        try require(
            alert.buttons.first?.title == L10n.text("Reconstruir temporadas")
                && alert.buttons.last?.title == L10n.text("Cancelar"),
            "season recovery describes a rebuild, not an empty playlist")
        damagedIndex.restoreLibrary(resetIssue, resolution: .reset)
        let relaunched = StreamCoordinator(libraryRecovery: nil)
        try require(
            !damagedIndex.libraryNeedsRecovery && damagedIndex.seasonFolders == [folder]
                && damagedIndex.seasonFolders == relaunched.seasonFolders && relaunched.queueItems == [item]
                && defaults.data(forKey: HistoryStore.queueKey) == playlist
                && defaults.data(forKey: HistoryStore.recentKey) == recents,
            "rebuilding the index matches relaunch and leaves Playlist and Recents byte-identical")

        let retry = LibraryRecovery(
            defaults: defaults, archive: .init(directory: root.appendingPathComponent("retry")))
        for key in [HistoryStore.queueKey, HistoryStore.recentKey, HistoryStore.seasonsKey] {
            defaults.set(damaged, forKey: key)
        }
        let repaired = StreamCoordinator(libraryRecovery: retry)
        try require(repaired.libraryRecoveryIssues.count == 3, "Retry fixture starts with three unreadable lists")
        let history = RecentMediaItem(
            path: item.path, title: item.title, lastOpened: Date(timeIntervalSince1970: 12),
            lastPosition: 67, duration: 600)
        defaults.set(try JSONEncoder().encode([item]), forKey: HistoryStore.queueKey)
        defaults.set(try JSONEncoder().encode([closed]), forKey: HistoryStore.seasonsKey)
        repaired.isPreparing = true
        repaired.refreshLibraryRecovery()
        try require(repaired.queueItems.isEmpty && repaired.libraryNeedsRecovery, "busy Retry must wait")
        repaired.isPreparing = false
        repaired.refreshLibraryRecovery()
        try require(
            repaired.queueItems == [item] && repaired.seasonFolders == [closed]
                && repaired.libraryNeedsRecovery && repaired.libraryRecoveryIssues.map(\.collection) == [.recent],
            "Retry reloads externally repaired lists before the next write")
        repaired.focusQueueSeason(closed.id)
        defaults.set(try JSONEncoder().encode([history]), forKey: HistoryStore.recentKey)
        repaired.refreshLibraryRecovery()
        try require(
            !repaired.libraryNeedsRecovery && repaired.recentItems == [history]
                && repaired.focusedQueueSeasonID == closed.id && !repaired.libraryRecoveryMessage.isEmpty,
            "repairing Recents preserves the restored folder selection")
        let incoming = root.appendingPathComponent("Another.mkv").standardizedFileURL
        try Data([1]).write(to: incoming)
        repaired.handleURLs([incoming], analyzeFirst: false)
        try require(
            repaired.queueItems.map(\.id) == [item.id, incoming.path]
                && HistoryStore.loadQueue().first == item && HistoryStore.loadRecent() == [history]
                && HistoryStore.loadSeasons() == [closed] && !repaired.isAnalyzing,
            "adding a file after Retry must not replace the recovered playlist with the empty fallback")
        print("Playlist recovery, season index rebuild and external repair before editing: OK")
    }

    @MainActor
    private static func verifyFolderChoices() async throws {
        let manager = FileManager.default
        // Match the importer's path identity even when TMPDIR begins with /private/var.
        let root = manager.temporaryDirectory.standardizedFileURL.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        let film = root.appendingPathComponent("Harbour", isDirectory: true)
        let season = root.appendingPathComponent("Tides/Season 1", isDirectory: true)
        let empty = root.appendingPathComponent("Empty", isDirectory: true)
        for folder in [film, season, empty] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        defer {
            try? manager.removeItem(at: root)
            HistoryStore.saveQueue([])
            HistoryStore.saveSeasons([])
        }
        let url = film.appendingPathComponent("Harbour (2005).mkv")
        let pilot = season.appendingPathComponent("Tides.S01E01.mp4")
        for file in [url, pilot, film.appendingPathComponent("cover.jpg"), film.appendingPathComponent("en.srt")] {
            try Data("test".utf8).write(to: file)
        }
        let demo = StreamCoordinator(libraryRecovery: nil)
        let undo = UndoManager()
        undo.groupsByEvent = false
        demo.setLibraryUndoManager(undo)
        func finish(_ model: StreamCoordinator) async throws {
            let clock = ContinuousClock()
            let end = clock.now.advanced(by: .seconds(5))
            while model.isImportingLibrary && clock.now < end { try await Task.sleep(for: .milliseconds(10)) }
            try require(!model.isImportingLibrary, "bounded folder import")
        }
        func add(_ url: URL) async throws {
            demo.handleURLs([url], analyzeFirst: false)
            try await finish(demo)
        }
        try await add(film)
        try require(
            demo.queueItems.count == 1 && demo.queueItems.first?.path == url.path
                && demo.queueItems.first?.seasonID == nil && demo.seasonFolders.isEmpty,
            "one movie plus artwork and subtitles is not a season")
        try await add(url)
        try require(demo.importedFileCount == 0 && demo.libraryImportIssues.isEmpty, "folder then file deduplicates")
        demo.handleURLs([film, empty, film], analyzeFirst: false)
        demo.handleURLs([film], analyzeFirst: false)
        try await finish(demo)
        try require(
            demo.inspectedItemCount == 6 && demo.importedFileCount == 0 && demo.libraryImportIssues.count == 1,
            "The count covers all scans in the batch; deduplicate each drop, not subsequent requests")
        try await add(root.appendingPathComponent("Tides"))
        try require(demo.inspectedItemCount == 2, "A new batch counts its own folder and episode")
        try require(demo.queueItems.last?.seasonID == season.path, "a one-episode nested season stays grouped")
        for n in [2, 3] {
            try Data().write(to: season.appendingPathComponent("Tides.S01E0\(n).mp4"))
            try await add(season)
            if n == 2 {
                action(undo) { demo.moveQueueRow(.item(pilot.path), before: nil) }
                action(undo) { demo.setWatched(demo.queueItems.last!, watched: true) }
            }
        }
        let saved = demo.queueItems
        try require(
            saved.count == 4 && saved[2].id == pilot.path && saved[2].watched == true
                && saved[3].title == "Tides.S01E03", "reimport appends only new episodes after manual order")
        let legacyOrder = [saved[1], saved[0], saved[2]]
        let expanded = QueueOrdering.appending([saved[3]], to: legacyOrder)
        try require(expanded == legacyOrder + [saved[3]], "reimport never normalizes existing interleaved rows")
        try verifyFolderCorrections(demo, undo: undo, season: season, movie: url)
        try await add(empty)
        let emptyMessage = demo.libraryImportMessage
        let art = film.appendingPathComponent("cover.jpg")
        let alias = root.appendingPathComponent("Harbour/../Empty", isDirectory: true)
        demo.handleURLs([empty, art, alias, empty, art], analyzeFirst: false)
        try await finish(demo)
        try require(
            demo.libraryImportIssues.count == 2 && demo.libraryImportIssues.contains(emptyMessage)
                && demo.libraryImportIssues.contains { $0.contains("cover.jpg") },
            "a single request reports each standardized location only once")
        try Data().write(to: empty.appendingPathComponent("cover.jpg"))
        try await add(empty)
        try require(
            !emptyMessage.isEmpty && demo.libraryImportMessage != emptyMessage
                && demo.libraryImportIssues.count == 1, "empty and non-video folders have different explanations")
        let beforeDismissal = demo.queueItems
        demo.libraryTab = .recent
        demo.dismissImportReceipt()
        try require(
            demo.libraryImportMessage.isEmpty && demo.libraryImportIssues.isEmpty
                && demo.libraryTab == .recent && demo.queueItems == beforeDismissal,
            "dismissing the import notice in Recents does not remove titles or change tabs")
        demo.libraryTab = .playlist
        demo.focusQueueItem(saved[0])
        let missing = film.appendingPathComponent("gone.mkv")
        demo.handleURLs([missing])
        try require(
            demo.focusedQueueItemID == url.path && demo.selectedURL == nil && !demo.isAnalyzing
                && demo.libraryImportIssues.count == 1 && demo.unavailableLibraryPaths.contains(missing.path),
            "unreadable movie never replaces selection or starts playback")
        let beforeRecovery = demo.queueItems
        guard let offline = beforeRecovery.first(where: { $0.url == missing }) else {
            throw Failure(message: "missing movie was not retained")
        }
        demo.focusQueueItem(offline)
        try require(demo.unavailableSelection == missing, "the notice targets only the missing selection")
        demo.focusQueueItem(saved[0])
        try require(demo.unavailableSelection == nil, "selecting another movie hides the old repair")
        try Data("back".utf8).write(to: missing)
        try await add(film)
        try require(
            !demo.unavailableLibraryPaths.contains(missing.path) && demo.queueItems == beforeRecovery
                && demo.importedFileCount == 0 && demo.focusedQueueItemID == url.path,
            "reimporting a folder clears a stale offline marker without a duplicate")
        let inaccessible = film.appendingPathComponent("private", isDirectory: true)
        try manager.createDirectory(at: inaccessible, withIntermediateDirectories: true)
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: inaccessible.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: inaccessible.path) }
        try Data().write(to: film.appendingPathComponent("Second movie.mp4"))
        demo.isStreaming = true
        demo.isPlaying = true
        demo.currentTime = 37
        try await add(film)
        try require(
            demo.importedFileCount == 1 && demo.libraryImportIssues.count == 1
                && demo.libraryImportIssues[0].contains("private")
                && demo.queueItems.dropLast().elementsEqual(beforeRecovery)
                && demo.isStreaming && demo.isPlaying && demo.currentTime == 37 && demo.focusedQueueItemID == url.path,
            "a partial folder read preserves the session, order and selection")
        var historical = demo.queueItems
        historical.swapAt(0, 1)
        historical[2].lastPosition = 97
        historical[2].duration = 480
        HistoryStore.saveQueue(historical)
        let restored = StreamCoordinator(libraryRecovery: nil)
        let edits = UndoManager()
        edits.groupsByEvent = false
        restored.setLibraryUndoManager(edits)
        action(edits) { restored.ungroupSeason(season.path) }
        let reopened = StreamCoordinator(libraryRecovery: nil)
        try require(
            reopened.queueItems[2].seasonID == nil && reopened.queueItems[2].lastPosition == 97
                && reopened.queueItems[2].watched == true && reopened.queueItems.map(\.id) == historical.map(\.id),
            "ungrouping after relaunch preserves progress, watched state and order")
        edits.undo()
        try require(
            restored.queueItems == historical && StreamCoordinator(libraryRecovery: nil).queueItems == historical,
            "Undo restores membership without rearranging an older interleaved playlist")
        try verifyPlaylistEdits(historical)
        let episodes = (1...3).map { season.appendingPathComponent("Tides.S01E0\($0).mp4") }
        let pair = Array(saved[1...2])
        func scanningAgain() -> StreamCoordinator {
            HistoryStore.saveQueue(pair)
            let library = StreamCoordinator(libraryRecovery: nil)
            library.handleURLs([season.deletingLastPathComponent(), season, url], analyzeFirst: false)
            return library
        }
        let rescan = scanningAgain()
        let changes = UndoManager()
        changes.groupsByEvent = false
        rescan.setLibraryUndoManager(changes)
        action(changes) { rescan.removeQueueItem(pair[1]) }
        changes.undo()
        changes.redo()
        try await finish(rescan)
        try require(
            rescan.queueItems.map(\.url) == [episodes[1], episodes[2], url] && rescan.importedFileCount == 2
                && HistoryStore.loadQueue() == rescan.queueItems,
            "Redo during two pending scans excludes just the removed episode")
        changes.undo()
        try require(rescan.queueItems.contains(pair[1]), "Undo after scanning restores the watched flag")
        let dropSeason = scanningAgain()
        dropSeason.removeSeason(season.path)
        try await finish(dropSeason)
        try require(
            dropSeason.queueItems.map(\.url) == [url] && dropSeason.importedFileCount == 1,
            "a removed season stays removed even with a newly discovered episode")
        let requestAgain = scanningAgain()
        requestAgain.removeSeason(season.path)
        requestAgain.handleURLs([season], analyzeFirst: false)
        try await finish(requestAgain)
        try require(
            requestAgain.queueItems.map(\.url) == [url] + episodes && requestAgain.importedFileCount == 4,
            "a later explicit drop can restore the season before earlier scans finish")
        func beginOverlap() -> StreamCoordinator {
            HistoryStore.saveQueue([])
            HistoryStore.saveSeasons([])
            let library = StreamCoordinator(libraryRecovery: nil)
            library.handleURLs([episodes[1], url, season, episodes[1]], analyzeFirst: false)
            return library
        }
        let overlap = beginOverlap()
        try require(
            overlap.queueItems.map(\.url) == [episodes[1], url], "explicit paths are available before a scan ends")
        overlap.focusQueueItem(overlap.queueItems[0])
        overlap.setWatched(overlap.queueItems[0], watched: true)
        try await finish(overlap)
        try require(
            overlap.queueItems.map(\.url) == [url] + episodes && overlap.importedFileCount == 4
                && overlap.queueItems.dropFirst().allSatisfy { $0.seasonID == season.path }
                && overlap.queueItems[2].watched == true && overlap.focusedQueueItemID == episodes[1].path
                && overlap.selectedURL == nil && overlap.queueItems == HistoryStore.loadQueue(),
            "a file included with its season counts once in natural order without losing edits or selection")
        let names = UndoManager()
        names.groupsByEvent = false
        overlap.setLibraryUndoManager(names)
        let selectedEpisode = overlap.queueItems[2]
        action(names) { overlap.setDisplayTitle("Rooftops", for: selectedEpisode.id) }
        overlap.handleURLs([season], analyzeFirst: false)
        try require(overlap.isImportingLibrary, "the folder scan is pending")
        names.undo()
        try require(
            names.canRedo && overlap.queueItems[2] == selectedEpisode
                && HistoryStore.loadQueue() == overlap.queueItems,
            "Undo during a scan restores only the displayed name and leaves Redo available")
        names.redo()
        try await finish(overlap)
        try require(
            names.canUndo && overlap.queueItems[2].displayTitle == "Rooftops"
                && overlap.queueItems[2].watched == selectedEpisode.watched
                && HistoryStore.loadQueue() == overlap.queueItems,
            "Redo persists across import without changing the saved episode")
        let removed = beginOverlap()
        removed.removeQueueItem(removed.queueItems[0])
        try await finish(removed)
        try require(removed.queueItems.map(\.url) == [url, episodes[0], episodes[2]], "scan respects a removal")
        let moved = beginOverlap()
        try require(moved.moveQueueRow(.item(episodes[1].path), before: nil), "manual reorder during import")
        try await finish(moved)
        try require(
            moved.queueItems.map(\.url) == [url, episodes[1], episodes[0], episodes[2]]
                && moved.queueItems[1].seasonID == nil, "scan does not override a manual move")
        let cancelled = beginOverlap()
        try require(cancelled.defersUpdateChecks, "Do not interrupt a folder import with an update")
        cancelled.libraryTab = .recent
        cancelled.dismissImportReceipt()
        try require(
            cancelled.isImportingLibrary && !cancelled.libraryImportMessage.isEmpty,
            "an older close action cannot dismiss an active import or hide Cancel")
        cancelled.cancelLibraryImport()
        try require(!cancelled.defersUpdateChecks, "A cancelled import cannot block future updates")
        // Let the already scheduled folder task run after it has been cancelled.
        await Task.yield()
        try require(cancelled.queueItems.map(\.url) == [episodes[1], url], "cancel keeps explicitly dropped files")
        try require(
            !cancelled.isImportingLibrary && cancelled.libraryTab == .recent
                && cancelled.libraryImportMessage.contains(L10n.text("Importación cancelada"))
                && cancelled.libraryImportMessage.contains(L10n.format("%lld archivos añadidos", Int64(2))),
            "an early cancel preserves the active tab and reports the two files already added")
        cancelled.handleURLs([season, episodes[1]], analyzeFirst: false)
        try await finish(cancelled)
        try require(
            cancelled.queueItems[0].seasonID == nil && cancelled.importedFileCount == 2,
            "later folder import does not regroup a pre-existing file")
        let latestResult = cancelled.libraryImportMessage
        cancelled.cancelLibraryImport()
        try require(cancelled.libraryImportMessage == latestResult, "late cancel cannot replace a finished receipt")
        try verifyMissingContinuation(in: root)
        print("Movie/episode classification, append, identity, Undo, unavailable import and native actions: OK")
    }

    @MainActor
    private static func verifyMissingContinuation(in root: URL) throws {
        let prior = HistoryStore.loadRecent()
        defer { HistoryStore.saveRecent(prior) }
        let group = SeasonFolder(path: root.path, title: "Offline", isExpanded: false)
        let path = root.appendingPathComponent("Unknown.S02E01.mkv").path
        let episode = QueueMediaItem(path: path, title: "Episode 1", seasonID: group.id)
        HistoryStore.saveQueue([episode])
        HistoryStore.saveSeasons([group])
        HistoryStore.saveRecent([
            RecentMediaItem(path: path, title: "Episode 1", lastOpened: Date(), lastPosition: 73, duration: 920)
        ])
        let demo = StreamCoordinator(libraryRecovery: nil)
        demo.focusQueueSeason(group.id)
        try require(demo.unavailableSelection == nil, "browsing never scans for missing files")
        demo.handleURLs([episode.url], analyzeFirst: false)
        try require(demo.unavailableSelection == episode.url, "a collapsed season offers to locate its next episode")
        demo.setWatched(episode, watched: true)
        try require(demo.unavailableSelection == nil, "a completed season has no stale repair action")
        demo.libraryTab = .recent
        demo.focusedRecentItemID = path
        try require(demo.unavailableSelection == episode.url, "Recents can locate the same unavailable path")
        try Data().write(to: episode.url)
        demo.handleURLs([episode.url], analyzeFirst: false)
        try require(
            demo.unavailableSelection == nil && demo.recentItems.first?.lastPosition == 73
                && demo.queueItems.count == 1 && demo.queueItems.first?.watched == true && demo.selectedURL == nil,
            "reconnecting restores the choice without changing progress, watches or the active file")
    }

    @MainActor
    private static func verifyPlaylistEdits(_ items: [QueueMediaItem]) throws {
        let episodes = items.filter { $0.seasonID != nil }
        let movie = items[1]
        guard episodes.count == 3, let season = episodes[0].seasonID, movie.seasonID == nil else {
            throw Failure(message: "expected a movie between episodes")
        }
        let original = [episodes[0], movie, episodes[1], episodes[2]]
        HistoryStore.saveQueue(original)
        let demo = StreamCoordinator(libraryRecovery: nil)
        let manager = UndoManager()
        manager.groupsByEvent = false
        demo.setLibraryUndoManager(manager)
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 600),
            styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let outline = PlaylistReloadProbe(frame: window.contentView!.bounds)
        outline.addTableColumn(NSTableColumn(identifier: .init("Library")))
        window.contentView = outline
        let adapter = NativeSeasonOutline.Coordinator(demo)
        outline.dataSource = adapter
        outline.delegate = adapter
        demo.focusQueueItem(episodes[0])
        adapter.refresh(outline)
        let group = adapter.outlineView(outline, child: 0, ofItem: nil)
        action(manager) { adapter.removeSelection() }
        adapter.refresh(outline)
        try require(
            demo.focusedQueueItemID == episodes[1].id && outline.selectedRow == outline.row(forItem: group) + 1,
            "Delete selects the next episode on screen, not an interleaved movie")
        outline.collapseItem(group)
        adapter.refresh(outline)
        manager.undo()
        adapter.refresh(outline)
        try require(
            demo.queueItems == original && demo.focusedQueueSeasonID == season && demo.focusedQueueItemID == nil
                && !outline.isItemExpanded(group) && outline.selectedRow == outline.row(forItem: group),
            "Undo after collapsing selects the folder, not an invisible episode")
        manager.redo()
        adapter.refresh(outline)
        try require(
            demo.focusedQueueSeasonID == season && demo.focusedQueueItemID == nil
                && !outline.isItemExpanded(group) && outline.selectedRow == outline.row(forItem: group),
            "Redo keeps the same visible season selected when the first episode moves past a movie")
        outline.expandItem(group)
        manager.undo()
        adapter.refresh(outline)
        let source = adapter.outlineView(outline, child: 0, ofItem: group)
        outline.selectRowIndexes(IndexSet(integer: outline.row(forItem: source)), byExtendingSelection: false)
        try require(
            demo.focusedQueueItemID == episodes[0].id && demo.queueItems == original,
            "the restored episode is selectable when the season is open again")
        let board = NSPasteboard(name: .init("PlaylistEdits-\(UUID())"))
        defer { board.releaseGlobally() }
        guard let writer = adapter.outlineView(outline, pasteboardWriterForItem: source),
            board.writeObjects([writer])
        else { throw Failure(message: "playlist drag writer missing") }
        let drag = SeasonDraggingFixture(source: outline, pasteboard: board, window: window, location: .zero)
        var accepted = false
        action(manager) {
            accepted = adapter.outlineView(outline, acceptDrop: drag, item: nil, childIndex: 1)
        }
        let expected = [episodes[1], movie, episodes[2], episodes[0]]
        try require(
            accepted && demo.queueItems == expected && HistoryStore.loadQueue() == expected,
            "an episode drop must leave an interleaved movie in its exact slot")
        manager.undo()
        try require(demo.queueItems == original && demo.focusedQueueItemID == episodes[0].id, "episode drop Undo")
        manager.redo()
        try require(
            demo.queueItems == expected && StreamCoordinator(libraryRecovery: nil).queueItems == expected,
            "episode drop Redo persists the full order and metadata")
        manager.undo()
        demo.focusQueueItem(movie)
        adapter.refresh(outline)
        let menu = adapter.menu(outline.selectedRow)
        try require(
            !demo.canMoveFocusedQueueItemDown && !demo.moveFocusedQueueItem(by: 1)
                && menu?.items.first { $0.title == L10n.text("Mover abajo") }?.isEnabled == false,
            "the last visible root cannot move down past a hidden sibling")

        guard let oldRemove = menu?.items.first(where: { $0.title == L10n.text("Quitar de la playlist") }),
            let removeAction = oldRemove.action, adapter.menu(outline.row(forItem: group)) != nil
        else { throw Failure(message: "missing movie or season menu") }
        action(manager) { _ = NSApp.sendAction(removeAction, to: oldRemove.target, from: oldRemove) }
        try require(demo.queueItems == original, "a delayed Remove cannot affect a different menu or season")

        guard
            let oldMark = adapter.menu(outline.row(forItem: source))?.items.first(where: {
                $0.title == L10n.text("Marcar como visto")
            }), let markAction = oldMark.action
        else { throw Failure(message: "missing episode menu") }
        action(manager) { demo.setWatched(episodes[0], watched: true) }
        adapter.refresh(outline)
        // A menu label states an explicit intent, even if playback finished in the meantime.
        _ = NSApp.sendAction(markAction, to: oldMark.target, from: oldMark)
        try require(demo.queueItems[0].watched == true, "Mark as Watched cannot toggle a finished episode back")
        manager.undo()
        adapter.refresh(outline)
        try require(demo.queueItems == original, "a redundant menu action has no Undo entry")

        let pendingMenu = adapter.menu(outline.row(forItem: group))
        guard let resume = pendingMenu?.items.first(where: { $0.title == L10n.text("Continuar temporada") }),
            let resumeAction = resume.action, resume.isEnabled,
            pendingMenu?.items.contains(where: { $0.title == L10n.text("Reproducir") }) == false
        else { throw Failure(message: "a pending season should have one playback action") }
        action(manager) { demo.setWatched(episodes[0], watched: true) }
        adapter.refresh(outline)
        _ = NSApp.sendAction(resumeAction, to: resume.target, from: resume)
        try require(!demo.isAnalyzing, "an older menu cannot start a different episode")
        manager.undo()
        adapter.refresh(outline)

        let counter = QueueWriteProbe()
        NotificationCenter.default.addObserver(
            counter, selector: #selector(QueueWriteProbe.changed), name: UserDefaults.didChangeNotification,
            object: UserDefaults.standard)
        defer { NotificationCenter.default.removeObserver(counter) }
        guard
            let mark = adapter.menu(outline.row(forItem: group))?.items.first(where: {
                $0.title == L10n.text("Marcar como visto")
            }), let selector = mark.action, mark.isEnabled
        else { throw Failure(message: "missing group menu action") }
        action(manager) { _ = NSApp.sendAction(selector, to: mark.target, from: mark) }
        adapter.refresh(outline)
        let allWatchedMenu = adapter.menu(outline.row(forItem: group))
        try require(
            allWatchedMenu?.items.first { $0.title == L10n.text("Continuar temporada") }?.isEnabled == false
                && allWatchedMenu?.items.first { $0.title == L10n.text("Reproducir") }?.isEnabled == true,
            "a completed season still offers Play")
        try require(
            allWatchedMenu?.items.first { $0.title == L10n.text("Marcar como visto") }?.isEnabled == false
                && allWatchedMenu?.items.first { $0.title == L10n.text("Marcar como pendiente") }?.isEnabled == true,
            "a completed season only enables the mark action that would change it")
        try require(
            counter.writes == 1 && demo.queueItems[1] == movie
                && demo.queueItems.filter { $0.seasonID == season }.allSatisfy { $0.watched == true }
                && manager.undoActionName == mark.title,
            "a native group action saves one edit, scoped to its episodes")
        // An explicitly opened, empty Undo group consumes one Undo on macOS.
        // No change needs a group: registering anything here would itself fail.
        demo.setWatched(episodes, watched: true)
        try require(
            counter.writes == 1 && manager.undoActionName == mark.title,
            "an unchanged group does not write or register another edit")
        demo.focusQueueItem(movie)

        // No suspension before Stop: the real player and file probe never run.
        let recent = HistoryStore.loadRecent()
        defer { HistoryStore.saveRecent(recent) }
        demo.loadVideo(episodes[0].url, autoStart: false)
        demo.beginSyntheticPlaybackSessionForChecks()
        demo.isPlaying = true
        adapter.refresh(outline)
        let reloads = outline.reloads
        demo.airPlay.onPlaybackUpdate?(61, 600, true)
        adapter.refresh(outline)
        let keptRows = outline.reloads == reloads && demo.focusedQueueItemID == movie.id
        let savedPosition = HistoryStore.loadQueue()[0].lastPosition
        let advanced = demo.queueItems
        let writes = counter.writes
        manager.undo()
        try require(demo.queueItems.map(\.watched) == original.map(\.watched), "Undo restores mixed and unset flags")
        try require(demo.queueItems[0].lastPosition == 61, "Undo preserves newer progress")
        try require(HistoryStore.loadQueue() == demo.queueItems, "Undo persists current progress with restored flags")
        try require(counter.writes == writes + 1, "Undo writes the season edit once")
        manager.redo()
        try require(
            HistoryStore.loadQueue() == advanced && counter.writes == writes + 2,
            "one Redo reapplies all flags and keeps the new progress")
        manager.undo()
        adapter.refresh(outline)
        func detail(_ node: Any) -> String? {
            let cell = adapter.outlineView(outline, viewFor: nil, item: node)
            let stack = cell?.subviews.compactMap { $0 as? NSStackView }.first
            return (stack?.arrangedSubviews.last as? NSTextField)?.stringValue
        }
        demo.setSeasonExpanded(season, expanded: false)
        adapter.refresh(outline)
        let foldedTitle = detail(group)
        demo.isPlaying = false
        adapter.refresh(outline)
        let foldedPause = detail(group)
        demo.setSeasonExpanded(season, expanded: true)
        adapter.refresh(outline)
        let expandedPause = detail(source)
        action(manager) { demo.setDisplayTitle("Second episode", for: episodes[0].id) }
        adapter.refresh(outline)
        let renamed = adapter.outlineView(outline, viewFor: nil, item: source) as? NSTableCellView
        let titleUpdated = renamed?.textField?.stringValue == "Second episode"
        demo.stop()
        adapter.refresh(outline)
        try require(keptRows && savedPosition == 61, "progress saves without rebuilding the outline or moving focus")
        try require(titleUpdated, "a real title edit during playback still updates the row")
        try require(
            detail(source) == L10n.format("Continuar en %@", TimeFormatting.duration(61))
                && demo.continuation(forSeason: season)?.position == 61,
            "after Stop the updated position is visible and available for season continuation")
        let groupAfterStop = detail(group)
        demo.setSeasonExpanded(season, expanded: false)
        demo.focusQueueItem(movie)
        adapter.refresh(outline)
        action(manager) { demo.removeQueueItem(movie) }
        adapter.refresh(outline)
        try require(
            outline.selectedRow == 0 && demo.focusedQueueSeasonID == season && demo.focusedQueueItemID == nil,
            "removing the selected movie next to a closed season must not select a hidden episode")
        manager.undo()
        adapter.refresh(outline)
        try require(
            demo.focusedQueueItemID == movie.id && demo.focusedQueueSeasonID == nil && outline.selectedRow == 1,
            "Undo returns selection to the movie without unfolding its neighbour")
        try require(
            foldedTitle == episodes[0].displayTitle && foldedPause == foldedTitle
                && expandedPause == L10n.text("En pausa") && groupAfterStop != foldedTitle,
            "a collapsed season identifies the active episode; expanding puts the status back on the episode")

        let beforeSwitch = demo.queueItems
        action(manager) { demo.removeQueueItem(movie) }
        demo.libraryTab = .recent
        let recentFocus = demo.focusedRecentItemID
        manager.undo()
        demo.focusQueueSeason(season)
        try require(
            demo.queueItems == beforeSwitch && demo.focusedRecentItemID == recentFocus
                && demo.focusedQueueItemID == nil && demo.focusedQueueSeasonID == nil
                && !demo.canMoveFocusedQueueItemUp && !demo.canMoveFocusedQueueItemDown
                && !demo.moveFocusedQueueItem(by: -1) && !demo.moveQueueRow(.season(season), before: nil)
                && HistoryStore.loadQueue() == beforeSwitch,
            "Undo in Recents cannot arm a shortcut or accept a stale drop on the hidden playlist")
        manager.redo()
        manager.undo()
        demo.libraryTab = .playlist
        adapter.refresh(outline)
        try require(
            demo.queueItems == beforeSwitch && outline.selectedRow == -1 && !demo.canMoveFocusedQueueItemUp,
            "returning to Playlist does not bring back a stale keyboard target")
        demo.focusQueueItem(movie)
        try require(demo.canMoveFocusedQueueItemUp, "a new visible selection re-enables keyboard ordering")
    }

    @MainActor
    private static func verifyFolderCorrections(
        _ demo: StreamCoordinator, undo: UndoManager, season: URL, movie: URL
    ) throws {
        demo.focusQueueSeason(season.path)
        let saved = demo.queueItems
        action(undo) { demo.ungroupSeason(season.path) }
        let flat = demo.queueItems
        try require(
            flat.map(\.id) == saved.map(\.id) && flat.allSatisfy { $0.seasonID == nil } && flat[2].watched == true,
            "ungroup changes membership, not order or watched state")
        undo.undo()
        try require(demo.queueItems == saved && demo.focusedQueueSeasonID == season.path, "ungroup Undo")
        undo.redo()
        try require(StreamCoordinator(libraryRecovery: nil).queueItems == flat, "ungroup Redo survives reopening")
        undo.undo()
        // This standalone check can run before any window has initialized NSApp.
        let application = NSApplication.shared
        let outline = NSOutlineView()
        outline.addTableColumn(NSTableColumn(identifier: .init("Library")))
        let adapter = NativeSeasonOutline.Coordinator(demo)
        outline.dataSource = adapter
        outline.delegate = adapter
        adapter.refresh(outline)
        let movieNode = adapter.outlineView(outline, child: 0, ofItem: nil)
        let movieCell = adapter.outlineView(outline, viewFor: outline.tableColumns[0], item: movieNode)
        let groupNode = adapter.outlineView(outline, child: 1, ofItem: nil)
        let groupCell = adapter.outlineView(outline, viewFor: outline.tableColumns[0], item: groupNode)
        try require(
            movieCell?.accessibilityCustomActions()?.first?.name == L10n.text("Quitar de la playlist")
                && groupCell?.accessibilityCustomActions()?.isEmpty != false,
            "the accessible row action is scoped to leaf rows")
        try require(
            adapter.tableView(outline, rowActionsForRow: 0, edge: .trailing).count == 1
                && adapter.tableView(outline, rowActionsForRow: 1, edge: .trailing).isEmpty
                && adapter.tableView(outline, rowActionsForRow: 2, edge: .trailing).count == 1
                && adapter.tableView(outline, rowActionsForRow: 2, edge: .leading).isEmpty,
            "trailing action only on a movie or episode, never a season")
        adapter.removeMovie(at: 2, matching: movieNode)
        try require(demo.queueItems == saved, "a stale row action cannot remove another item")
        guard let remove = adapter.menu(0)?.items.first(where: { $0.title == L10n.text("Quitar de la playlist") }),
            let selector = remove.action, let removeAccessible = movieCell?.accessibilityCustomActions()?.first?.handler
        else { throw Failure(message: "missing movie actions") }
        demo.focusQueueSeason(season.path)
        var sentToStaleRow = false
        action(undo) {
            adapter.removeSelection()
            adapter.moveSelection(1)
            sentToStaleRow = application.sendAction(selector, to: remove.target, from: remove)
        }
        try require(sentToStaleRow, "AppKit must deliver the stale row command to the coordinator")
        try require(
            demo.queueItems == saved && demo.focusedQueueSeasonID == season.path,
            "a stale outline cannot remove, reorder or refocus a row before the next refresh")
        demo.libraryTab = .recent
        var accessibleRemoved = false
        var sentToHiddenList = false
        action(undo) {
            adapter.removeSelection()
            adapter.removeMovie(at: 0, matching: movieNode)
            accessibleRemoved = removeAccessible()
            sentToHiddenList = application.sendAction(selector, to: remove.target, from: remove)
        }
        try require(sentToHiddenList, "AppKit must deliver the hidden playlist command to the coordinator")
        try require(
            demo.queueItems == saved && !accessibleRemoved && adapter.menu(0) == nil
                && adapter.tableView(outline, rowActionsForRow: 0, edge: .trailing).isEmpty,
            "no delayed Playlist command can edit a hidden list")
        demo.libraryTab = .playlist
        adapter.refresh(outline)
        action(undo) { adapter.removeMovie(at: 0, matching: movieNode) }
        try require(
            demo.queueItems == Array(saved.dropFirst()) && FileManager.default.fileExists(atPath: movie.path),
            "remove is scoped to Playlist")
        adapter.refresh(outline)
        undo.undo()
        adapter.refresh(outline)
        action(undo) {
            adapter.removeMovie(at: 0, matching: movieNode)
            accessibleRemoved = removeAccessible()
        }
        try require(
            demo.queueItems == saved && !accessibleRemoved && HistoryStore.loadQueue() == saved,
            "row removal Undo restores a new row without reviving delayed actions")
    }

    @MainActor
    private static func verifyImportReceipts() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ImportReceipt-\(UUID())")
        let folder = root.appendingPathComponent("Season")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appendingPathComponent("Movie.mkv")
        let episode = folder.appendingPathComponent("Episode.mkv")
        try Data("fixture".utf8).write(to: movie)
        try Data("fixture".utf8).write(to: episode)
        let coordinator = StreamCoordinator()
        coordinator.clearQueue()
        coordinator.handleURLs([movie, folder], analyzeFirst: false)
        let deadline = Date().addingTimeInterval(10)
        while coordinator.isImportingLibrary, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try require(!coordinator.isImportingLibrary, "mixed import completes")
        let mixedCount = coordinator.importedFileCount
        let mixedMessage = coordinator.libraryImportMessage
        let mixedItems = coordinator.queueItems
        coordinator.handleURLs([movie], analyzeFirst: false)
        let duplicateMessage = coordinator.libraryImportMessage
        print("Import receipts: mixed count=\(mixedCount), mixed=\(mixedMessage), duplicate=\(duplicateMessage)")
        try require(
            mixedItems.count == 2 && mixedCount == 2
                && duplicateMessage == L10n.text("No hay archivos nuevos que añadir")
                && coordinator.queueItems == mixedItems,
            "mixed receipt counts files and episodes; duplicate receipt explains unchanged membership")
        try require(!coordinator.isAnalyzing && !coordinator.isStreaming, "receipt does not start media work")
    }

    @MainActor
    private static func verifySeasonIntegration(_ coordinator: StreamCoordinator, manager: UndoManager) async throws {
        let temporaryRoot = FileManager.default.temporaryDirectory.standardizedFileURL
        let fixtureBase: URL
        if let volumePath = ProcessInfo.processInfo.environment["AIRCILLER_TEST_VOLUME_ROOT"] {
            fixtureBase = URL(fileURLWithPath: volumePath, isDirectory: true)
            let volumeInfo = try FileManager.default.attributesOfFileSystem(forPath: fixtureBase.path)
            let temporaryInfo = try FileManager.default.attributesOfFileSystem(forPath: temporaryRoot.path)
            try require(
                volumeInfo[.systemNumber] as? NSNumber != temporaryInfo[.systemNumber] as? NSNumber,
                "opt-in volume fixture must use a separate filesystem")
        } else {
            fixtureBase = temporaryRoot
        }
        let root = fixtureBase.appendingPathComponent("LibrarySeason-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let second = root.appendingPathComponent("Second season.mkv")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        let first = root.appendingPathComponent("First season")
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        for folder in [first, second] {
            for name in ["Episode 10.mkv", "Episode 2.mkv", "Episode 1.mkv"] {
                try Data("fixture".utf8).write(to: folder.appendingPathComponent(name))
            }
        }
        coordinator.isStreaming = true
        coordinator.isPlaying = true
        let playingURL = coordinator.selectedURL
        coordinator.handleURLs([first], analyzeFirst: false)
        coordinator.handleURLs([second], analyzeFirst: false)
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while coordinator.isImportingLibrary && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try require(!coordinator.isImportingLibrary, "folder import completes within its test bound")
        try require(
            !coordinator.queueItems.contains { $0.path == second.path },
            "folder with a movie extension is not admitted as a movie")
        try require(coordinator.importedFileCount == 6, "receipt counts newly added episodes")
        coordinator.handleURLs([first], analyzeFirst: false)
        let duplicateDeadline = ContinuousClock.now.advanced(by: .seconds(10))
        while coordinator.isImportingLibrary && ContinuousClock.now < duplicateDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try require(!coordinator.isImportingLibrary, "duplicate import finishes")
        try require(coordinator.importedFileCount == 0, "reimport does not claim duplicate additions")
        let episodes = coordinator.queueItems.filter { $0.seasonID == first.path }
        try require(
            episodes.map(\.title) == ["Episode 1", "Episode 2", "Episode 10"], "folder episodes ordered numerically")
        try require(
            coordinator.queueItems.filter { $0.seasonID == second.path }.count == 3,
            "new import does not silently cancel an earlier folder")
        try require(
            coordinator.selectedURL == playingURL && coordinator.isStreaming && coordinator.isPlaying,
            "folder import preserves active playback")
        coordinator.setSeasonExpanded(first.path, expanded: false)
        try require(
            HistoryStore.loadSeasons().first { $0.id == first.path }?.isExpanded == false,
            "real coordinator persists expansion")
        action(manager) { coordinator.setWatched(episodes[0], watched: true) }
        try require(coordinator.queueItems.first { $0.id == episodes[0].id }?.watched == true, "manual watched saved")
        manager.undo()
        try require(coordinator.queueItems.first { $0.id == episodes[0].id }?.watched != true, "manual watched Undo")
        var progressQueue = coordinator.queueItems
        if let index = progressQueue.firstIndex(where: { $0.id == episodes[0].id }) {
            progressQueue[index].lastPosition = 42
            progressQueue[index].duration = 120
        }
        HistoryStore.saveQueue(progressQueue)
        let progressCoordinator = StreamCoordinator()
        let progressUndo = UndoManager()
        progressUndo.groupsByEvent = false
        progressCoordinator.setLibraryUndoManager(progressUndo)
        action(progressUndo) { progressCoordinator.setWatched(episodes[0], watched: true) }
        try require(progressUndo.undoActionName == L10n.text("Marcar como visto"), "watched action name")
        action(progressUndo) { progressCoordinator.setWatched(episodes[0], watched: false) }
        try require(progressUndo.undoActionName == L10n.text("Marcar como pendiente"), "unwatched action name")
        try require(
            progressCoordinator.queueItems.first { $0.id == episodes[0].id }?.lastPosition == 42,
            "marking pending preserves playback progress")
        progressUndo.undo()
        try require(progressUndo.redoActionName == L10n.text("Marcar como pendiente"), "unwatched Redo name")
        try require(
            progressCoordinator.queueItems.first { $0.id == episodes[0].id }?.lastPosition == 42,
            "watched Undo preserves playback progress")
        if let index = progressQueue.firstIndex(where: { $0.id == episodes[0].id }) {
            progressQueue[index].lastPosition = 120
            progressQueue[index].watched = false
        }
        HistoryStore.saveQueue(progressQueue)
        let completedCoordinator = StreamCoordinator()
        completedCoordinator.loadVideo(episodes[0].url, autoStart: false)
        let completedStart = completedCoordinator.currentTime
        completedCoordinator.stop()
        try require(completedStart == 0, "completed episode marked pending restarts at the beginning")
        HistoryStore.saveQueue(coordinator.queueItems)
        try verifyNativeSeasonDrag(coordinator, manager: manager)
        // The drag check ends by folding the season. A hidden episode must
        // not become the target of a keyboard move until it is visible.
        coordinator.setSeasonExpanded(first.path, expanded: false)
        coordinator.focusQueueItem(episodes[0])
        try require(
            coordinator.focusedQueueSeasonID == first.path && coordinator.focusedQueueItemID == nil,
            "focus on a hidden episode resolves to its visible season")
        coordinator.setSeasonExpanded(first.path, expanded: true)
        coordinator.focusQueueItem(episodes[0])
        try require(coordinator.focusedQueueItemID == episodes[0].id, "first episode receives keyboard focus")
        try require(!coordinator.canMoveFocusedQueueItemUp, "first episode disables Move Up")
        try require(!coordinator.moveFocusedQueueItem(by: -1), "episode cannot move outside its season")
        coordinator.focusQueueItem(episodes[2])
        try require(coordinator.focusedQueueItemID == episodes[2].id, "last episode receives keyboard focus")
        try require(!coordinator.canMoveFocusedQueueItemDown, "last episode disables Move Down")
        coordinator.focusQueueItem(episodes[1])
        action(manager) { _ = coordinator.moveFocusedQueueItem(by: -1) }
        try require(
            coordinator.queueItems.filter { $0.seasonID == first.path }.first?.id == episodes[1].id,
            "episode moves inside season")
        manager.undo()
        let beforeRemoval = coordinator.queueItems
        action(manager) { coordinator.removeSeason(first.path) }
        try require(
            !coordinator.queueItems.contains { $0.seasonID == first.path }, "group removal removes its episodes")
        manager.undo()
        try require(coordinator.queueItems == beforeRemoval, "group Undo restores episode metadata and order")
        try require(FileManager.default.fileExists(atPath: episodes[0].path), "library removal preserves originals")
        coordinator.isStreaming = false
        coordinator.isPlaying = false
        coordinator.loadVideo(episodes[0].url, autoStart: false)
        coordinator.duration = 120
        coordinator.currentTime = 120
        coordinator.beginSyntheticPlaybackSessionForChecks()
        coordinator.airPlay.onPlaybackEnded?()
        try require(coordinator.selectedURL == episodes[1].url, "natural completion selects next grouped episode")
        try require(coordinator.playbackPowerIsActiveForChecks, "transition preserves sleep protection")
        coordinator.airPlay.onPlaybackEnded?()
        try require(coordinator.selectedURL == episodes[1].url, "duplicate completion does not skip an episode")
        try require(
            coordinator.queueItems.first { $0.id == episodes[0].id }?.watched == true,
            "natural completion persists watched state")
        coordinator.stop()
        // No actor yield occurs between loading, injected end and Stop: no probe,
        // preparation or receiver session is started by the completion fixture.
        try require(!coordinator.playbackPowerIsActiveForChecks, "Stop releases transition sleep protection")
        coordinator.loadVideo(episodes[0].url, autoStart: true)
        try require(coordinator.playbackPowerIsActiveForChecks, "automatic analysis prevents idle sleep")
        coordinator.airPlay.onPlaybackError?("Synthetic receiver failure during transition")
        try require(!coordinator.playbackPowerIsActiveForChecks, "receiver failure releases transition protection")
        coordinator.stop()
        coordinator.loadVideo(episodes[0].url, autoStart: true)
        let analysisDeadline = Date().addingTimeInterval(10)
        while coordinator.isAnalyzing, Date() < analysisDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try require(!coordinator.isAnalyzing && coordinator.hasError, "invalid episode analysis fails explicitly")
        try require(!coordinator.playbackPowerIsActiveForChecks, "analysis failure releases transition protection")
        coordinator.stop()
        try require(HistoryStore.loadQueue() == coordinator.queueItems, "season and progress state persisted")
        let cancelledFolder = root.appendingPathComponent("Cancelled season")
        let queuedFolder = root.appendingPathComponent("Queued season")
        for folder in [cancelledFolder, queuedFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: folder.appendingPathComponent("Episode 1.mkv"))
        }
        let beforeCancellation = coordinator.queueItems
        coordinator.handleURLs([cancelledFolder], analyzeFirst: false)
        coordinator.handleURLs([queuedFolder], analyzeFirst: false)
        coordinator.cancelLibraryImport()
        try await Task.sleep(for: .milliseconds(50))
        try require(
            !coordinator.isImportingLibrary && coordinator.queueItems == beforeCancellation
                && coordinator.libraryImportMessage == L10n.text("Importación cancelada"),
            "cancelling queued imports prevents delayed admission and retains existing items")
        coordinator.handleURLs([queuedFolder], analyzeFirst: false)
        let retryDeadline = ContinuousClock.now.advanced(by: .seconds(10))
        while coordinator.isImportingLibrary && ContinuousClock.now < retryDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try require(
            !coordinator.isImportingLibrary
                && coordinator.queueItems.filter { $0.seasonID == queuedFolder.path }.count == 1
                && !coordinator.queueItems.contains { $0.seasonID == cancelledFolder.path },
            "new import succeeds after cancellation without reviving the abandoned queue")
        let vanishedFolder = root.appendingPathComponent("Vanished season")
        try FileManager.default.createDirectory(at: vanishedFolder, withIntermediateDirectories: true)
        coordinator.handleURLs([vanishedFolder], analyzeFirst: false)
        try FileManager.default.removeItem(at: vanishedFolder)
        let vanishedDeadline = ContinuousClock.now.advanced(by: .seconds(10))
        while coordinator.isImportingLibrary && ContinuousClock.now < vanishedDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try require(
            !coordinator.isImportingLibrary && !coordinator.libraryImportIssues.isEmpty,
            "folder disappearing before its scan is reported, not silently skipped")
    }

    @MainActor
    private static func verifyNativeSeasonDrag(_ coordinator: StreamCoordinator, manager: UndoManager) throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 2000),
            styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let outline = NSOutlineView(frame: window.contentView!.bounds)
        outline.addTableColumn(NSTableColumn(identifier: .init("Library")))
        window.contentView = outline
        let adapter = NativeSeasonOutline.Coordinator(coordinator)
        outline.dataSource = adapter
        outline.delegate = adapter
        adapter.refresh(outline)
        let rootCount = adapter.outlineView(outline, numberOfChildrenOfItem: nil)
        let group = (0..<rootCount).map { adapter.outlineView(outline, child: $0, ofItem: nil) }
            .first { adapter.outlineView(outline, isItemExpandable: $0) }
        guard let group else { throw Failure(message: "native season root missing") }
        outline.expandItem(group)
        let source = adapter.outlineView(outline, child: 1, ofItem: group)
        let target = adapter.outlineView(outline, child: 0, ofItem: group)
        guard let cell = adapter.outlineView(outline, viewFor: nil, item: source) as? NSTableCellView else {
            throw Failure(message: "native cell missing")
        }
        try require(!cell.draggingImageComponents.isEmpty, "native cell provides a drag image")
        let pasteboard = NSPasteboard(name: .init("LibrarySeasonDrag-\(UUID())"))
        defer { pasteboard.releaseGlobally() }
        guard let writer = adapter.outlineView(outline, pasteboardWriterForItem: source),
            pasteboard.writeObjects([writer])
        else { throw Failure(message: "native drag writer failed") }
        let targetFrame = outline.rect(ofRow: outline.row(forItem: target))
        let location = outline.convert(
            NSPoint(x: 100, y: targetFrame.minY + targetFrame.height * 0.25), to: nil)
        let dragging = SeasonDraggingFixture(
            source: outline, pasteboard: pasteboard, window: window, location: location)
        try require(
            adapter.outlineView(outline, validateDrop: dragging, proposedItem: target, proposedChildIndex: -1) == .move,
            "native drop on the upper half of an episode accepts insertion")
        let original = coordinator.queueItems
        var accepted = false
        action(manager) {
            accepted = adapter.outlineView(outline, acceptDrop: dragging, item: target, childIndex: -1)
        }
        try require(accepted && coordinator.queueItems != original, "native episode drop changes order")
        manager.undo()
        try require(coordinator.queueItems == original, "native episode drop Undo restores order")
        guard let sourceID = pasteboard.string(forType: NativeSeasonOutline.Coordinator.dragType),
            let sourceSeason = original.first(where: { $0.id == sourceID })?.seasonID
        else { throw Failure(message: "native episode identity missing") }
        adapter.refresh(outline)
        outline.expandItem(group)
        let last = adapter.outlineView(outline, child: 2, ofItem: group)
        let lastFrame = outline.rect(ofRow: outline.row(forItem: last))
        let lowerLocation = outline.convert(
            NSPoint(x: 100, y: lastFrame.minY + lastFrame.height * 0.75), to: nil)
        let lowerDrop = SeasonDraggingFixture(
            source: outline, pasteboard: pasteboard, window: window, location: lowerLocation)
        try require(
            adapter.outlineView(outline, validateDrop: lowerDrop, proposedItem: last, proposedChildIndex: -1) == .move,
            "native drop on lower half of final episode accepts insertion")
        action(manager) {
            accepted = adapter.outlineView(outline, acceptDrop: lowerDrop, item: last, childIndex: -1)
        }
        try require(
            accepted && coordinator.queueItems.filter { $0.seasonID == sourceSeason }.last?.id == sourceID,
            "native final-row drop moves episode to the end of its season")
        manager.undo()
        try require(coordinator.queueItems == original, "native final-row drop Undo restores order")
        adapter.refresh(outline)
        let groupIndex = (0..<rootCount).first {
            adapter.outlineView(outline, child: $0, ofItem: nil) as AnyObject === group as AnyObject
        }
        guard let groupIndex else { throw Failure(message: "native group index missing") }
        try require(
            adapter.outlineView(
                outline, validateDrop: dragging, proposedItem: nil, proposedChildIndex: groupIndex + 1) == .move,
            "root boundary after a season accepts its last episode insertion")
        if let otherGroup = (0..<rootCount).map({ adapter.outlineView(outline, child: $0, ofItem: nil) })
            .first(where: {
                adapter.outlineView(outline, isItemExpandable: $0) && $0 as AnyObject !== group as AnyObject
            })
        {
            try require(
                adapter.outlineView(
                    outline, validateDrop: dragging, proposedItem: otherGroup, proposedChildIndex: 0
                ).isEmpty,
                "native episode drop cannot reparent into another season")
        } else {
            throw Failure(message: "second native season missing")
        }
        pasteboard.clearContents()
        guard let groupWriter = adapter.outlineView(outline, pasteboardWriterForItem: group),
            pasteboard.writeObjects([groupWriter])
        else { throw Failure(message: "native season writer failed") }
        try require(
            adapter.outlineView(outline, validateDrop: dragging, proposedItem: nil, proposedChildIndex: 0) == .move,
            "native season drop accepts root insertion")
        action(manager) {
            accepted = adapter.outlineView(outline, acceptDrop: dragging, item: nil, childIndex: 0)
        }
        try require(
            accepted && coordinator.queueItems.first?.seasonID == sourceSeason,
            "native group drop moves its episodes together")
        manager.undo()
        try require(coordinator.queueItems == original, "native group drop Undo restores order")
        adapter.refresh(outline)
        outline.expandItem(group)
        guard let firstMenu = adapter.menu(outline.row(forItem: target)) else {
            throw Failure(message: "native episode menu missing")
        }
        firstMenu.update()
        try require(
            firstMenu.items.first { $0.title == L10n.text("Mover arriba") }?.isEnabled == false,
            "native first-episode context menu disables Move Up")

        guard let seasonMenu = adapter.menu(outline.row(forItem: group)) else {
            throw Failure(message: "native season menu missing")
        }
        try require(
            coordinator.focusedQueueItemID == nil && coordinator.focusedQueueSeasonID == sourceSeason,
            "native season selection is shared with menu commands without selecting an episode")
        try require(
            coordinator.canMoveFocusedQueueItemUp == (groupIndex > 0)
                && coordinator.canMoveFocusedQueueItemDown == (groupIndex + 1 < rootCount)
                && seasonMenu.items.first { $0.title == L10n.text("Mover arriba") }?.isEnabled
                    == coordinator.canMoveFocusedQueueItemUp
                && seasonMenu.items.first { $0.title == L10n.text("Mover abajo") }?.isEnabled
                    == coordinator.canMoveFocusedQueueItemDown,
            "main menu and native context menu share season movement availability")
        let direction = groupIndex > 0 ? -1 : 1
        var moved = false
        action(manager) { moved = coordinator.moveFocusedQueueItem(by: direction) }
        try require(moved && coordinator.queueItems != original, "main-menu action moves the complete season")
        manager.undo()
        try require(
            coordinator.queueItems == original && coordinator.focusedQueueSeasonID == sourceSeason,
            "season move Undo restores order and selection")
        action(manager) { coordinator.removeSeason(sourceSeason) }
        try require(coordinator.focusedQueueSeasonID == nil, "removing a selected season clears focus")
        manager.undo()
        try require(
            coordinator.queueItems == original && coordinator.focusedQueueSeasonID == sourceSeason,
            "season removal Undo restores group selection")
        adapter.refresh(outline)
        outline.selectRowIndexes(IndexSet(integer: outline.row(forItem: target)), byExtendingSelection: false)
        try require(coordinator.focusedQueueItemID != nil, "collapse fixture selects a visible episode first")
        outline.collapseItem(group)
        adapter.refresh(outline)
        try require(
            coordinator.focusedQueueSeasonID == sourceSeason
                && outline.item(atRow: outline.selectedRow) as AnyObject? === group as AnyObject,
            "collapsing a selected episode returns selection to its season")
        outline.deselectAll(nil)
        try require(
            coordinator.focusedQueueItemID == nil && coordinator.focusedQueueSeasonID == nil,
            "native deselection clears shared selection")
        adapter.refresh(outline)
        try require(outline.selectedRow == -1, "refresh does not resurrect a deselected row")
    }

    @MainActor
    private static func checkReceiverPresentation() throws {
        let demo = StreamCoordinator(libraryRecovery: nil)
        let controller = demo.airPlay
        let mac = AirPlayDevice(
            id: "test", name: "Studio", address: "", port: 0, model: "Mac", osVersion: "27",
            protocolVersion: "AirPlay 2", pairing: "Optional", requiresPassword: false)
        controller.simulateDiscovery([mac])
        let earlyFailure = controller.failureGuidance(for: "not authenticated", reason: nil)
        let refused = controller.failureGuidance(for: "request failed", reason: "playbackRejected")
        let timeout = controller.failureGuidance(for: "request failed", reason: "timeout")
        let connection = controller.failureGuidance(for: "request failed", reason: "connectionFailed")
        let loss = controller.failureGuidance(
            for: "request failed", reason: "connectionFailed", duringPlayback: true)
        let messages = [earlyFailure, refused, timeout, connection, loss]
        try require(
            Set(messages).count == messages.count
                && messages.allSatisfy { $0.contains(mac.name) && !$0.contains("Apple TV") }
                && !mac.detail.contains("tvOS") && !controller.requiresPairing && !controller.isPairingPresented
                && !controller.isSessionActive,
            "receiving a message does not turn a Mac into an Apple TV or ask it to pair")
        demo.reportPackagingProgress(seconds: 0, duration: 0)
        try require(demo.preparationProgress == 0, "no time estimate before packaging measurements")
        demo.reportPackagingProgress(seconds: 60, duration: 120)
        let first = demo.preparationProgress
        let detail = demo.detail
        demo.reportPackagingProgress(seconds: 58, duration: 120)
        demo.reportPackagingProgress(seconds: .nan, duration: 120)
        try require(
            first > 0 && first < 1 && demo.preparationProgress == first && demo.detail == detail,
            "late or invalid packaging samples cannot rewind progress")
        demo.reportPackagingProgress(seconds: 121, duration: 120)
        try require(demo.preparationProgress > first && demo.preparationProgress < 1, "packaging is not playback")
        demo.preparationProgress = 0.96
        demo.status = "validation"
        demo.reportPackagingProgress(seconds: 120, duration: 120)
        try require(
            demo.status == "validation" && demo.preparationProgress == 0.96,
            "a late sample must not overwrite verification")
    }

    @MainActor
    private static func checkDiscoveryStart() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let coordinator = StreamCoordinator(libraryRecovery: nil)
        func media(_ codec: String) -> MediaProbe {
            MediaProbe(
                duration: 90, fileSize: nil, bitRate: nil, videoStreamIndex: 0,
                videoCodec: codec, videoProfile: nil, videoLevel: nil, hevcCodecIdentifier: nil,
                width: 320, height: 180, frameRate: "24", colorTransfer: nil,
                isDolbyVision: false, dolbyVisionProfile: nil, dolbyVisionLevel: nil,
                dolbyVisionCompatibilityID: nil, audioTracks: [], subtitleTracks: [], chapters: [])
        }
        for codec in ["av1", "vp9", "mpeg2video", "unknown"] {
            let blocked = StreamCoordinator(libraryRecovery: nil)
            blocked.airPlay.simulateDiscovery(nil)
            blocked.setSyntheticMediaForChecks(media(codec), url: file)
            blocked.togglePlayback()
            blocked.start()
            try require(
                blocked.hasError && blocked.unsupportedVideoCodec == codec && blocked.probeInfo == nil
                    && !blocked.commandAvailability.canTogglePlayback && !blocked.commandAvailability.canEditTracks
                    && !blocked.playbackStartPending && blocked.discoveryStartTime == nil
                    && !blocked.playbackPowerIsActiveForChecks && blocked.diagnosticPlaybackRoute == "not prepared"
                    && blocked.videoPlan == L10n.text(blocked.status),
                "Reject unsupported video before offering Play or waiting for AirPlay")
            blocked.stop()
        }
        let info = media("h264")
        coordinator.setSyntheticMediaForChecks(info, url: file)
        let controller = coordinator.airPlay
        let devices = ["A", "B"].map {
            AirPlayDevice(
                id: $0, name: $0, address: "", port: 0, model: "", osVersion: "",
                protocolVersion: "", pairing: "", requiresPassword: false)
        }
        controller.simulateDiscovery(nil)
        coordinator.start(at: 12)
        coordinator.start(at: 0)
        try require(
            coordinator.isWaitingToStart && !coordinator.isPreparing && coordinator.discoveryStartTime == 12
                && !coordinator.commandAvailability.canTogglePlayback,
            "Play waits separately from preparation and duplicate Play cannot overwrite the position")
        controller.simulateDiscovery([])
        try require(
            coordinator.discoveryNeedsRetry && coordinator.discoveryStartTime == 12
                && coordinator.commandAvailability.canStop,
            "An empty scan offers retry without dropping the original position")
        coordinator.stop()
        controller.simulateDiscovery(devices)
        try require(!coordinator.isPreparing && !coordinator.hasError, "Stop discards pending Play")
        coordinator.start(at: 12)
        try require(
            controller.selectedDevice == nil && coordinator.status == "Elige un destino AirPlay",
            "Ambiguous receiver waits for a choice")
        // The missing-file guard proves handoff without ever starting a real stream.
        try FileManager.default.removeItem(at: file)
        await controller.selectDevice("B")
        try require(
            !coordinator.isPreparing && coordinator.status == "No se encuentra el archivo",
            "Choosing resumes the original Play")
        coordinator.status = "idle"
        controller.simulateDiscovery(devices)
        try require(
            coordinator.status == "idle" && controller.selectedDeviceID == "B", "Consumed Play cannot fire twice")
        try require(
            coordinator.probeInfo == nil && !coordinator.commandAvailability.canTogglePlayback
                && coordinator.unavailableLibraryPaths.contains(file.path), "Loss during discovery retires the probe")
        controller.simulateDiscovery([])
        try Data().write(to: file)
        // The recreated file needs a fresh probe before the independent retry case.
        coordinator.setSyntheticMediaForChecks(info, url: file)
        controller.simulateDiscovery(nil)
        coordinator.start(at: 24)
        controller.simulateDiscovery([])
        coordinator.retryDiscovery()
        try require(
            !coordinator.discoveryNeedsRetry && coordinator.status == "Buscando destinos AirPlay…"
                && coordinator.discoveryStartTime == 24,
            "Retry returns to searching with the same request")
        try FileManager.default.removeItem(at: file)
        controller.simulateDiscovery([devices[0]])
        try require(
            controller.selectedDeviceID == "A" && coordinator.status == "No se encuentra el archivo",
            "One receiver resumes without a second Play")
    }

    @MainActor private static func checkRemoteResultSize(_ snapshot: RemotePlaybackControl.Snapshot) throws {
        struct Delivery: Decodable {
            let operationID: UUID
            let deliveryID: UUID
            let result: RemoteCommandGateway.Response
        }
        let operation = UUID()
        let delivery = UUID()
        func body(_ padding: Int, tracks: Bool = false) throws -> Data {
            let title = "海 / \"🎬\" " + String(repeating: "a", count: padding)
            let candidate = RemoteLibraryIndex.Item(
                id: UUID(), title: title, seasonID: nil, seasonTitle: nil, watched: false, position: 0)
            let other = RemoteLibraryIndex.Item(
                id: UUID(), title: "Test", seasonID: nil, seasonTitle: nil, watched: false, position: 0)
            let track = RemotePlaybackControl.Track(
                id: "track", kind: "audio", language: "eng", title: title, codec: "aac", selected: true)
            return try PrivateRemoteClient.encodedResult(
                .init(
                    operationID: operation, disposition: "result", code: nil, snapshot: snapshot,
                    items: tracks ? nil : [candidate, other], tracks: tracks ? [track] : nil,
                    receivers: nil, preferences: nil),
                deliveryID: delivery)
        }
        let decoder = JSONDecoder()
        let padding = 65_536 - (try body(0)).count
        let valid = try body(padding)
        let full = try decoder.decode(Delivery.self, from: valid)
        try require(
            valid.count == 65_536 && full.result.items?.count == 2,
            "Keep both candidates in the largest complete response")
        for tracks in [false, true] {
            let reply = try decoder.decode(Delivery.self, from: body(tracks ? 70_000 : padding + 1, tracks: tracks))
            try require(
                reply.operationID == operation && reply.deliveryID == delivery && reply.result.operationID == operation
                    && reply.result.snapshot.sessionID == snapshot.sessionID && reply.result.disposition == "rejected"
                    && reply.result.code == (tracks ? "result_too_large" : "search_too_broad")
                    && reply.result.items == nil && reply.result.tracks == nil,
                "Large replies must remain correlated and cannot masquerade as partial results")
        }
    }

    @MainActor
    private static func checkUnchangedRemoteSettings() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        HistoryStore.saveQueue([
            QueueMediaItem(path: file.path, title: "Coast"),
            QueueMediaItem(path: file.deletingLastPathComponent().path, title: "Replaced"),
        ])
        let coordinator = StreamCoordinator(libraryRecovery: nil)
        let audio = AudioTrack(
            streamIndex: 1, codec: "aac", profile: nil, channels: 2,
            channelLayout: "stereo", language: "eng", title: nil, isDefault: true)
        coordinator.setSyntheticMediaForChecks(
            MediaProbe(
                duration: 120, fileSize: nil, bitRate: nil, videoStreamIndex: 0,
                videoCodec: "h264", videoProfile: nil, videoLevel: nil, hevcCodecIdentifier: nil,
                width: 1280, height: 720, frameRate: "24/1", colorTransfer: nil,
                isDolbyVision: false, dolbyVisionProfile: nil, dolbyVisionLevel: nil,
                dolbyVisionCompatibilityID: nil, audioTracks: [audio], subtitleTracks: [], chapters: []),
            url: file)
        coordinator.selectedAudioID = audio.id
        let key = Data(repeating: 12, count: 32)
        let control = RemotePlaybackControl(coordinator: coordinator, installationKey: key)
        try checkRemoteResultSize(control.snapshot())
        let installation = UUID()
        let gateway = try RemoteCommandGateway(coordinator: coordinator, installationID: installation, key: key)
        let cipher = try RemoteCommandCipher(key: key, installationID: installation)
        coordinator.beginSyntheticPlaybackSessionForChecks()
        defer { coordinator.stop() }
        coordinator.status = "Keep playback status"
        let session = coordinator.remoteControlSessionID
        for command in [
            RemoteCommand.selectTracks(audioID: nil, subtitleID: nil),
            .selectTracks(audioID: control.tracks()[0].id, subtitleID: nil),
            .synchronize(audio: 0, subtitles: 0),
        ] {
            let now = Date()
            let operation = UUID()
            let envelope = try cipher.seal(
                .init(
                    operationID: operation, sessionID: session,
                    expiresAt: now.addingTimeInterval(30), command: command))
            let response = try gateway.receive(envelope, now: now)
            try require(response.code == "completed_locally", "unchanged settings finish without receiver work")
            try require(
                coordinator.isStreaming && coordinator.remoteControlSessionID == session,
                "unchanged settings preserve playback session")
            try require(coordinator.status == "Keep playback status", "unchanged settings preserve status")
            let cancellation = try cipher.seal(
                .init(
                    operationID: UUID(), sessionID: session, expiresAt: now.addingTimeInterval(30),
                    command: .cancelOperation(id: operation)))
            let cancelled = try gateway.receive(cancellation, now: now)
            try require(cancelled.code == "operation_not_cancellable", "no-op cannot own playback cancellation")
        }
        // A live edit owns its own prompt, not the stream, and an update
        // from the previous audio cannot confirm the rejected new track.
        let dts = AudioTrack(
            streamIndex: 2, codec: "dts", profile: nil, channels: 6,
            channelLayout: "5.1", language: "eng", title: nil, isDefault: false)
        coordinator.audioTracks.append(dts)
        let select = RemoteCommand.selectTracks(audioID: control.tracks()[1].id, subtitleID: nil)
        let active = coordinator.timelineSessionID
        let now = Date()
        func send(_ command: RemoteCommand) throws -> RemoteCommandGateway.Response {
            let bytes = try cipher.seal(
                .init(
                    operationID: UUID(), sessionID: coordinator.remoteControlSessionID,
                    expiresAt: now.addingTimeInterval(30), command: command))
            return try gateway.receive(bytes, now: now)
        }
        // A second Play can arrive before the first receiver sample. It
        // does not acquire the right to stop an already running movie.
        coordinator.isPlaying = true
        let first = try control.search("Coast")[0]
        let play = RemoteCommand.play(itemID: first.id, fromBeginning: false)
        let repeated = try send(play)
        let ignored = try send(.cancelOperation(id: repeated.operationID))
        try require(
            repeated.code == "completed_locally" && ignored.code == "operation_not_cancellable"
                && coordinator.timelineSessionID == active, "A repeated Play cannot stop an existing stream")
        let folderInstead = try send(.next)
        try require(
            folderInstead.code == "missingItem" && coordinator.timelineSessionID == active,
            "The next path must still be a regular file")
        let offline = try send(select)
        try require(
            offline.code == "unavailable" && !coordinator.showConversionAlert && !coordinator.hasError
                && coordinator.selectedAudio == audio && coordinator.timelineSessionID == active,
            "An unavailable destination cannot start a silent edit or prompt for conversion")
        let receiver = AirPlayDevice(
            id: "local", name: "Synthetic", address: "", port: 0, model: "", osVersion: "",
            protocolVersion: "", pairing: "", requiresPassword: false)
        coordinator.network.simulateReadyForChecks()
        coordinator.airPlay.simulateDiscovery([receiver])
        let pending = try send(select)
        try require(pending.snapshot.awaitingConversion, "incompatible switch asks for permission")
        let cancel = try send(.cancelOperation(id: pending.operationID))
        try require(
            cancel.code == "cancelled_locally" && !coordinator.showConversionAlert
                && coordinator.timelineSessionID == active && coordinator.selectedAudio == audio,
            "cancelling an edit must preserve the playing movie")
        let rejected = try send(select)
        coordinator.airPlay.onReceiverPlaybackUpdate?(
            .init(at: now.addingTimeInterval(0.1), position: 15, duration: 120, playing: true))
        coordinator.cancelAudioConversion()
        let status = try send(.operation(id: rejected.operationID))
        try require(status.code == "declined", "old track activity cannot confirm a declined edit")
        let superseded = try send(select)
        coordinator.cancelAudioConversion()
        coordinator.applyTrackSettings(TrackSettings(audioID: dts.id, subtitleID: nil))
        let replacement = coordinator.remoteConversionDecisionID
        let late = try send(.cancelOperation(id: superseded.operationID))
        try require(
            late.code == "operation_not_cancellable" && replacement != nil
                && coordinator.remoteConversionDecisionID == replacement && coordinator.timelineSessionID == active,
            "a stale edit cannot cancel a later local prompt")
        coordinator.cancelAudioConversion()

        coordinator.isPlaying = false
        var resumed: RemoteCommandGateway.Response?
        let commands = try coordinator.airPlay.captureCommandsForChecks { resumed = try? send(play) }
        guard let resumed else { throw Failure(message: "No response to resume") }
        let message = try JSONSerialization.jsonObject(with: commands) as? [String: String]
        coordinator.airPlay.onReceiverPlaybackUpdate?(
            .init(at: now.addingTimeInterval(0.2), position: 15.1, duration: 120, playing: true))
        let confirmation = try send(.operation(id: resumed.operationID))
        try require(
            message?["command"] == "resume" && confirmation.code == "receiver_confirmed",
            "A new Play must not report a declined edit when the paused movie resumes")

        // A real idle change still applies, and explicitly selecting an audio
        // track still resets its output to Original rather than hiding conversion.
        coordinator.isStreaming = false
        coordinator.audioOutputMode = .stereo
        let changed = try control.dispatch(
            .selectTracks(audioID: control.tracks()[0].id, subtitleID: nil), sessionID: session)
        try require(changed && coordinator.audioOutputMode == .original, "output-mode change is not a no-op")
        let synchronized = try control.dispatch(.synchronize(audio: 0.25, subtitles: -0.5), sessionID: session)
        try require(
            synchronized && coordinator.audioDelay == 0.25 && coordinator.subtitleDelay == -0.5,
            "real synchronization change is applied")
        var preparations = 0
        coordinator.captureHLSRequestForChecks = { _, _, _, _ in preparations += 1 }
        let start = try send(play)
        let duplicate = try send(play)
        try require(
            duplicate.code == "completed_locally" && preparations == 1, "A retry shares the original preparation")
        let cancelled = try send(.cancelOperation(id: start.operationID))
        try require(
            cancelled.code == "cancelled_locally" && !coordinator.isPreparing,
            "Cancellation belongs to the command that actually started preparation")
        let retry = try send(play)
        coordinator.airPlay.onPlaybackError?("Synthetic failure")
        coordinator.togglePlayback()
        let obsolete = try send(.cancelOperation(id: retry.operationID))
        try require(
            obsolete.code == "operation_not_cancellable" && preparations == 3 && coordinator.isPreparing,
            "An old attempt cannot cancel a new local retry of the same movie")
        coordinator.isPreparing = false
        coordinator.isStreaming = true
        coordinator.isPlaying = true
        let liveEdit = try send(.synchronize(audio: 0.5, subtitles: 0.5))
        try require(coordinator.isPreparing && preparations == 4, "Edit did begin a new preparation")
        coordinator.isPreparing = false
        coordinator.isStreaming = true
        coordinator.airPlay.onPlaybackUpdate?(17, 120, false)
        coordinator.airPlay.onReceiverPlaybackUpdate?(
            .init(at: now.addingTimeInterval(0.5), position: 17, duration: 120, playing: false))
        let paused = try send(.cancelOperation(id: liveEdit.operationID))
        try require(
            paused.code == "operation_not_cancellable" && coordinator.isStreaming && !coordinator.isPlaying,
            "Cancelling a completed preparation is not Stop, even if the receiver is paused")
        print("Remote settings: unchanged requests preserve playback; real changes and cancellation ownership: OK")
    }

    @MainActor
    private static func action(_ manager: UndoManager, _ operation: () -> Void) {
        manager.beginUndoGrouping()
        operation()
        manager.endUndoGrouping()
    }

    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw Failure(message: message) }
    }

    private struct Failure: Error { let message: String }
}

@MainActor
private final class QueueWriteProbe: NSObject {
    private var last = UserDefaults.standard.data(forKey: HistoryStore.queueKey)
    private(set) var writes = 0
    @objc func changed(_: Notification) {
        let data = UserDefaults.standard.data(forKey: HistoryStore.queueKey)
        guard data != last else { return }
        last = data
        writes += 1
    }
}

@MainActor
private final class PlaylistReloadProbe: NSOutlineView {
    var reloads = 0
    override func reloadData() {
        reloads += 1
        super.reloadData()
    }
}

@MainActor
private final class SeasonDraggingFixture: NSObject, NSDraggingInfo {
    let draggingDestinationWindow: NSWindow?
    let draggingSourceOperationMask: NSDragOperation = .move
    let draggingLocation: NSPoint
    let draggedImageLocation: NSPoint = .zero
    nonisolated var draggedImage: NSImage? { nil }
    let draggingPasteboard: NSPasteboard
    let draggingSource: Any?
    let draggingSequenceNumber = 1
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    let springLoadingHighlight: NSSpringLoadingHighlight = .none

    init(source: NSOutlineView, pasteboard: NSPasteboard, window: NSWindow, location: NSPoint) {
        draggingSource = source
        draggingPasteboard = pasteboard
        draggingDestinationWindow = window
        draggingLocation = location
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    nonisolated override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions, for view: NSView?, classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}
