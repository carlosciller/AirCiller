import Foundation

enum SeasonContinuationCoordinatorCheck {
    @MainActor static func run() throws {
        let defaults = UserDefaults.standard
        let keys = [HistoryStore.queueKey, HistoryStore.recentKey, HistoryStore.seasonsKey]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SeasonContinue-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let firstURL = directory.appendingPathComponent("Episode 10.mkv")
        let secondURL = directory.appendingPathComponent("Episode 2.mkv")
        try Data().write(to: firstURL)
        try Data().write(to: secondURL)
        let season = SeasonFolder(path: directory.path, title: "Season One", isExpanded: false)
        let first = QueueMediaItem(
            path: firstURL.path, title: "Episode 10", seasonID: season.id, lastPosition: 7, duration: 100, watched: true
        )
        let second = QueueMediaItem(
            path: secondURL.path, title: "Episode 2", seasonID: season.id, lastPosition: 42, duration: 100)
        HistoryStore.saveQueue([first, second])
        HistoryStore.saveSeasons([season])
        HistoryStore.saveRecent([])
        let coordinator = StreamCoordinator(libraryRecovery: nil)
        defer { coordinator.stop() }
        coordinator.focusQueueSeason(season.id)
        precondition(
            coordinator.selectedURL == nil && !coordinator.isAnalyzing, "Focusing a season must not load media")
        precondition(coordinator.continuation(forSeason: season.id)?.item.id == second.id)
        precondition(coordinator.continuation(forSeason: season.id)?.position == 42)
        precondition(coordinator.seasonPreview?.target?.item.id == second.id)
        precondition(
            !coordinator.continueSeason(season.id, expecting: first.id), "A stale action must not switch episodes")
        precondition(!coordinator.continueSeason("missing-season"))
        coordinator.isPreparing = true
        precondition(!coordinator.canContinueSeason && !coordinator.continueSeason(season.id))
        precondition(coordinator.selectedURL == nil)
        coordinator.isPreparing = false
        coordinator.showConversionAlert = true
        precondition(
            !coordinator.continueSeason(season.id) && coordinator.showConversionAlert,
            "Continuation must not replace a pending audio decision")
        coordinator.showConversionAlert = false
        precondition(coordinator.continueSeason(season.id))
        precondition(coordinator.selectedURL == secondURL && coordinator.currentTime == 42 && coordinator.isAnalyzing)
        precondition(
            coordinator.queueItems == [first, second], "Explicit continuation must preserve order and watched state")
        precondition(!coordinator.continueSeason(season.id), "Do not duplicate an in-flight load")
        coordinator.stop()
        coordinator.isStreaming = true
        coordinator.isPlaying = true
        let sessionID = coordinator.remoteControlSessionID
        precondition(coordinator.continueSeason(season.id))
        precondition(
            coordinator.remoteControlSessionID == sessionID && !coordinator.isAnalyzing,
            "Continuing the active playing episode must not restart it")
        coordinator.focusQueueSeason(season.id)
        let recent = RecentMediaItem(
            path: second.path, title: second.title, lastOpened: Date(), lastPosition: 9, duration: 100)
        for playing in [true, false] {
            coordinator.isPlaying = playing
            precondition(coordinator.seasonPreview == nil, "Only the player shows the active episode's position")
            let data = try coordinator.airPlay.captureCommandsForChecks {
                coordinator.playQueueItem(second)
                coordinator.playRecent(recent)
            }
            let commands = try data.split(separator: 10).map {
                try JSONDecoder().decode([String: String].self, from: $0)["command"]
            }
            precondition(commands == (playing ? [] : ["resume", "resume"]), "Play must never become Pause or Stop")
            precondition(
                coordinator.isStreaming && coordinator.remoteControlSessionID == sessionID && !coordinator.isAnalyzing,
                "Play on the current row must keep the session")
        }
        coordinator.setWatched(first, watched: false)
        precondition(coordinator.seasonPreview?.target?.item.id == first.id)
        coordinator.setWatched(first, watched: true)
        coordinator.playQueueItemFromBeginning(second)
        precondition(coordinator.currentTime == 0 && coordinator.isAnalyzing && !coordinator.isStreaming)
        coordinator.stop()
        coordinator.setWatched(second, watched: true)
        precondition(coordinator.continuation(forSeason: season.id) == nil && !coordinator.continueSeason(season.id))
        coordinator.setWatched(first, watched: false)
        try FileManager.default.removeItem(at: firstURL)
        precondition(coordinator.continuation(forSeason: season.id)?.item.id == first.id)
        // The explicit action opens the existing native Locate/Cancel alert.
        // Exercise that interaction in native QA, not a headless modal loop.
        precondition(!HistoryStore.isAvailable(firstURL))
        precondition(coordinator.selectedURL == secondURL)
        var pending = first
        pending.watched = false
        try checkUnavailableSuccessor(first: second, next: pending)
        print(
            "Continue Season coordinator: selection, busy guard, exact load/resume, active session, completion and missing-file target: OK"
        )
    }

