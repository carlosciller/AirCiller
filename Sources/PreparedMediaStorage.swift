import AppKit

extension AirCillerStorage {
    static let maintenance = Maintenance(temporaryRoot: FileManager.default.temporaryDirectory) {
        ["local.carlosciller.AirCiller", "local.carlosciller.AirCiller.PlaybackChecks"].contains(where: hasRunningPeer)
    }

    static func hasRunningPeer(_ bundleID: String) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains {
            $0.processIdentifier != getpid() && !$0.isTerminated
        }
    }

    /// A lazily created actor with no scanning, timers or server at startup.
    /// All preparation and visible Settings actions share this one owner.
    static let preparedMediaCache = PreparedMediaCache(
        rootDirectory: preparedMediaCacheDirectory(), limitBytes: preparedMediaCacheLimitBytes)

    static func setPreparedMediaCacheLimitGiB(_ value: Int, cache: PreparedMediaCache) async throws {
        let limit = savePreparedMediaCacheLimitGiB(value)
        try await cache.setLimitBytes(Int64(limit) * 1_024 * 1_024 * 1_024)
    }
}
