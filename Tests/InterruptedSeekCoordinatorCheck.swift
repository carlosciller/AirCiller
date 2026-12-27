import Foundation

extension LibraryCoordinatorSmokeTest {
    @MainActor
    static func checkInterruptedSeek() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let audio = AudioTrack(
            streamIndex: 2, codec: "aac", profile: nil, channels: 2,
            channelLayout: "stereo", language: "eng", title: nil, isDefault: false)
        let subtitle = SubtitleTrack(
            streamIndex: 3, codec: "subrip", language: "spa", title: nil,
            isDefault: false, isForced: false, isHearingImpaired: false, externalPath: nil)
        let info = MediaProbe(
            duration: 7200, fileSize: nil, bitRate: nil, videoStreamIndex: 0,
            videoCodec: "h264", videoProfile: nil, videoLevel: nil, hevcCodecIdentifier: nil,
            width: 320, height: 180, frameRate: "24", colorTransfer: nil,
            isDolbyVision: false, dolbyVisionProfile: nil, dolbyVisionLevel: nil,
            dolbyVisionCompatibilityID: nil, audioTracks: [audio], subtitleTracks: [subtitle], chapters: [])
        try checkStoppedSeek(file: file, info: info)
        for (initialReport, confirmed) in [(true, true), (true, false), (false, false)] {
            let coordinator = StreamCoordinator(libraryRecovery: nil)
            coordinator.setSyntheticMediaForChecks(info, url: file)
            coordinator.selectedAudioID = audio.id
            coordinator.selectedSubtitleID = subtitle.id
            coordinator.airPlay.simulateDiscovery(nil)
            coordinator.duration = 7200
            coordinator.currentTime = 3600
            coordinator.beginSyntheticPlaybackSessionForChecks()
            func report(_ position: Double) {
                coordinator.airPlay.onPlaybackUpdate?(position, 7200, true)
                coordinator.airPlay.onReceiverPlaybackUpdate?(
                    .init(at: Date(), position: position, duration: 7200, playing: true))
            }
            if initialReport { report(3600) }
            coordinator.seek(to: 4800)
            if confirmed { report(4800) }
            coordinator.airPlay.onPlaybackError?("Simulated control loss")
            coordinator.start()
            coordinator.start(at: 0)
            let expected = confirmed ? 4800.0 : 3600.0
            try require(
                coordinator.discoveryStartTime == expected,
                "Retry expected \(expected), requested \(String(describing: coordinator.discoveryStartTime))")
            try require(
                coordinator.recentItems.first(where: { $0.path == file.path })?.lastPosition == expected,
                "Interrupted playback should persist the receiver-confirmed point")
            try require(
                coordinator.selectedAudioID == audio.id && coordinator.selectedSubtitleID == subtitle.id
                    && coordinator.audioOutputMode == .original && !coordinator.showConversionAlert
                    && !coordinator.airPlay.isPairingPresented, "Retry preserves original audio choice")
            var requests = 0
            coordinator.captureHLSRequestForChecks = { time, chosenAudio, chosenSubtitle, mode in
                precondition(
                    time == expected && chosenAudio == audio && chosenSubtitle == subtitle && mode == .original)
                requests += 1
            }
            coordinator.network.simulateReadyForChecks()
            let receiver = AirPlayDevice(
                id: "isolated", name: "Synthetic", address: "", port: 0,
                model: "", osVersion: "", protocolVersion: "", pairing: "", requiresPassword: false)
            coordinator.airPlay.simulateDiscovery([receiver])
            coordinator.airPlay.simulateDiscovery([receiver])
            try require(
                requests == 1 && !coordinator.airPlay.isPairingPresented && !coordinator.showConversionAlert,
                "Exactly one original-track playback request without pairing or conversion")
            coordinator.stop()
        }
    }

    /// Exercise the JSON boundary as well as the coordinator. A command acknowledgement
    /// and a status from an abandoned seek are both weaker than receiver progress.
    @MainActor private static func checkStoppedSeek(file: URL, info: MediaProbe) throws {
        let savedQueue = HistoryStore.loadQueue()
        let savedRecent = HistoryStore.loadRecent()
        defer {
            HistoryStore.saveQueue(savedQueue)
            HistoryStore.saveRecent(savedRecent)
        }
        let item = QueueMediaItem(path: file.path, title: "Test", lastPosition: 12, duration: info.duration)
        enum Exit { case local, remote, failure, readFailure, authorization, end, paused }
        for (exit, confirmed) in [
            (Exit.local, false), (.remote, false), (.failure, false), (.remote, true), (.end, false), (.paused, true),
            (.readFailure, false), (.readFailure, true), (.authorization, false), (.authorization, true),
        ] {
            HistoryStore.saveQueue([item])
            HistoryStore.saveRecent([])
            let model = StreamCoordinator(libraryRecovery: nil)
            model.setSyntheticMediaForChecks(info, url: file)
            model.duration = info.duration
            model.currentTime = 500
            model.beginSyntheticPlaybackSessionForChecks()
            let controller = model.airPlay
            var id = UUID()
            func report(_ json: String) {
                controller.receiveEventTestOutput(Data((json + "\n").utf8), sessionID: id)
            }
            let commands = try controller.captureCommandsForChecks {
                id = controller.beginEventTestSession(position: 500, duration: info.duration)
                report(#"{"event":"playing","position":531}"#)
                if exit == .paused {
                    report(#"{"event":"paused","source":"receiver","position":531.75}"#)
                    precondition(
                        HistoryStore.loadQueue().first?.lastPosition == 531.75
                            && HistoryStore.loadRecent().first?.lastPosition == 531.75,
                        "The pause point must survive an immediate exit")
                }
                model.seek(to: 600)
                model.seek(to: 735)
                precondition(controller.pause())  // Flush the actual coalesced request.
            }
            defer {
                controller.endEventTestSession(id)
                model.stop()
            }
            let messages = try commands.split(separator: 10).compactMap {
                try JSONSerialization.jsonObject(with: Data($0)) as? [String: Any]
            }
            let seek = messages.last(where: { $0["command"] as? String == "seek" })
            try require(seek?["position"] as? Double == 735, "The last seek must be sent")
            let request = seek?["requestID"] as? String ?? ""
            try require(!request.isEmpty, "A seek must have an identity")
            report(#"{"event":"seeked","position":735,"source":"command","requestID":"\#(request)"}"#)
            if exit == .paused {
                report(#"{"event":"paused","source":"command","position":735}"#)
                report(#"{"event":"paused","source":"receiver"}"#)
                report(#"{"event":"status","position":600,"playing":false}"#)
                try require(
                    HistoryStore.loadQueue().first?.lastPosition == 531.75
                        && HistoryStore.loadRecent().first?.lastPosition == 531.75,
                    "Unconfirmed seek saved over a pause")
                report(#"{"event":"status","position":735.1,"playing":false}"#)
                let receipt = HistoryStore.loadRecent().first
                report(#"{"event":"status","position":735.1,"playing":false}"#)
                try require(
                    !model.isPlaying && model.playbackPowerIsActiveForChecks
                        && HistoryStore.loadQueue().first?.lastPosition == 735.1 && receipt?.lastPosition == 735.1
                        && HistoryStore.loadRecent().first?.lastOpened == receipt?.lastOpened,
                    "Persist a paused seek once, while keeping playback available")
            } else {
                if confirmed { report(#"{"event":"status","position":735.1,"playing":true}"#) }
                report(#"{"event":"status","position":600,"playing":true}"#)
            }
            try require(model.currentTime >= 735, "A late report cannot rewind the slider")
            switch exit {
            case .local, .paused: model.stop()
            case .remote: report(#"{"event":"stopped"}"#)
            case .failure: report(#"{"event":"error","message":"Synthetic link closure"}"#)
            case .readFailure:
                guard let session = model.timelineSessionID else { preconditionFailure("Missing session") }
                model.localReadFailed("Previous file", sessionID: UUID())
                try require(model.timelineSessionID == session && !model.hasError, "Ignore a late read failure")
                model.localReadFailed("Synthetic short read", sessionID: session)
                try require(model.hasError, "An interrupted transfer needs actionable feedback")
            case .authorization:
                // With no destination, the controller cannot start real pairing.
                precondition(controller.selectedDevice == nil)
                report(#"{"event":"error","reason":"authorizationRequired"}"#)
                try require(controller.isPairingPresented, "Renewal was not reached")
                controller.cancelPairing()
            case .end: report(#"{"event":"ended"}"#)
            }
            let saved = HistoryStore.loadQueue().first
            let expected = exit == .end ? info.duration : confirmed ? 735.1 : 531
            try require(abs((saved?.lastPosition ?? -1) - expected) < 1, "Wrong playlist resume point: \(exit)")
            try require((saved?.watched == true) == (exit == .end), "Only natural completion marks watched")
            let recent = HistoryStore.loadRecent().first?.lastPosition ?? -1
            try require(abs(recent - (exit == .end ? 0 : expected)) < 1, "Wrong recent resume point: \(exit)")
            if exit == .readFailure || exit == .authorization {
                try require(!model.isStreaming && !model.playbackPowerIsActiveForChecks, "Interrupted session retained")
                try require(abs(model.currentTime - expected) < 1, "Slider not restored after \(exit)")
                controller.simulateDiscovery(nil)
                model.start()
                try require(
                    abs((model.discoveryStartTime ?? -1) - expected) < 1, "Retry lost the confirmed point: \(exit)")
            }
        }
    }
}