    @MainActor private static func checkUnavailableSuccessor(first: QueueMediaItem, next: QueueMediaItem) throws {
        let audio = AudioTrack(
            streamIndex: 1, codec: "eac3", profile: nil, channels: 6, channelLayout: "5.1",
            language: "eng", title: nil, isDefault: true)
        let subtitle = SubtitleTrack(
            streamIndex: 2, codec: "subrip", language: "spa", title: nil, isDefault: false,
            isForced: false, isHearingImpaired: false, externalPath: nil)
        let info = MediaProbe(
            duration: 100, fileSize: nil, bitRate: nil, videoStreamIndex: 0,
            videoCodec: "hevc", videoProfile: "Main 10", videoLevel: nil, hevcCodecIdentifier: "hvc1",
            width: 3840, height: 2160, frameRate: "24", colorTransfer: "smpte2084",
            isDolbyVision: false, dolbyVisionProfile: nil, dolbyVisionLevel: nil,
            dolbyVisionCompatibilityID: nil, audioTracks: [audio], subtitleTracks: [subtitle], chapters: [])
        for direct in [true, false] {
            HistoryStore.saveQueue([first, next])
            if let id = first.seasonID {
                HistoryStore.saveSeasons([SeasonFolder(path: id, title: "Season", isExpanded: true)])
            }
            HistoryStore.saveRecent([])
            let model = StreamCoordinator(libraryRecovery: nil)
            model.setSyntheticMediaForChecks(info, url: first.url)
            if direct { model.focusQueueItem(first) } else { model.focusQueueSeason(first.seasonID!) }
            model.duration = info.duration
            model.selectedAudioID = audio.id
            model.selectedSubtitleID = direct ? subtitle.id : nil
            precondition(model.diagnosticPlaybackRoute.hasPrefix(direct ? "direct MP4" : "HLS"))
            model.beginSyntheticPlaybackSessionForChecks()
            let formerSession = model.remoteControlSessionID
            model.airPlay.onPlaybackEnded?()
            precondition(model.hasError && model.unavailableSessionItem == next && model.selectedURL == next.url)
            precondition(direct ? model.focusedQueueItemID == next.id : model.focusedQueueSeasonID == first.seasonID)
            precondition(model.unavailableSelection == nil, "Show one Locate action for a missing successor")
            precondition(!model.isStreaming && !model.playbackPowerIsActiveForChecks && !model.isAnalyzing)
            precondition(model.remoteControlSessionID != formerSession && !model.commandAvailability.canTogglePlayback)
            precondition(model.audioTracks.isEmpty && model.subtitleTracks.isEmpty && model.probeInfo == nil)
            precondition(model.queueItems.first?.watched == true && model.queueItems.last == next)
            precondition(model.currentTime == next.lastPosition && model.recentItems.map(\.id) == [first.id])
            model.reanalyzeSelection(first.url)
            precondition(!model.isAnalyzing, "A stale button must never reload the previous file")
            try Data().write(to: next.url)
            defer { try? FileManager.default.removeItem(at: next.url) }
            model.reanalyzeSelection(next.url)
            precondition(model.isAnalyzing && model.currentTime == next.lastPosition && !model.hasError)
            precondition(model.unavailableSessionItem == nil && !model.unavailableLibraryPaths.contains(next.id))
            model.stop()
        }
    }
}
