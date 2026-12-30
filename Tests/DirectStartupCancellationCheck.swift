import AVFoundation
import Foundation

/// Uses the direct-startup ownership checkpoint after a controlled suspension.
/// No media, receiver, daily preferences or installed app is involved.
enum DirectStartupCancellationCheck {
    @MainActor static func run() async throws {
        let coordinator = StreamCoordinator()
        coordinator.beginSyntheticPlaybackSessionForChecks()
        try await coordinator.directStartupCheckpointForChecks(after: {})

        try await expectCancellation {
            try await coordinator.directStartupCheckpointForChecks {
                coordinator.stop()
            }
        }

        coordinator.beginSyntheticPlaybackSessionForChecks()
        try await expectCancellation {
            try await coordinator.directStartupCheckpointForChecks {
                coordinator.stop()
                coordinator.beginSyntheticPlaybackSessionForChecks()
            }
        }
        try require(coordinator.isStreaming, "An old direct startup must leave the replacement session active")
        try require(
            coordinator.playbackPowerIsActiveForChecks, "An old startup must preserve replacement power ownership")

        let entered = Suspension()
        let resume = Suspension()
        let task = Task { @MainActor in
            try await coordinator.directStartupCheckpointForChecks {
                entered.release()
                await resume.wait()
            }
        }
        await entered.wait()
        task.cancel()
        resume.release()
        try await expectCancellation { try await task.value }
        try require(coordinator.isStreaming, "Cancellation must be rejected even while the session ID still matches")
        coordinator.stop()
        try await retirementAfterCancellation()
        try await directPlayerSelection()
        try terminalPlayerCleanup()
        try pairingCancellation()
        print("Direct startup: cancelled and superseded continuations rejected at player checkpoints: OK")
    }

    @MainActor private static func retirementAfterCancellation() async throws {
        let coordinator = StreamCoordinator(libraryRecovery: nil)
        let entered = Suspension()
        let finishing = Suspension()
        let old = try AirCillerStorage.SessionDirectory()
        let next = try AirCillerStorage.SessionDirectory()
        let file = old.url.appendingPathComponent("clip")
        try Data([1]).write(to: file)
        let manager = FileManager.default
        let work = Task { @MainActor in
            entered.release()
            await finishing.wait()
        }
        defer { finishing.release() }
        coordinator.beginSyntheticPlaybackSessionForChecks(directory: old, work: work)
        await entered.wait()
        coordinator.stop()
        coordinator.stop()
        coordinator.beginSyntheticPlaybackSessionForChecks(directory: next)
        await Task.yield()
        try require(work.isCancelled, "Stop must signal the active producer immediately")
        try require(manager.fileExists(atPath: file.path), "Stop deleted a session before its producer returned")
        finishing.release()
        await work.value
        try await waitForRemoval(old.url)
        try require(
            coordinator.isStreaming && coordinator.activePreparedDirectory == next.url
                && manager.fileExists(atPath: next.url.path), "A retiring session removed its replacement")
        coordinator.stop()
        try await waitForRemoval(next.url)
    }

