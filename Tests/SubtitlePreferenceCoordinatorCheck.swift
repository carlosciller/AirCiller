import Foundation

enum SubtitlePreferenceCoordinatorCheck {
    @MainActor static func run() throws {
        // Called only inside the fresh UUID-suffixed coordinator-test preferences domain.
        let defaults = UserDefaults.standard
        let keys = ["preferredSubtitleLanguage", "fallbackSubtitleLanguage", "preferredSubtitleKind"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw NSError(domain: "SubtitlePreferences.\(message)", code: 1) }
        }
        let track = SubtitleTrack(
            streamIndex: 2, codec: "subrip", language: "eng", title: "English",
            isDefault: true, isForced: false, isHearingImpaired: false, externalPath: nil)
        let coordinator = StreamCoordinator()
        try require(coordinator.fallbackSubtitleLanguage.isEmpty, "existing installations have no fallback")
        coordinator.setPreferredSubtitleLanguage("spa")
        try require(coordinator.automaticSubtitleTrack(in: [track]) == nil, "baseline missing primary")
        coordinator.setFallbackSubtitleLanguage("eng")
        try require(coordinator.automaticSubtitleTrack(in: [track]) == track, "production automatic selection")
        let reloaded = StreamCoordinator()
        try require(
            reloaded.fallbackSubtitleLanguage == "eng"
                && reloaded.automaticSubtitleTrack(in: [track]) == track, "persisted alternative")
        coordinator.selectedSubtitleID = "manually-selected-track"
        coordinator.beginSyntheticPlaybackSessionForChecks()
        coordinator.setFallbackSubtitleLanguage("fra")
        coordinator.setPreferredSubtitleLanguage("jpn")
        coordinator.setPreferredSubtitleKind(.sdh)
        try require(
            coordinator.selectedSubtitleID == "manually-selected-track" && coordinator.isStreaming,
            "settings never mutate the active track or playback")
        coordinator.setPreferredSubtitleLanguage("")
        coordinator.setFallbackSubtitleLanguage("eng")
        try require(coordinator.automaticSubtitleTrack(in: [track]) == nil, "off remains off")
        coordinator.setPreferredSubtitleLanguage("spa")
        coordinator.setRemoteLanguagePreferences(audio: "", subtitles: "jpn", persistent: false)
        try require(
            coordinator.automaticSubtitleTrack(in: [track]) == nil,
            "explicit remote session does not inherit saved alternative")
        coordinator.stop()
        try require(
            coordinator.automaticSubtitleTrack(in: [track]) == track,
            "saved preference returns after session scope ends")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appendingPathComponent("The.English.Patient.mkv")
        let previousMovie = URL(filePath: "/synthetic/Previous.mkv", directoryHint: .notDirectory)
        let sidecar = movie.deletingPathExtension().appendingPathExtension("vtt")
        try Data("WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHello\n".utf8).write(to: sidecar)
        let info = MediaProbe(
            duration: 90, fileSize: nil, bitRate: nil, videoStreamIndex: 0,
            videoCodec: "h264", videoProfile: nil, videoLevel: nil, hevcCodecIdentifier: nil,
            width: 320, height: 180, frameRate: "24", colorTransfer: nil,
            isDolbyVision: false, dolbyVisionProfile: nil, dolbyVisionLevel: nil,
            dolbyVisionCompatibilityID: nil, audioTracks: [], subtitleTracks: [track], chapters: [])
        coordinator.setSyntheticMediaForChecks(info, url: movie)
        coordinator.selectedSubtitleID = track.id
        try require(
            coordinator.registerExternalSubtitle(sidecar, for: previousMovie) == nil
                && coordinator.subtitleTracks == [track], "discard a late picker result after a movie change")
        guard let added = coordinator.registerExternalSubtitle(sidecar, for: movie) else {
            throw NSError(domain: "SubtitlePreferences.MissingExternalTrack", code: 2)
        }
        try require(
            added.isSelectable && added.originalName == "The.English.Patient"
                && coordinator.automaticSubtitleTrack(in: [added]) == nil
                && coordinator.selectedSubtitleID == track.id,
            "an untagged manual sidecar is available without inferring the language from the film or applying it")
        let response = Data(
            """
            {"data":[
              {"id":"21","attributes":{"language":"es","hearing_impaired":true,
                "files":[{"file_id":1,"file_name":"Dialogues.srt"}]}},
              {"id":"22","attributes":{"language":"en","foreign_parts_only":false,
                "files":[{"file_id":2,"file_name":"Forced.Perspective.vtt"}]}},
              {"id":"23","attributes":{"language":"pt-br","foreign_parts_only":true,
                "files":[{"file_id":3,"file_name":"Songs.ass"}]}},
              {"id":"24","attributes":{"language":"und",
                "files":[{"file_id":4,"file_name":"SDH.English.Story.srt"}]}}
            ]}
            """.utf8)
        let results = try OpenSubtitlesService.decodeSearchResults(from: response, exactFileMatch: true)
        let cases: [(Int, String, String, String?, Bool, Bool)] = [
            (1, "Dialogues", "subrip", "spa", false, true),
            (2, "Forced.Perspective", "webvtt", "eng", false, false),
            (3, "Songs", "ass", "por", true, false),
            (4, "SDH.English.Story", "subrip", nil, false, false),
        ]
        for (id, name, codec, language, forced, sdh) in cases {
            guard let result = results.first(where: { $0.fileID == id }) else {
                throw NSError(domain: "SubtitlePreferences.MissingSearchResult", code: id)
            }
            let file = OpenSubtitlesService.cachedFileName(
                responseName: "Different.\(result.format)", fallbackName: result.fileName, fileID: id,
                language: result.language, requestedFormat: result.format.lowercased())
            let url = movie.deletingLastPathComponent().appendingPathComponent(file)
            let count = coordinator.subtitleTracks.count
            try require(
                coordinator.registerDownloadedSubtitle(url, result: result, for: previousMovie) == nil
                    && coordinator.subtitleTracks.count == count, "discard stale download")
            guard let item = coordinator.registerDownloadedSubtitle(url, result: result, for: movie) else {
                throw NSError(domain: "SubtitlePreferences.MissingDownload", code: id)
            }
            try require(
                item.originalName == name && item.language == language && item.codec == codec
                    && item.externalPath == url.path && item.title == nil && item.isSelectable
                    && item.isDescribedAsForced == forced && item.isForced == forced
                    && item.isDescribedAsSDH == sdh && item.isHearingImpaired == sdh,
                "result \(id) keeps its name, language and roles independently of the cache filename")
            try require(
                coordinator.registerDownloadedSubtitle(url, result: result, for: movie) == item
                    && coordinator.subtitleTracks.count == count + 1 && coordinator.selectedSubtitleID == track.id,
                "a download is offered only once and stays pending until Apply")
        }
        try checkUnavailableExternalTrack(results.first { $0.fileID == 1 }!, media: info)
        try checkManualImport(in: root, media: info)
        print("Subtitle preferences: selection, persistence, external files, downloads and remote scope: OK")
    }

    @MainActor private static func checkManualImport(in directory: URL, media: MediaProbe) throws {
        let model = StreamCoordinator(libraryRecovery: nil)
        defer { model.stop() }
        let movie = directory.appendingPathComponent("DVD.mkv")
        try Data().write(to: movie)
        model.setSyntheticMediaForChecks(media, url: movie)
        model.selectedSubtitleID = media.subtitleTracks[0].id
        model.beginSyntheticPlaybackSessionForChecks()
        let control = RemotePlaybackControl(coordinator: model, installationKey: Data(repeating: 1, count: 32))
        let phase = control.snapshot().phase
        let live = model.trackSettings
        let session = model.timelineSessionID
        let status = model.status
        let idx = directory.appendingPathComponent("Alt.idx")
        let sub = directory.appendingPathComponent("Alt.sub")
        let text = directory.appendingPathComponent("Empty.srt")
        try Data().write(to: text)
        let header =
            "# VobSub index file, v7\nsize: 720x576\npalette: "
            + Array(repeating: "ffffff", count: 16).joined(separator: ", ") + "\n"
        let entry = "\ntimestamp: 00:00:01:000, filepos: 0\n"
        try (header + "id: en, index: 7" + entry).write(to: idx, atomically: true, encoding: .utf8)
        var issue: String?
        for url in [text, idx] {
            issue = nil
            precondition(model.registerExternalSubtitle(url, for: movie, onIssue: { issue = $0 }) == nil)
            precondition(issue != nil && model.subtitleTracks == media.subtitleTracks)
            precondition(!model.hasError && model.status == status && control.snapshot().phase == phase)
            precondition(model.trackSettings == live && model.timelineSessionID == session)
        }
        try Data([0, 0, 1, 0xBA, 0, 0, 0, 0]).write(to: sub)
        guard let old = model.registerExternalSubtitle(sub, for: movie) else { preconditionFailure("valid pair") }
        precondition(model.registerExternalSubtitle(idx, for: movie) == old && old.language == "eng")
        let oldRemoteID = control.tracks().last?.id
        precondition(model.subtitleTracks == media.subtitleTracks + [old])
        try (header + "id: es, index: 2" + entry).write(to: idx, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 123)], ofItemAtPath: idx.path)
        var proposed = live
        proposed.subtitleID = old.id
        issue = nil
        precondition(!model.applyTrackSettings(proposed, onTrackIssue: { issue = $0.message }) && issue != nil)
        guard let fresh = model.registerExternalSubtitle(idx) else { preconditionFailure("updated pair") }
        precondition(fresh.id != old.id && fresh.language == "spa" && control.tracks().last?.id != oldRemoteID)
        precondition(model.subtitleTracks == media.subtitleTracks + [fresh])
        guard let oldRemoteID else { preconditionFailure("missing previous remote identifier") }
        do {
            _ = try control.dispatch(
                .selectTracks(audioID: nil, subtitleID: oldRemoteID), sessionID: model.remoteControlSessionID)
            preconditionFailure("stale track request")
        } catch RemotePlaybackControl.Failure.missingTrack {}
        precondition(model.trackSettings == live && model.timelineSessionID == session)
        model.selectedSubtitleID = fresh.id
        try (header + "id: es, index: 6" + entry).write(to: idx, atomically: true, encoding: .utf8)
        issue = nil
        precondition(model.registerExternalSubtitle(sub, onIssue: { issue = $0 }) == nil && issue != nil)
        precondition(model.timelineSessionID == session && model.selectedSubtitle == fresh && !model.hasError)
    }

    @MainActor private static func checkUnavailableExternalTrack(
        _ result: OpenSubtitlesSearchResult, media: MediaProbe
    ) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "Subtitle-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appendingPathComponent("Example.mkv")
        try Data().write(to: movie)
        let cache = root.appendingPathComponent("Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: false)
        let url = cache.appendingPathComponent("Download.srt")
        let captions = Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n".utf8)
        try captions.write(to: url)
        let model = StreamCoordinator(libraryRecovery: nil)
        defer { model.stop() }
        model.setSyntheticMediaForChecks(media, url: movie)
        model.duration = media.duration
        model.currentTime = 27
        model.selectedSubtitleID = media.subtitleTracks[0].id
        let live = model.trackSettings
        guard let track = model.registerDownloadedSubtitle(url, result: result, for: movie)
        else { preconditionFailure("Missing downloaded fixture") }
        var edit = live
        edit.subtitleID = track.id
        precondition(model.applyTrackSettings(edit))
        try AirCillerStorage.clearSubtitleCache(in: cache)
        model.airPlay.simulateDiscovery(nil)
        model.togglePlayback()
        precondition(model.hasError && model.trackChangeIssue != nil && model.discoveryStartTime == nil)
        precondition(model.trackSettings == edit && model.currentTime == 27)
        precondition(model.applyTrackSettings(live))
        let status = model.status
        let control = RemotePlaybackControl(coordinator: model, installationKey: Data(repeating: 1, count: 32))
        let phase = control.snapshot().phase
        var issue: String?
        precondition(!model.applyTrackSettings(edit, onTrackIssue: { issue = $0.message }))
        precondition(issue != nil && model.status == status && !model.hasError && model.trackChangeIssue == nil)
        precondition(control.snapshot().phase == phase && model.trackSettings == live)
        model.beginSyntheticPlaybackSessionForChecks()
        let session = model.timelineSessionID
        issue = nil
        precondition(!model.applyTrackSettings(edit, onTrackIssue: { issue = $0.message }))
        precondition(issue != nil && model.trackChangeIssue == nil)
        precondition(model.timelineSessionID == session && model.trackSettings == live && !model.hasError)
        model.stop()
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: false)
        try Data().write(to: url)
        precondition(!model.applyTrackSettings(edit), "Reject empty files")
        try captions.write(to: url)
        precondition(model.applyTrackSettings(edit) && model.trackChangeIssue == nil)
        model.togglePlayback()
        precondition(model.discoveryStartTime == 27 && model.selectedSubtitle == track)
    }
}
