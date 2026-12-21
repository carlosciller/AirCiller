import AppKit
import Foundation
import SwiftUI

@MainActor
final class PlaybackCheckRunner {
    private let coordinator: StreamCoordinator
    private var events: [PlaybackCheckEvent] = []
    private var overflowed = false
    private var began = ProcessInfo.processInfo.systemUptime
    private var step = "preflight" {
        didSet {
            print("Checking: \(step)")
            fflush(nil)
        }
    }

    init(coordinator: StreamCoordinator) {
        self.coordinator = coordinator
        coordinator.airPlay.onPlaybackCheckEvent = { [weak self] kind, source, position, duration, playing, requestID in
            guard let self,
                let event = PlaybackCheckEvent(
                    seconds: self.now - self.began, kind: kind, source: source,
                    position: position, duration: duration, playing: playing, requestID: requestID
                )
            else { return }
            guard self.events.count < 4_096 else {
                self.overflowed = true
                return
            }
            self.events.append(event)
        }
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func run(_ plan: PlaybackCheckPlan) async -> PlaybackCheckReport {
        guard plan.selectedHLSCacheMode == .isolated else { return await runPlan(plan) }
        // Never accept a cache path from JSON or use AirCillerStorage's production root.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "AirCiller-PlaybackChecks-HLS-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            return PlaybackCheckReport(appVersion: "unknown", outcome: "failed", failure: .cleanupFailed)
        }
        let cache = PreparedMediaCache(rootDirectory: root, limitBytes: 16 * 1_024 * 1_024 * 1_024)
        coordinator.playbackCheckPreparedMediaCache = cache
        var report = await runPlan(plan)
        report.hlsCacheMode = .isolated
        coordinator.stop()
        let deadline = now + 8
        while !coordinator.playbackCheckRuntimeIsIdle, now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        coordinator.playbackCheckPreparedMediaCache = nil
        do {
            guard coordinator.playbackCheckRuntimeIsIdle else { throw PlaybackCheckFailure.cleanupFailed }
            try await cache.clear()
            if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
            report.isolatedCacheCleanupConfirmed = !FileManager.default.fileExists(atPath: root.path)
        } catch {
            report.isolatedCacheCleanupConfirmed = false
        }
        if report.isolatedCacheCleanupConfirmed != true {
            report.failure = .cleanupFailed
            report.outcome = "failed"
        }
        return report
    }

    private func runPlan(_ plan: PlaybackCheckPlan) async -> PlaybackCheckReport {
        var report = PlaybackCheckReport(
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
            outcome: "failed"
        )
        if plan.selectedProfile == .cancelBitmap {
            return await BitmapCancellationCheck(coordinator: coordinator).run(plan, report: report)
        }
        step = "discovery_and_authorization"
        if let marker = plan.captureReadyFile, FileManager.default.fileExists(atPath: marker) {
            report.failure = .invalidPlan
            report.outcome = "blocked"
            return report
        }
        await coordinator.airPlay.refreshDevices()
        guard coordinator.airPlay.devices.contains(where: { $0.id == plan.deviceID }) else {
            report.failure = .deviceUnavailable
            report.outcome = PlaybackCheckFailure.deviceUnavailable.outcome
            return report
        }
        await coordinator.airPlay.selectDevice(plan.deviceID)
        do {
            try await coordinator.airPlay.refreshAuthorization()
            guard coordinator.airPlay.authorizationState == .authorized else {
                throw PlaybackCheckFailure.authorizationUnavailable
            }
            try await coordinator.airPlay.validateAuthorization()
        } catch {
            report.failure = .authorizationUnavailable
            report.outcome = PlaybackCheckFailure.authorizationUnavailable.outcome
            return report
        }

        if let marker = plan.captureReadyFile {
            step = "awaiting_capture_ready"
            do {
                // Start the bounded capture only after Keychain/receiver authorization.
                // The marker coordinates startup; it is never audiovisual pass evidence.
                try await wait(seconds: 120) { FileManager.default.fileExists(atPath: marker) }
            } catch {
                report.failure = (error as? PlaybackCheckFailure) ?? .interrupted
                report.outcome = report.failure?.outcome ?? "incomplete"
                return report
            }
        }

        for (index, clip) in plan.clips.enumerated() {
            let result: PlaybackCheckResult
            if [.controls, .subtitleSeek, .terminalBitmap].contains(plan.selectedProfile) {
                result = await runClip(
                    clip, number: index + 1, subtitleSeek: plan.selectedProfile == .subtitleSeek,
                    terminalBitmap: plan.selectedProfile == .terminalBitmap)
            } else {
                result = await PlaybackCheckScenarioRunner(coordinator: coordinator).run(
                    clip, profile: plan.selectedProfile)
            }
            report.results.append(result)
            if result.failure != nil {
                report.failure = result.failure
                report.outcome = result.failure?.outcome ?? "failed"
                return report
            }
        }
        report.outcome =
            report.results.contains(where: { !$0.unverifiedChecks.isEmpty })
            ? "inconclusive" : "automated_checks_passed_output_unverified"
        return report
    }

