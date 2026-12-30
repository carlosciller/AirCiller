import Foundation

@main
struct StorageRecoverySmokeTest {
    static func main() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("AirCiller-Storage-Recovery-\(UUID())")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }

        let active = try fixtureDirectory(in: root, name: "AirCiller-\(UUID())")
        let activeAlias = root.appendingPathComponent("active-alias")
        try manager.createSymbolicLink(at: activeAlias, withDestinationURL: active)
        let removable = try fixtureDirectory(in: root, name: "AirCiller-\(UUID())")
        let unrelated = try fixtureDirectory(in: root, name: "AirCiller-Downloads")
        let similarlyNamedFile = root.appendingPathComponent("AirCiller-\(UUID())")
        try Data("Not a prepared directory".utf8).write(to: similarlyNamedFile)
        let denied = root.appendingPathComponent("AirCiller-\(UUID())")
        try manager.createDirectory(at: denied, withIntermediateDirectories: true)
        try Data("Synthetic cache fixture".utf8).write(to: denied.appendingPathComponent("clip.m4s"))
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: denied.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path) }

        var reportedFailure = false
        do {
            try AirCillerStorage.clearPreparedMedia(in: root, excluding: activeAlias)
        } catch {
            reportedFailure = true
        }
        let retained = manager.fileExists(atPath: denied.appendingPathComponent("clip.m4s").path)
        guard reportedFailure, retained else {
            throw NSError(
                domain: "StorageRecoverySmokeTest", code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Refused deletion: reportedFailure=\(reportedFailure), retained=\(retained)"
                ]
            )
        }
        print("Refused temporary-cache deletion is surfaced: OK")

        precondition(!manager.fileExists(atPath: removable.path), "Other removable directories must still be cleared")
        precondition(manager.fileExists(atPath: active.appendingPathComponent("clip.m4s").path))
        precondition(manager.fileExists(atPath: unrelated.appendingPathComponent("clip.m4s").path))
        precondition(manager.fileExists(atPath: similarlyNamedFile.path))
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path)
        try AirCillerStorage.clearPreparedMedia(in: root, excluding: active)
        precondition(!manager.fileExists(atPath: denied.path), "Retry must remove the previously refused fixture")
        precondition(manager.fileExists(atPath: active.appendingPathComponent("clip.m4s").path))
        try expectFailure {
            try AirCillerStorage.clearPreparedMedia(in: root.appendingPathComponent("unavailable-root"))
        }
        print("Partial cleanup, retry, active-session/alias exclusion, unrelated files and failed enumeration: OK")

        try verifySubtitleCache(in: root)
        try verifyCleanupBoundaries(in: root)
        try verifyLiveSession(in: root)
        try verifyExitCleanup(in: root)
        try await verifyLaunchMaintenance(in: root)
        try await verifyLegacyCoexistence(in: root)
        verifyPreparedCacheState()
        verifyCleanupAvailability()
    }

    private static func verifyLegacyCoexistence(in root: URL) async throws {
        let manager = FileManager.default
        let shared = root.appendingPathComponent("SharedAcrossVersions")
        try manager.createDirectory(at: shared, withIntermediateDirectories: false)
        let legacy = try fixtureDirectory(in: shared, name: "AirCiller-\(UUID())")
        let stale = try fixtureDirectory(in: shared, name: "AirCiller-Session-\(UUID())")
        let subtitles = shared.appendingPathComponent("Missing")
        let peer = AirCillerStorage.Maintenance(temporaryRoot: shared, subtitles: subtitles, hasPeer: { true })
        try await peer.clearTemporaryMedia(excluding: nil)
        precondition(manager.fileExists(atPath: legacy.path), "Pre-lease peer may still be serving this clip")
        precondition(!manager.fileExists(atPath: stale.path))
        let whileOpen = await peer.measure(excluding: nil)
        precondition(whileOpen.preparedMediaBytes == 0)
        let alone = AirCillerStorage.Maintenance(temporaryRoot: shared, subtitles: subtitles)
        await alone.cleanAtLaunch()
        precondition(!manager.fileExists(atPath: legacy.path))
    }

    private static func verifyLaunchMaintenance(in root: URL) async throws {
        let manager = FileManager.default
        let folder = root.appendingPathComponent("Launch")
        let subtitles = folder.appendingPathComponent("Subtitles")
        try manager.createDirectory(at: subtitles, withIntermediateDirectories: true)
        try Data([1, 2]).write(to: subtitles.appendingPathComponent("recent.vtt"))
        let maintenance = AirCillerStorage.Maintenance(temporaryRoot: folder, subtitles: subtitles)
        let stale = try fixtureDirectory(in: folder, name: "AirCiller-\(UUID())")
        async let cleanup: Void = maintenance.cleanAtLaunch()
        let session = try AirCillerStorage.SessionDirectory(in: folder)
        let file = session.url.appendingPathComponent("live.m4s")
        try Data([3, 4, 5]).write(to: file)
        await cleanup
        try await maintenance.clearTemporaryMedia(excluding: nil)
        let initial = await maintenance.measure(excluding: nil)
        precondition(initial == AirCillerStorageSnapshot(subtitleCacheBytes: 2, preparedMediaBytes: 0))
        precondition(!manager.fileExists(atPath: stale.path))
        try await maintenance.clearSubtitles()
        let cleared = await maintenance.measure(excluding: nil)
        precondition(cleared.subtitleCacheBytes == 0)
        withExtendedLifetime(session) {
            precondition(manager.fileExists(atPath: file.path))
        }
        print("Startup and Settings cleanup protect new playback and refresh usage: OK")
    }

    @MainActor private static func verifyExitCleanup(in root: URL) throws {
        let queue = AirCillerStorage.SessionCleanup()
        let sessions = try (1...3).map { _ in try AirCillerStorage.SessionDirectory(in: root) }
        for session in sessions {
            try Data([1]).write(to: session.url.appendingPathComponent("clip"))
            queue.retire(session, after: nil)
        }
        queue.finishReadyRemovals()
        precondition(queue.isIdle && sessions.allSatisfy { !FileManager.default.fileExists(atPath: $0.url.path) })
        print("Exit cleanup drains retired sessions before returning: OK")
    }

    private static func verifyLiveSession(in root: URL) throws {
        let manager = FileManager.default
        let directory = root.appendingPathComponent("SharedRoot")
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        let live: URL
        do {
            let session = try AirCillerStorage.SessionDirectory(in: directory)
            live = session.url
            let file = live.appendingPathComponent("clip.m4s")
            try Data([1, 2, 3]).write(to: file)
            let stale = try fixtureDirectory(in: directory, name: "AirCiller-\(UUID())")
            try withExtendedLifetime(session) {
                let expected = try Data(contentsOf: stale.appendingPathComponent("clip.m4s")).count
                let snapshot = AirCillerStorage.snapshot(subtitles: nil, temporaryRoot: directory)
                precondition(snapshot.preparedMediaBytes == Int64(expected))
                try AirCillerStorage.clearPreparedMedia(in: directory)
                precondition(!manager.fileExists(atPath: stale.path))
                precondition(manager.fileExists(atPath: file.path))
            }
        }
        let snapshot = AirCillerStorage.snapshot(subtitles: nil, temporaryRoot: directory)
        precondition(snapshot.preparedMediaBytes == 3)
        try AirCillerStorage.clearPreparedMedia(in: directory)
        precondition(!manager.fileExists(atPath: live.path))
        print("Cleanup leaves a live session alone and reclaims it after its owner exits: OK")
    }

    private static func verifyCleanupBoundaries(in root: URL) throws {
        let manager = FileManager.default
        let outside = try fixtureDirectory(in: root, name: "Unrelated")
        let movie = outside.appendingPathComponent("clip.m4s")
        let original = try Data(contentsOf: movie)
        let stale = try fixtureDirectory(in: outside, name: "AirCiller-\(UUID())")
        let link = root.appendingPathComponent("Link", isDirectory: true)
        try manager.createSymbolicLink(at: link, withDestinationURL: outside)
        let file = root.appendingPathComponent("FileInsteadOfCache")
        try original.write(to: file)
        let nested = try fixtureDirectory(in: outside, name: "SubtitleOCR")
        let nestedLink = link.appendingPathComponent("SubtitleOCR", isDirectory: true)
        for unsafe in [link, nestedLink, file] {
            let snapshot = AirCillerStorage.snapshot(subtitles: unsafe, temporaryRoot: link)
            precondition(snapshot.subtitleCacheBytes == nil && snapshot.preparedMediaBytes == nil)
            try expectFailure { _ = try AirCillerStorage.pruneFiles(in: unsafe, limitBytes: 0) }
            try expectFailure { try AirCillerStorage.clearSubtitleCache(in: unsafe) }
            try expectFailure {
                try AirCillerStorage.writeCachedSubtitle(Data([9]), to: unsafe.appendingPathComponent("caption.vtt"))
            }
        }
        let output = root.appendingPathComponent("OCR").appendingPathComponent("caption.vtt")
        try AirCillerStorage.writeCachedSubtitle(Data([1]), to: output)
        try AirCillerStorage.writeCachedSubtitle(Data([2]), to: output)
        precondition((try? Data(contentsOf: output)) == Data([2]))
        try manager.removeItem(at: output)
        try manager.createSymbolicLink(at: output, withDestinationURL: movie)
        try expectFailure { try AirCillerStorage.writeCachedSubtitle(Data([9]), to: output) }
        try manager.removeItem(at: output)
        try manager.linkItem(at: movie, to: output)
        try expectFailure { try AirCillerStorage.writeCachedSubtitle(Data([9]), to: output) }
        try expectFailure { try AirCillerStorage.clearPreparedMedia(in: link) }
        for url in [file, movie, nested.appendingPathComponent("clip.m4s"), stale.appendingPathComponent("clip.m4s")] {
            precondition((try? Data(contentsOf: url)) == original)
        }
        precondition(manager.fileExists(atPath: link.path))
        print("Cleanup refuses linked roots and regular files in place of caches: OK")
    }

    private static func verifySubtitleCache(in root: URL) throws {
        let manager = FileManager.default
        let directory = try fixtureDirectory(in: root, name: "SubtitleOCR")
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        try expectFailure { try AirCillerStorage.clearSubtitleCache(in: directory) }
        precondition(manager.fileExists(atPath: directory.appendingPathComponent("clip.m4s").path))
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try AirCillerStorage.clearSubtitleCache(in: directory)
        precondition(!manager.fileExists(atPath: directory.path))
        try AirCillerStorage.clearSubtitleCache(in: directory)
        print("Subtitle-cache clear failure, retry and already-empty result: OK")
    }

    private static func verifyPreparedCacheState() {
        var state = PreparedCacheSettingsState()
        precondition(state.sizeBytes == nil && !state.sizeReadFailed && state.operationFailure == nil)
        state.failedToReadSize()
        precondition(state.sizeBytes == nil && state.sizeReadFailed)
        state.receivedSize(512)
        precondition(state.sizeBytes == 512 && !state.sizeReadFailed)

        state.beginOperation()
        state.failedOperation(.clear)
        state.receivedSize(256)
        precondition(state.sizeBytes == 256 && state.operationFailure == .clear && !state.sizeReadFailed)
        state.failedToReadSize()
        precondition(state.sizeReadFailed && state.operationFailure == .clear)
        state.beginOperation()
        precondition(state.operationFailure == nil && state.sizeReadFailed)
        state.receivedSize(0)
        precondition(state.sizeBytes == 0 && !state.sizeReadFailed && state.operationFailure == nil)

        state.beginOperation()
        state.failedOperation(.trim)
        state.receivedSize(128)
        precondition(state.operationFailure == .trim && !state.sizeReadFailed)
        state.beginOperation()
        state.receivedSize(64)
        precondition(state.operationFailure == nil && state.sizeBytes == 64)
        print("Cache-size recovery clears stale read errors, retains clear/trim failures and permits retry: OK")
    }

    private static func fixtureDirectory(in root: URL, name: String) throws -> URL {
        let directory = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("Synthetic cache fixture".utf8).write(to: directory.appendingPathComponent("clip.m4s"))
        return directory
    }

    private static func verifyCleanupAvailability() {
        for bytes: Int64? in [nil, 0, 128] {
            for previousFailure in [false, true] {
                precondition(
                    !CacheCleanupAvailability.canClear(
                        reportedBytes: bytes, previousFailure: previousFailure, busy: true)
                )
                let available = CacheCleanupAvailability.canClear(
                    reportedBytes: bytes, previousFailure: previousFailure, busy: false)
                precondition(available == (bytes != 0 || previousFailure))
            }
        }
        precondition(CacheCleanupAvailability.canClear(reportedBytes: 0, previousFailure: true, busy: false))
        print("Cleanup retry stays available after failed reads report zero, while busy sessions remain protected: OK")
    }

    private static func expectFailure(_ operation: () throws -> Void) throws {
        do {
            try operation()
        } catch {
            return
        }
        throw NSError(domain: "StorageRecoverySmokeTest.ExpectedFailure", code: 2)
    }
}
