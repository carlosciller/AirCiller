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
        try checkLibraryPlayback(first: second, next: pending)
        print(
            "Continue Season coordinator: selection, busy guard, exact load/resume, active session, completion and missing-file target: OK"
        )
    }

    @MainActor private static func checkLibraryPlayback(first: QueueMediaItem, next: QueueMediaItem) throws {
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
        try checkPreparedRow(first, info: info)
        checkConversionScope(first, info: info)
        checkLiveTrackDecision(first, info: info)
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
            precondition(model.diagnosticPlaybackRoute.hasSuffix("(planned)"))
            let prepared = PreparedPlaybackInformation(
                route: direct ? .directMP4 : .hls, audio: audio, outputMode: .original,
                subtitle: direct ? subtitle : nil)
            model.beginSyntheticPlaybackSessionForChecks(preparedInformation: prepared)
            model.selectedSubtitleID = direct ? nil : subtitle.id
            model.audioOutputMode = .stereo
            precondition(model.diagnosticPlaybackRoute == prepared.route.diagnosticName + " (prepared on this Mac)")
            precondition(model.diagnosticTracks.outputMode == .original)
            precondition(model.diagnosticTracks.audioCodec == audio.codec)
            precondition(model.diagnosticTracks.subtitleCodec == (direct ? subtitle.codec : nil))
            model.selectedSubtitleID = direct ? subtitle.id : nil
            model.audioOutputMode = .original
            let formerSession = model.remoteControlSessionID
            model.airPlay.onPlaybackEnded?()
            precondition(model.hasError && model.unavailableSessionItem == next && model.selectedURL == next.url)
            precondition(direct ? model.focusedQueueItemID == next.id : model.focusedQueueSeasonID == first.seasonID)
            precondition(model.unavailableSelection == nil, "Show one Locate action for a missing successor")
            precondition(!model.isStreaming && !model.playbackPowerIsActiveForChecks && !model.isAnalyzing)
            precondition(model.remoteControlSessionID != formerSession && !model.commandAvailability.canTogglePlayback)
            precondition(model.audioTracks.isEmpty && model.subtitleTracks.isEmpty && model.probeInfo == nil)
            precondition(model.diagnosticPlaybackRoute == "not prepared" && model.diagnosticTracks.audioCodec == nil)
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

    @MainActor private static func checkPreparedRow(_ item: QueueMediaItem, info: MediaProbe) throws {
        HistoryStore.saveQueue([item])
        HistoryStore.saveRecent([])
        let model = StreamCoordinator(libraryRecovery: nil)
        defer { model.stop() }
        model.airPlay.simulateDiscovery(nil)
        model.loadVideo(item.url, autoStart: false)
        let probing = model.remoteControlSessionID
        model.playQueueItem(item)
        model.playQueueItem(item)
        precondition(model.isAnalyzing && model.playbackPowerIsActiveForChecks)
        precondition(model.remoteControlSessionID == probing, "Promote the in-flight analysis instead of restarting")
        model.stop()
        precondition(!model.playbackPowerIsActiveForChecks && !model.isAnalyzing)

        model.setSyntheticMediaForChecks(info, url: item.url)
        model.duration = info.duration
        model.currentTime = 43
        model.selectedAudioID = nil
        model.selectedSubtitleID = info.subtitleTracks[0].id
        model.subtitleDelay = -0.75
        model.applyTrackSettings()
        let ready = model.remoteControlSessionID
        let recent = model.recentItems[0]
        model.showConversionAlert = true
        model.playQueueItem(item)
        precondition(model.showConversionAlert && !model.isAnalyzing, "Keep the pending decision")
        model.showConversionAlert = false
        model.playRecent(recent)
        model.playQueueItem(item)
        precondition(model.discoveryStartTime == 43 && model.remoteControlSessionID == ready)
        precondition(model.selectedAudioID == nil && model.selectedSubtitleID == info.subtitleTracks[0].id)
        precondition(model.subtitleDelay == -0.75 && !model.isAnalyzing)
        model.stop()

        model.beginSyntheticPlaybackSessionForChecks()
        model.airPlay.onPlaybackEnded?()
        precondition(model.currentTime == info.duration && !model.isStreaming && model.willReplayFromStart)
        model.togglePlayback()
        precondition(!model.willReplayFromStart)
        precondition(model.discoveryStartTime == 0 && model.currentTime == 0, "Replay starts at the beginning")
        model.stop()
        model.seek(to: info.duration - 7)
        precondition(!model.willReplayFromStart)
        model.togglePlayback()
        precondition(model.discoveryStartTime == info.duration - 7, "Respect an explicit seek into the credits")
        model.stop()

        let manualURL = item.url.deletingLastPathComponent().appendingPathComponent("Manual.es.vtt")
        try Data("WEBVTT\n\n00:00:00.500 --> 00:00:01.000\nLuz\n".utf8).write(to: manualURL)
        guard let manual = model.registerExternalSubtitle(manualURL) else { preconditionFailure("Manual VTT") }
        model.selectedSubtitleID = manual.id
        model.audioDelay = 0.25
        model.applyTrackSettings()
        for fromRecents in [false, true] {
            model.currentTime = 43
            if fromRecents { model.beginSyntheticPlaybackSessionForChecks() }
            let previous = model.remoteControlSessionID
            if fromRecents { model.playRecentFromBeginning(recent) } else { model.playQueueItemFromBeginning(item) }
            precondition(!model.isStreaming && !model.isAnalyzing && model.remoteControlSessionID != previous)
            precondition(model.currentTime == 0 && model.discoveryStartTime == 0)
            precondition(model.selectedAudio == nil && model.selectedSubtitle == manual)
            precondition(model.audioDelay == 0.25 && model.subtitleDelay == -0.75)
            model.stop()
        }

        // Even a same-size replacement must not inherit stale track indices.
        model.beginSyntheticPlaybackSessionForChecks()
        let active = model.timelineSessionID
        let previous = model.trackSettings
        var removeSubtitle = previous
        removeSubtitle.subtitleID = nil
        try Data().write(to: item.url, options: .atomic)
        precondition(!model.applyTrackSettings(removeSubtitle) && model.movieFileIssue != nil)
        precondition(model.timelineSessionID == active && model.trackSettings == previous && !model.hasError)
        model.stop()
        model.togglePlayback()
        precondition(model.hasError && model.probeInfo == nil && model.movieFileIssue == nil)
        precondition(model.discoveryStartTime == nil && !model.playbackPowerIsActiveForChecks)
        precondition(model.selectedSubtitle == nil && model.audioTracks.isEmpty && model.subtitleTracks.isEmpty)
        model.reanalyzeSelection(item.url)
        precondition(model.isAnalyzing && !model.hasError && !model.playbackPowerIsActiveForChecks)
        model.stop()

        // Play from the list probes and starts, rather than reusing a stale probe.
        model.setSyntheticMediaForChecks(info, url: item.url)
        model.selectedSubtitleID = info.subtitleTracks[0].id
        try Data().write(to: item.url, options: .atomic)
        model.playQueueItem(item)
        precondition(model.isAnalyzing && model.selectedSubtitleID == nil)
    }

    @MainActor private static func checkLiveTrackDecision(_ item: QueueMediaItem, info: MediaProbe) {
        let dts = AudioTrack(
            streamIndex: 3, codec: "dts", profile: "DTS-HD MA", channels: 6, channelLayout: "5.1",
            language: "eng", title: nil, isDefault: false)
        let receiver = AirPlayDevice(
            id: "local", name: "Synthetic", address: "", port: 0, model: "", osVersion: "",
            protocolVersion: "", pairing: "", requiresPassword: false)
        enum Exit: CaseIterable { case cancel, stopped, ended, interrupted, accept, alternate, offline, retry }
        HistoryStore.saveQueue([item])
        for exit in Exit.allCases {
            let model = StreamCoordinator(libraryRecovery: nil)
            defer { model.stop() }
            model.setSyntheticMediaForChecks(info, url: item.url)
            model.audioTracks.append(dts)
            model.selectedAudioID = info.audioTracks[0].id
            model.selectedSubtitleID = info.subtitleTracks[0].id
            model.duration = info.duration
            model.currentTime = 31
            model.network.simulateReadyForChecks()
            model.airPlay.simulateDiscovery([receiver])
            model.beginSyntheticPlaybackSessionForChecks()
            let active = model.timelineSessionID
            let original = model.trackSettings
            var request: (audio: AudioTrack?, output: AudioOutputMode)?
            model.captureHLSRequestForChecks = { time, audio, subtitle, output in
                precondition(request == nil && time == 47 && subtitle == nil)
                request = (audio, output)
            }
            if exit == .cancel {
                var same = original
                same.audioID = dts.id
                precondition(model.applyTrackSettings(same) && model.unchangedOriginalID == original.audioID)
                model.useOriginalAlternative(info.audioTracks[0])
                precondition(
                    model.timelineSessionID == active && model.trackSettings == original
                        && request == nil && !model.showConversionAlert)
            }
            var edit = TrackSettings(audioID: dts.id, subtitleID: nil, audioDelay: 0.3, subtitleDelay: -1)
            if exit == .retry {
                var invalid = original
                invalid.audioID = "missing"
                precondition(!model.applyTrackSettings(invalid), "A stale ID is not a request for silence")
                invalid = edit
                invalid.audioOutputMode = .losslessFLAC
                precondition(!model.applyTrackSettings(invalid), "A stale lossless draft cannot replace the original")
                model.network.simulateReadyForChecks(false)
                for draft in [edit, TrackSettings(audioID: original.audioID, subtitleID: nil)] {
                    var explanation: String?
                    precondition(!model.applyTrackSettings(draft) { explanation = $0.message })
                    precondition(explanation != nil && !model.showConversionAlert && !model.hasError)
                    precondition(model.timelineSessionID == active && model.trackSettings == original && request == nil)
                }
                model.network.simulateReadyForChecks()
            }
            precondition(model.applyTrackSettings(edit))
            guard let decision = model.remoteConversionDecisionID else { preconditionFailure("Missing audio prompt") }
            precondition(model.audioForConversion == dts && model.trackSettings == original)
            precondition(model.unchangedOriginalID == nil, "A new subtitle or offset still requires Apply")
            precondition(model.timelineSessionID == active && request == nil)
            model.airPlay.onPlaybackUpdate?(47, info.duration, true)
            switch exit {
            case .cancel: model.cancelAudioConversion()
            case .stopped: model.airPlay.onPlaybackStopped?()
            case .ended: model.airPlay.onPlaybackEnded?()
            case .interrupted: model.airPlay.onPlaybackError?("Synthetic")
            case .offline:
                model.network.simulateReadyForChecks(false)
                model.confirmAudioConversion()
                precondition(
                    model.trackChangeIssue != nil && !model.hasError && model.playbackRequest?.declined == true)
            case .accept, .retry:
                model.confirmAudioConversion(rememberForPlaylist: false)
                edit.audioOutputMode = .compatible
            case .alternate:
                model.useOriginalAlternative(info.audioTracks[0])
                edit.audioID = info.audioTracks[0].id
            }
            precondition(!model.showConversionAlert && model.remoteConversionDecisionID == nil)
            precondition(!model.resolveRemoteConversion(decisionID: decision, approve: true, equivalentEpisodes: true))
            if exit == .accept || exit == .alternate || exit == .retry {
                precondition(request?.audio?.id == edit.audioID && request?.output == edit.audioOutputMode)
                precondition(model.trackSettings == edit)
            } else {
                precondition(request == nil && model.trackSettings == original)
                precondition(
                    exit == .cancel || exit == .offline
                        ? model.timelineSessionID == active : !model.playbackPowerIsActiveForChecks)
            }
            if exit == .offline {
                model.stop(preservingPlaylist: true)
                model.network.simulateReadyForChecks()
                model.selectedAudioID = dts.id
                model.start()
                precondition(
                    model.showConversionAlert && request == nil, "A rejected edit cannot grant playlist consent")
            }
        }
    }

    @MainActor private static func checkConversionScope(_ item: QueueMediaItem, info: MediaProbe) {
        let dts = AudioTrack(
            streamIndex: 1, codec: "dts", profile: "DTS-HD MA", channels: 6, channelLayout: "5.1(side)",
            language: "eng", title: nil, isDefault: true)
        let receiver = AirPlayDevice(
            id: "isolated", name: "Synthetic", address: "", port: 0, model: "", osVersion: "",
            protocolVersion: "", pairing: "", requiresPassword: false)
        let model = StreamCoordinator(libraryRecovery: nil)
        defer { model.stop() }
        model.setSyntheticMediaForChecks(info, url: item.url)
        model.audioTracks = [dts]
        model.selectedAudioID = dts.id
        model.duration = info.duration
        model.network.simulateReadyForChecks()
        model.airPlay.simulateDiscovery([receiver])
        var requests: [AudioOutputMode] = []
        model.captureHLSRequestForChecks = { _, audio, _, mode in
            precondition(audio == dts)
            requests.append(mode)
        }
        model.start()
        precondition(model.showConversionAlert && requests.isEmpty)
        model.confirmAudioConversion()
        model.stop(preservingPlaylist: true)
        model.start()
        precondition(requests == [.compatible, .compatible], "Equivalent episode retains consent")

        var edit = model.trackSettings
        edit.subtitleDelay = 0.25
        model.trackSettings = edit
        model.stop()
        model.playQueueItem(item)
        precondition(model.showConversionAlert && requests.count == 2, "Stop ends the session grant")
        model.confirmAudioConversion(rememberForPlaylist: false)
        model.airPlay.onPlaybackStopped?()
        model.togglePlayback()
        precondition(model.showConversionAlert && requests.count == 3, "Receiver Stop ends a one-off grant")
        model.confirmAudioConversion()
        model.isPreparing = false
        model.isStreaming = true
        edit = model.trackSettings
        edit.audioOutputMode = .original
        model.trackSettings = edit
        model.applyTrackSettings()
        precondition(model.showConversionAlert && requests.count == 4, "Keep Original revokes the previous grant")
        model.confirmAudioConversion()
        model.playQueueItemFromBeginning(item)
        precondition(model.showConversionAlert && requests.count == 5, "Restart ends the previous session grant")
        model.stop()
        precondition(!model.startupDiagnostics.isEmpty, "Keep the last attempt available after Stop")
        model.loadVideo(item.url.deletingLastPathComponent().appendingPathComponent("Other.mkv"), autoStart: false)
        precondition(model.startupDiagnostics.isEmpty, "Never attach the previous trace to another title")
        model.stop()
    }
}