    private func runClip(
        _ clip: PlaybackCheckPlan.Clip, number: Int, subtitleSeek: Bool, terminalBitmap: Bool
    ) async -> PlaybackCheckResult {
        began = now
        events.removeAll(keepingCapacity: true)
        overflowed = false
        var result = PlaybackCheckResult(
            clip: number, route: clip.route,
            subtitlesRequested: clip.subtitleIndex != nil || clip.externalSubtitle != nil
        )
        result.startedAtUptime = began
        if subtitleSeek { result.profile = .subtitleSeek }
        if terminalBitmap { result.profile = .terminalBitmap }
        var preparedDirectory: URL?
        do {
            step = "analysis"
            print("Clip \(number): analysis (\(clip.route.rawValue))")
            fflush(nil)
            coordinator.loadVideo(URL(fileURLWithPath: clip.path), autoStart: false, startingAt: 0)
            try await wait(seconds: 40) { self.coordinator.probeInfo != nil && self.coordinator.network.isReady }
            guard let probe = coordinator.probeInfo, (45...180).contains(probe.duration),
                !subtitleSeek || probe.duration >= 100,
                ["h264", "hevc"].contains(probe.videoCodec.lowercased()),
                clip.audioOutput == .losslessFLAC
                    ? coordinator.selectedAudio?.canPrepareLosslessFLAC == true
                    : coordinator.selectedAudio?.canPassThrough == true,
                clip.route == .hls ? !probe.isHDR : probe.isHDR
            else { throw PlaybackCheckFailure.unsupportedFixture }

            coordinator.selectedSubtitleID = nil
            if let index = clip.subtitleIndex {
                guard let subtitle = coordinator.subtitleTracks.first(where: { $0.streamIndex == index }),
                    subtitle.unsupportedReason == nil
                else { throw PlaybackCheckFailure.unsupportedFixture }
                coordinator.selectedSubtitleID = subtitle.id
            } else if let path = clip.externalSubtitle {
                guard let subtitle = coordinator.registerExternalSubtitle(URL(fileURLWithPath: path)) else {
                    throw PlaybackCheckFailure.unsupportedFixture
                }
                coordinator.selectedSubtitleID = subtitle.id
            }
            coordinator.audioOutputMode = clip.audioOutput == .losslessFLAC ? .losslessFLAC : .original
            if terminalBitmap, coordinator.selectedSubtitle?.usesBitmapOCR != true {
                throw PlaybackCheckFailure.unsupportedFixture
            }
            result.completedSteps.append(step)

            step = "start_and_media_request"
            let requestedAt = now
            coordinator.start(at: 0)
            try await wait(seconds: 100) {
                self.coordinator.isStreaming && self.coordinator.isPlaying
                    && self.coordinator.streamTelemetry.hasConfirmedMediaRequest
                    && self.events.contains {
                        $0.kind == "playing" && $0.duration.map { abs($0 - probe.duration) <= 2.5 } == true
                    }
            }
            preparedDirectory = coordinator.activePreparedDirectory
            guard let directory = preparedDirectory else { throw PlaybackCheckFailure.applicationError }
            let expectedFile: String
            switch clip.route {
            case .directHDR: expectedFile = "movie.mp4"
            case .hls: expectedFile = "master.m3u8"
            case .hlsHDR: expectedFile = "video.m3u8"
            }
            guard FileManager.default.fileExists(atPath: directory.appendingPathComponent(expectedFile).path) else {
                throw PlaybackCheckFailure.unsupportedFixture
            }
            if clip.audioOutput == .losslessFLAC {
                guard coordinator.audioOutputMode == .losslessFLAC, coordinator.audioDelay == 0 else {
                    throw PlaybackCheckFailure.conversionRequested
                }
                if clip.route == .hls {
                    let master = try String(contentsOf: directory.appendingPathComponent(expectedFile), encoding: .utf8)
                    guard master.contains("fLaC") else { throw PlaybackCheckFailure.unsupportedFixture }
                }
                result.completedSteps.append(
                    coordinator.selectedAudio?.codec.lowercased() == "truehd"
                        ? "explicit_truehd_to_flac" : "explicit_pcm_to_flac")
            }
            result.completedSteps.append(step)
            if clip.route == .directHDR, let expected = clip.expectedCacheHit {
                guard coordinator.playbackCheckDirectCacheHit == expected else {
                    throw PlaybackCheckFailure.cacheMismatch
                }
                result.completedSteps.append(expected ? "direct_cache_hit" : "direct_cache_miss")
            }
            if clip.route != .directHDR {
                let startup = try PlaybackCheckStartupRecorder.record(
                    coordinator: coordinator, label: "initial", requestedAtUptime: requestedAt,
                    expectedCacheHit: clip.expectedCacheHit)
                result.startups.append(startup)
                try startup.validate()
            }

            // Exercise the production remote dispatcher without opening a relay.
            // Repeating the active choices must not reprepare or retire this session.
            let control = RemotePlaybackControl(
                coordinator: coordinator, installationKey: Data(repeating: 41, count: 32))
            let activeSession = coordinator.remoteControlSessionID
            let currentTracks = control.tracks()
            let selectedAudio = currentTracks.first { $0.kind == "audio" && $0.selected }?.id
            let selectedSubtitle = currentTracks.first { $0.kind == "subtitle" && $0.selected }?.id
            let changedTracks = try control.dispatch(
                .selectTracks(audioID: nil, subtitleID: selectedSubtitle), sessionID: activeSession)
            let changedTiming = try control.dispatch(
                .synchronize(audio: coordinator.audioDelay, subtitles: coordinator.subtitleDelay),
                sessionID: activeSession)
            guard !changedTracks, !changedTiming, coordinator.isStreaming,
                coordinator.remoteControlSessionID == activeSession,
                coordinator.activePreparedDirectory == directory
            else { throw PlaybackCheckFailure.cacheMismatch }
            if coordinator.audioOutputMode == .original {
                guard
                    try !control.dispatch(
                        .selectTracks(audioID: selectedAudio, subtitleID: selectedSubtitle), sessionID: activeSession)
                else { throw PlaybackCheckFailure.cacheMismatch }
            }
            result.completedSteps.append("unchanged_remote_settings_preserved_session")

            if terminalBitmap {
                try await Task.sleep(for: .seconds(4))
                step = "terminal_bitmap_seek"
                let target = floor(probe.duration - 8)
                let marker = events.count
                coordinator.seek(to: target)
                try await wait(seconds: 15) {
                    PlaybackCheckEvidence.seekCommandsAcknowledged(self.events[marker...], target: target, count: 1)
                }
                let observationStart = now
                step = "terminal_bitmap_natural_end"
                let deadline = now + 20
                while !events[marker...].contains(where: { $0.kind == "ended" }), now < deadline {
                    try Task.checkCancellation()
                    guard !coordinator.hasError,
                        !events[marker...].contains(where: { $0.kind == "error" })
                    else { throw PlaybackCheckFailure.applicationError }
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard events[marker...].contains(where: { $0.kind == "ended" }) else {
                    throw PlaybackCheckFailure.timedOut
                }
                result.outputWindows.append(
                    PlaybackCheckOutputWindow(
                        label: "terminal_bitmap", startedAtUptime: observationStart, endedAtUptime: now))
                result.completedSteps.append(step)
            } else if subtitleSeek {
                try await checkSubtitleSeeks(result: &result)
            } else {
                // Some receivers report state without positions, even after commands.
                // Preserve that distinction instead of treating the UI clock as evidence.
                step = "pause"
                try await Task.sleep(for: .seconds(3))
                var marker = events.count
                try requestPlayback(playing: false)
                try await wait(seconds: 15) {
                    PlaybackCheckEvidence.paused(self.events[marker...]) && !self.coordinator.isPlaying
                }
                result.completedSteps.append(step)

                step = "resume"
                marker = events.count
                try requestPlayback(playing: true)
                try await wait(seconds: 15) {
                    self.events[marker...].contains { $0.receiverIsPlaying == true }
                        && self.coordinator.isPlaying
                }
                // A receiver may omit the paused position and supply it on resume.
                // Evaluate this interval before issuing any seek commands.
                try record(PlaybackCheckEvidence.progressVerdict(events[...]), as: "receiver_progress", in: &result)
                try await Task.sleep(for: .seconds(3))
                try requestPlayback(playing: false)
                try await wait(seconds: 15) {
                    PlaybackCheckEvidence.paused(self.events[marker...]) && !self.coordinator.isPlaying
                }
                result.completedSteps.append(step)

                step = "seek_commands_acknowledged"
                marker = events.count
                coordinator.seek(to: 15)
                try await wait(seconds: 15) {
                    PlaybackCheckEvidence.seekCommandsAcknowledged(self.events[marker...], target: 15, count: 1)
                }
                marker = events.count
                for offset in [10.0, 10.0, -10.0, -10.0] {
                    coordinator.skip(by: offset)
                    try await Task.sleep(for: .milliseconds(120))
                }
                try await wait(seconds: 15) {
                    PlaybackCheckEvidence.seekCommandsAcknowledged(self.events[marker...], target: 15, count: 1)
                }
                result.completedSteps.append(step)

                step = "resume_after_seeks"
                let resumeMarker = events.count
                try requestPlayback(playing: true)
                try await wait(seconds: 20) {
                    self.events[resumeMarker...].contains { $0.receiverIsPlaying == true } && self.coordinator.isPlaying
                }
                result.completedSteps.append(step)
                try record(
                    PlaybackCheckEvidence.seekVerdict(events[marker...], target: 15, count: 1),
                    as: "receiver_seek_destination", in: &result
                )
                // Keep observing after the receiver's transport overlay has
                // had time to dismiss. Its playing event is not output proof.
                try await Task.sleep(for: .seconds(8))
            }
        } catch {
            result.failure = (error as? PlaybackCheckFailure) ?? (Task.isCancelled ? .interrupted : .applicationError)
            result.failedStep = step
        }

        // Stop always runs, including analysis failures and missing receiver evidence.
        let cleanupDirectory = preparedDirectory ?? coordinator.activePreparedDirectory
        coordinator.stop()
        let deadline = now + 8
        while !coordinator.playbackCheckRuntimeIsIdle, now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        result.cleanupConfirmed =
            coordinator.playbackCheckRuntimeIsIdle
            && (cleanupDirectory.map { !FileManager.default.fileExists(atPath: $0.path) } ?? true)
        if !result.cleanupConfirmed {
            result.failure = .cleanupFailed
            result.failedStep = "stop_and_cleanup"
        } else {
            result.completedSteps.append("stop_and_cleanup")
        }
        result.events = events
        result.elapsedSeconds = now - began
        let outcome =
            result.failure?.rawValue
            ?? (result.unverifiedChecks.isEmpty ? "automatic checks passed" : "controls checked; position unverified")
        print("Clip \(number): \(outcome); audiovisual check pending")
        fflush(nil)
        return result
    }

    private func checkSubtitleSeeks(result: inout PlaybackCheckResult) async throws {
        try await Task.sleep(for: .seconds(4))
        for target in [15.0, 2.0, 88.0] {
            step = "subtitle_single_seek_\(Int(target))"
            var marker = events.count
            try requestPlayback(playing: false)
            try await wait(seconds: 15) {
                PlaybackCheckEvidence.paused(self.events[marker...]) && !self.coordinator.isPlaying
            }
            marker = events.count
            coordinator.seek(to: target)
            try await wait(seconds: 15) {
                PlaybackCheckEvidence.seekCommandsAcknowledged(self.events[marker...], target: target, count: 1)
            }
            try requestPlayback(playing: true)
            try await wait(seconds: 15) {
                self.events[marker...].contains { $0.receiverIsPlaying == true } && self.coordinator.isPlaying
            }
            try record(
                PlaybackCheckEvidence.seekVerdict(events[marker...], target: target, count: 1),
                as: step, in: &result)
            try await Task.sleep(for: .seconds(target == 15 ? 12 : 8))
        }
    }

    private func requestPlayback(playing: Bool) throws {
        guard
            PlaybackCheckControl.request(
                playing: playing, pause: { coordinator.airPlay.pause() }, resume: { coordinator.airPlay.resume() }
            )
        else { throw PlaybackCheckFailure.applicationError }
    }

    private func record(
        _ verdict: PlaybackCheckEvidence.Verdict, as name: String, in result: inout PlaybackCheckResult
    ) throws {
        switch verdict {
        case .confirmed: result.completedSteps.append(name)
        case .missing: result.unverifiedChecks.append(name)
        case .mismatch: throw PlaybackCheckFailure.receiverMismatch
        }
    }

    private func wait(seconds: Double, until condition: () -> Bool) async throws {
        let deadline = now + seconds
        while true {
            try Task.checkCancellation()
            if coordinator.airPlay.isPairingPresented { throw PlaybackCheckFailure.authorizationUnavailable }
            if coordinator.showConversionAlert { throw PlaybackCheckFailure.conversionRequested }
            if coordinator.hasError { throw PlaybackCheckFailure.applicationError }
            if overflowed { throw PlaybackCheckFailure.evidenceLimit }
            if events.contains(where: { ["error", "ended", "stopped"].contains($0.kind) }) {
                throw PlaybackCheckFailure.unexpectedTerminalEvent
            }
            if condition() { return }
            guard now < deadline else { throw PlaybackCheckFailure.timedOut }
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}

@main
@MainActor
enum PlaybackCheckMain {
    private static let identifier = "local.carlosciller.AirCiller.PlaybackChecks"

    static func main() {
        // Validation does not initialize the app, discover a TV or access Keychain.
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            if arguments == ["--check-discovery"] {
                guard Bundle.main.bundleIdentifier == identifier else { throw PlaybackCheckFailure.wrongBuild }
                // Scoped identity/permission probe: no coordinator, credential read,
                // pairing, media preparation, capture or playback.
                let controller = AirPlayController()
                Task { @MainActor in
                    await controller.refreshDevices()
                    print("Discovery completed; receivers found: \(controller.devices.count). No playback was started.")
                    fflush(nil)
                    exit(controller.scanError == nil ? 0 : 1)
                }
                RunLoop.main.run()
                return
            }
            if arguments.count == 2,
                ["--authorize-keychain", "--check-keychain"].contains(arguments[0])
            {
                guard Bundle.main.bundleIdentifier == identifier else { throw PlaybackCheckFailure.wrongBuild }
                guard !arguments[1].isEmpty, arguments[1].utf8.count <= 256 else {
                    throw PlaybackCheckFailure.invalidPlan
                }
                if arguments[0] == "--check-keychain" { try disableKeychainUI() }
                // One explicit read in this exact signed app. No scan, pairing,
                // writes, playback, preferences reset or credential output.
                do {
                    let backend = KeychainAirPlayCredentialBackend(
                        allowInteraction: arguments[0] == "--authorize-keychain")
                    guard let value = try backend.credential(for: arguments[1]),
                        !value.isEmpty
                    else { throw PlaybackCheckFailure.authorizationUnavailable }
                } catch {
                    throw PlaybackCheckFailure.authorizationUnavailable
                }
                print("Existing AirPlay credential is accessible. No Apple TV playback was started.")
                return
            }
            guard arguments.count == 2 || arguments.count == 5 else { throw PlaybackCheckFailure.invalidPlan }
            guard arguments[0] == "--validate-only" || arguments[0] == "--run" else {
                throw PlaybackCheckFailure.invalidPlan
            }
            let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: arguments[1]))
            defer { try? handle.close() }
            let plan = try PlaybackCheckPlan.decode(handle.read(upToCount: 65_537) ?? Data())
            for clip in plan.clips {
                try checkFile(clip.path, maximumSize: 2_147_483_648)
                if let path = clip.externalSubtitle {
                    if ["idx", "sub"].contains(URL(fileURLWithPath: path).pathExtension.lowercased()) {
                        let pair = try ExternalVobSub(url: URL(fileURLWithPath: path))
                        try checkFile(pair.indexURL.path, maximumSize: 4_194_304)
                        try checkFile(pair.bitmapURL.path, maximumSize: 268_435_456)
                    } else {
                        try checkFile(path, maximumSize: 4_194_304)
                    }
                }
                if let path = clip.alternateSubtitle { try checkFile(path, maximumSize: 4_194_304) }
                if let next = clip.nextClip { try checkFile(next.path, maximumSize: 2_147_483_648) }
            }
            if arguments[0] == "--validate-only", arguments.count == 2 {
                print("Playback plan and local file bounds: OK. No media decoding or Apple TV test performed.")
                return
            }
            guard arguments.count == 5, arguments[0] == "--run", arguments[2] == "--report",
                arguments[4] == (plan.selectedProfile == .cancelBitmap ? "--local-only" : "--tv-is-idle")
            else { throw PlaybackCheckFailure.playbackNotAuthorized }
            guard Bundle.main.bundleIdentifier == identifier else { throw PlaybackCheckFailure.wrongBuild }
            try disableKeychainUI()
            let output = URL(fileURLWithPath: arguments[3])
            guard output.pathExtension == "json", !FileManager.default.fileExists(atPath: output.path) else {
                throw PlaybackCheckFailure.invalidPlan
            }
            guard
                !NSWorkspace.shared.runningApplications.contains(where: {
                    $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                        && ($0.bundleIdentifier?.hasPrefix("local.carlosciller.AirCiller") == true
                            || $0.executableURL?.lastPathComponent == "AirCiller")
                })
            else { throw PlaybackCheckFailure.appAlreadyRunning }

            // A crash or interruption leaves an explicit incomplete report, never a pass.
            let incomplete = PlaybackCheckReport(appVersion: "unknown", outcome: "incomplete", failure: .interrupted)
            try JSONEncoder().encode(incomplete).write(to: output, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: output.path)
            UserDefaults.standard.removePersistentDomain(forName: identifier)
            let application = NSApplication.shared
            // Exercise the coordinator and view without ever becoming the user's active app.
            if application.activationPolicy() != .prohibited {
                _ = application.setActivationPolicy(.prohibited)
            }
            guard application.activationPolicy() == .prohibited, !application.isActive else {
                throw PlaybackCheckFailure.wrongBuild
            }
            let delegate = AirCillerAppDelegate()
            application.delegate = delegate
            let coordinator = StreamCoordinator()
            let runner = PlaybackCheckRunner(coordinator: coordinator)
            let view = NSHostingView(rootView: ContentView(coordinator: coordinator, appDelegate: delegate))
            view.frame = NSRect(x: 0, y: 0, width: 1_080, height: 812)
            view.layoutSubtreeIfNeeded()
            Task {
                let report = await runner.run(plan)
                coordinator.stop()
                UserDefaults.standard.removePersistentDomain(forName: identifier)
                do {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    try encoder.encode(report).write(to: output, options: .atomic)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: output.path)
                    print("Report: \(report.outcome). No audiovisual output was captured or verified.")
                    if report.failure == .authorizationUnavailable {
                        print(
                            "Keychain access is unavailable. Authorize this signed check app once with --authorize-keychain; the batch never opens password dialogs."
                        )
                    }
                    exit(report.failure == nil ? 0 : 1)
                } catch {
                    print("Could not save the playback check report.")
                    exit(1)
                }
            }
            withExtendedLifetime((delegate, view, runner)) { application.run() }
        } catch {
            // Decoding errors and OS messages can contain media paths; only export fixed categories.
            print("Playback checks refused: \((error as? PlaybackCheckFailure)?.rawValue ?? "invalidInput")")
            exit(2)
        }
    }

    private static func disableKeychainUI() throws {
        guard ACPlaybackChecksDisableKeychainUI() == 0 else {
            throw PlaybackCheckFailure.authorizationUnavailable
        }
    }

    private static func checkFile(_ path: String, maximumSize: Int64) throws {
        let values = try URL(fileURLWithPath: path).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= maximumSize else {
            throw PlaybackCheckFailure.missingMedia
        }
    }
}