    @MainActor private static func waitForRemoval(_ url: URL) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while FileManager.default.fileExists(atPath: url.path) {
            guard ContinuousClock.now < deadline else { throw Failure(message: "Session cleanup did not finish") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @MainActor private static func directPlayerSelection() async throws {
        typealias Selection = DirectPlayerPreflight.Selection
        let local = AVPlayerItem(asset: AVMutableComposition())
        let served = AVPlayerItem(asset: AVMutableComposition())
        let spanish = Selection(duration: 90, language: "es", forced: false)

        for candidate in [
            spanish, Selection(duration: 89, language: "es", forced: false),
            Selection(duration: 90, language: "en", forced: false),
            Selection(duration: 90, language: "es", forced: true), nil,
        ] {
            let item = try await DirectPlayerPreflight.choose(local: local, served: served) { item in
                if item === served { return spanish }
                guard let candidate else { throw Failure(message: "Local file unavailable") }
                return candidate
            }
            try require(
                item === (candidate == spanish ? local : served),
                "Only a matching local duration and text selection may replace the HTTP player")
        }

        do {
            _ = try await DirectPlayerPreflight.choose(local: local, served: served) { item in
                if item === served { throw AirCillerError.invalidVODPackage("Rejected HTTP") }
                return spanish
            }
            throw Failure(message: "A readable file cannot replace the receiver URL check")
        } catch AirCillerError.invalidVODPackage {}

        let entered = Suspension()
        let resume = Suspension()
        let task = Task { @MainActor in
            _ = try await DirectPlayerPreflight.choose(local: local, served: served) { item in
                if item === local {
                    entered.release()
                    await resume.wait()
                }
                return spanish
            }
        }
        await entered.wait()
        task.cancel()
        resume.release()
        try await expectCancellation { try await task.value }
    }

    @MainActor private static func terminalPlayerCleanup() throws {
        enum Exit: CaseIterable { case stop, remoteStop, error, finished, finishedWhileConnecting }
        let coordinator = StreamCoordinator(libraryRecovery: nil)
        for event in Exit.allCases {
            coordinator.beginSyntheticPlaybackSessionForChecks()
            coordinator.isPreparing = event == .finishedWhileConnecting
            coordinator.isStreaming = !coordinator.isPreparing
            let item = AVPlayerItem(asset: AVMutableComposition())
            coordinator.player.replaceCurrentItem(with: item)
            try require(coordinator.player.currentItem === item, "Local player must have a test item")
            switch event {
            case .stop: coordinator.stop()
            case .remoteStop: coordinator.airPlay.onPlaybackStopped?()
            case .error: coordinator.airPlay.onPlaybackError?("Synthetic rejection")
            case .finished, .finishedWhileConnecting: coordinator.airPlay.onPlaybackEnded?()
            }
            try require(coordinator.player.currentItem == nil, "\(event) must detach the local player item")
            try require(
                !coordinator.isPreparing && !coordinator.isStreaming && !coordinator.isPlaying
                    && !coordinator.playbackPowerIsActiveForChecks,
                "\(event) must end playback without leaving a pending start")
        }
    }

    @MainActor private static func pairingCancellation() throws {
        let coordinator = StreamCoordinator()
        coordinator.beginSyntheticAuthorizationRenewalForChecks()
        try require(coordinator.playbackPowerIsActiveForChecks, "Autoplay must stay awake through authorization")
        coordinator.airPlay.cancelPairing()
        try require(
            !coordinator.playbackPowerIsActiveForChecks, "Cancelling authorization must release transition power")
        try require(!coordinator.isPreparing && !coordinator.isStreaming, "Cancellation must leave no pending playback")

        coordinator.beginSyntheticAuthorizationRenewalForChecks()
        coordinator.stop(resetStatus: false, preservingTransition: true)
        try require(
            coordinator.playbackPowerIsActiveForChecks,
            "Teardown of old pairing must not release a replacement transition")
        coordinator.beginSyntheticPlaybackSessionForChecks()
        coordinator.status = "replacement"
        coordinator.airPlay.cancelPairing()
        try require(
            coordinator.isStreaming && coordinator.status == "replacement"
                && coordinator.playbackPowerIsActiveForChecks,
            "A late pairing cancellation must not alter a replacement session")
        coordinator.stop()
    }

    @MainActor private static func expectCancellation(_ operation: () async throws -> Void) async throws {
        do {
            try await operation()
            throw Failure(message: "A retired direct startup resumed")
        } catch is CancellationError {}
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(message: message) }
    }

    private struct Failure: Error { let message: String }

    @MainActor private final class Suspension {
        private var continuation: CheckedContinuation<Void, Never>?
        private var released = false

        func wait() async {
            if released { return }
            await withCheckedContinuation { continuation = $0 }
        }

        func release() {
            released = true
            continuation?.resume()
            continuation = nil
        }
    }
}
