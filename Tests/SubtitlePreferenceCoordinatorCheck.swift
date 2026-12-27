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
        let movie = URL(filePath: "/synthetic/The.English.Patient.mkv", directoryHint: .notDirectory)
        let previousMovie = URL(filePath: "/synthetic/Previous.mkv", directoryHint: .notDirectory)
        let sidecar = movie.deletingPathExtension().appendingPathExtension("vtt")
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
        print("Subtitle preferences: selection, persistence, external files, downloads and remote scope: OK")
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
        precondition(model.hasError && model.subtitleFileIssue != nil && model.discoveryStartTime == nil)
        precondition(model.trackSettings == edit && model.currentTime == 27)
        precondition(model.applyTrackSettings(live))
        let status = model.status
        let control = RemotePlaybackControl(coordinator: model, installationKey: Data(repeating: 1, count: 32))
        let phase = control.snapshot().phase
        var issue: String?
        precondition(!model.applyTrackSettings(edit, onSubtitleIssue: { issue = $0 }))
        precondition(issue != nil && model.status == status && !model.hasError && model.subtitleFileIssue == nil)
        precondition(control.snapshot().phase == phase && model.trackSettings == live)
        model.beginSyntheticPlaybackSessionForChecks()
        let session = model.timelineSessionID
        issue = nil
        precondition(!model.applyTrackSettings(edit, onSubtitleIssue: { issue = $0 }))
        precondition(issue != nil && model.subtitleFileIssue == nil)
        precondition(model.timelineSessionID == session && model.trackSettings == live && !model.hasError)
        model.stop()
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: false)
        try Data().write(to: url)
        precondition(!model.applyTrackSettings(edit), "Reject empty files")
        try captions.write(to: url)
        precondition(model.applyTrackSettings(edit) && model.subtitleFileIssue == nil)
        model.togglePlayback()
        precondition(model.discoveryStartTime == 27 && model.selectedSubtitle == track)
    }
}
