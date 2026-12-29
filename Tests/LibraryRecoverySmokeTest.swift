import Foundation

@main
struct LibraryRecoverySmokeTest {
    struct Failure: Error { let message: String }
    static func require(_ value: Bool, _ message: String) throws {
        if !value { throw Failure(message: message) }
    }

    @MainActor
    static func main() throws {
        let suite = "AirCiller.RecoveryTest.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let recovery = LibraryRecovery(defaults: defaults, archive: .init(directory: root))
        try require(recovery.inspect().isEmpty, "First launch without library is not an error")
        let item = QueueMediaItem(
            path: "/synthetic/Episode.mkv", title: "Episode", seasonID: "/synthetic",
            lastPosition: 123, duration: 900, watched: true)
        HistoryStore.saveQueue([item], defaults: defaults)
        HistoryStore.saveRecent([], defaults: defaults)
        HistoryStore.saveSeasons(
            [SeasonFolder(path: "/synthetic", title: "Season", isExpanded: false)], defaults: defaults)
        let validQueue = defaults.data(forKey: HistoryStore.queueKey)!
        let validSeasons = defaults.data(forKey: HistoryStore.seasonsKey)!
        try require(recovery.inspect().isEmpty, "Current format checkpoints without changing library")
        try require(defaults.data(forKey: HistoryStore.queueKey) == validQueue, "Startup keeps exact current bytes")

        let damaged = Data("[{\"path\":\"/synthetic/Episode.mkv\"}, broken".utf8)
        defaults.set(damaged, forKey: HistoryStore.queueKey)
        let issues = recovery.inspect()
        try require(issues.count == 1 && issues[0].problem == .malformedData, "Partial corruption is scoped")
        try require(defaults.data(forKey: HistoryStore.queueKey) == damaged, "Inspection never resets damage")
        try require(defaults.data(forKey: HistoryStore.seasonsKey) == validSeasons, "Unchanged collection retained")
        try require(HistoryStore.loadQueue(defaults: defaults).isEmpty, "Invalid input is not partially guessed")
        HistoryStore.saveQueue([], defaults: defaults)
        try require(
            defaults.data(forKey: HistoryStore.queueKey) == damaged, "Later saves cannot replace unreadable data")
        try require(recovery.inspect().count == 1, "Repeated launch retains the same issue")
        // Simulate interruption after the archive is marked resolved but before
        // preferences change. Startup must reopen the same incident, not reset.
        try recovery.archive.markResolved(damaged, collection: .queue)
        try require(recovery.inspect().count == 1, "Interrupted restoration remains visible")
        try require(
            try recovery.archive.read(.queue, slot: .incident)?.resolvedAt == nil,
            "Interrupted restore reopens the incident")
        try require(defaults.data(forKey: HistoryStore.queueKey) == damaged, "Interrupted restore preserves original")
        try recovery.restore(issues[0], resolution: .checkpoint)
        try require(HistoryStore.loadQueue(defaults: defaults) == [item], "Explicit restore keeps order and progress")
        try require(
            try recovery.archive.read(.queue, slot: .incident)?.payload == damaged,
            "Restore retains the failed bytes")
        // Restoring the same prompt again must not overwrite a now-valid list.
        do {
            try recovery.restore(issues[0], resolution: .checkpoint)
            throw Failure(message: "Stale recovery accepted")
        } catch LibraryRecovery.Failure.changedSinceInspection {}

        defaults.set(Data("second different failure".utf8), forKey: HistoryStore.queueKey)
        let repeated = recovery.inspect()
        try require(repeated.first?.problem == .malformedData, "New failure after recovery remains recoverable")
        try require(
            try recovery.archive.read(.queue, slot: .previousIncident)?.payload == damaged,
            "First resolved failure is retained separately")
        defaults.set(Data("third failure before resolution".utf8), forKey: HistoryStore.queueKey)
        let unresolved = recovery.inspect()
        try require(
            unresolved.first?.problem == .archive(.occupiedIncident), "Unresolved incident cannot be overwritten")
        do {
            try recovery.restore(unresolved[0], resolution: .reset)
            throw Failure(message: "Unpreserved second failure replaced")
        } catch LibraryRecoveryArchive.Failure.occupiedIncident {}
        try require(
            defaults.data(forKey: HistoryStore.queueKey) == Data("third failure before resolution".utf8),
            "Second failure remains live when preservation is blocked")

        // Total corruption and incompatible data are distinct, independently
        // recoverable collections. No valid checkpoint means no restore offer.
        defaults.set(Data("not json".utf8), forKey: HistoryStore.recentKey)
        defaults.set(Data("{\"version\":99}".utf8), forKey: HistoryStore.seasonsKey)
        let total = recovery.inspect()
        try require(total.count == 3, "Total corruption reports every collection")
        let seasonsIssue = total.first { $0.collection == .seasons }!
        try require(
            seasonsIssue.problem == .unrecognizedFormat, "Newer or unknown format is not labeled malformed JSON")
        try recovery.restore(seasonsIssue, resolution: .checkpoint)
        try require(defaults.data(forKey: HistoryStore.seasonsKey) == validSeasons, "Season expansion restored")
        let recentIssue = total.first { $0.collection == .recent }!
        try recovery.restore(recentIssue, resolution: .reset)
        try require(
            defaults.data(forKey: HistoryStore.recentKey) == Data("[]".utf8),
            "Explicit empty recovery only affects selected collection")

        defaults.set(validQueue, forKey: HistoryStore.queueKey)
        var smallArchive = LibraryRecoveryArchive(directory: root.appendingPathComponent("bounded"))
        smallArchive.maximumRecordBytes = 32
        let bounded = LibraryRecovery(defaults: defaults, archive: smallArchive)
        try require(bounded.inspect().contains { $0.problem == .archive(.tooLarge) }, "Archive limit is visible")
        try require(
            defaults.data(forKey: HistoryStore.queueKey) == validQueue, "Archive failure leaves valid data intact")
        try checkExternalRepair(defaults: defaults, directory: root.appendingPathComponent("external"), item: item)
        try checkDuplicateFiles(defaults: defaults, directory: root.appendingPathComponent("duplicates"), item: item)
        print(
            "Library recovery: startup, corruption, repeated failures, explicit restore, stale prompts and bounds: OK")
    }

    @MainActor
    private static func checkExternalRepair(defaults: UserDefaults, directory: URL, item: QueueMediaItem) throws {
        let recovery = LibraryRecovery(defaults: defaults, archive: .init(directory: directory))
        let key = HistoryStore.queueKey
        let original = try JSONEncoder().encode([item])
        defaults.set(original, forKey: key)
        try require(recovery.inspect().isEmpty, "Baseline checkpoint before external repair")
        let failure = Data("failed".utf8)
        defaults.set(failure, forKey: key)
        try require(recovery.inspect().first?.checkpoint?.payload == original, "Keep the last usable checkpoint")
        defaults.set(Data("[]".utf8), forKey: key)
        _ = recovery.inspect()
        try require(
            try recovery.archive.read(.queue, slot: .checkpoint)?.payload == original
                && recovery.archive.read(.queue, slot: .incident)?.resolvedAt == nil,
            "An empty fallback does not silently resolve damage or replace the useful copy")
        var fixed = item
        fixed.lastPosition = 456
        fixed.displayTitleOverride = "Restored title"
        let repaired = try JSONEncoder().encode([fixed])
        defaults.set(repaired, forKey: key)
        try require(recovery.inspect().isEmpty, "Valid external repair is readable")
        let next = Data("failed again".utf8)
        defaults.set(next, forKey: key)
        let issue = recovery.inspect().first
        guard let issue, issue.problem == .malformedData, issue.checkpoint?.payload == repaired else {
            throw Failure(message: "The next failure must offer the externally repaired list")
        }
        try require(try recovery.archive.read(.queue, slot: .previousIncident)?.payload == failure, "Old data retained")
        try require(try recovery.archive.read(.queue, slot: .incident)?.payload == next, "New data retained")
        try recovery.restore(issue, resolution: .checkpoint)
        try require(
            defaults.data(forKey: key) == repaired,
            "Restore the repaired title and progress, not the old values")
        print("External repair followed by new damage retains both incidents and the latest valid data: OK")
    }

    @MainActor
    private static func checkDuplicateFiles(defaults: UserDefaults, directory: URL, item: QueueMediaItem) throws {
        let recovery = LibraryRecovery(defaults: defaults, archive: .init(directory: directory))
        let recent = RecentMediaItem(
            path: item.path, title: item.title, lastOpened: Date(), lastPosition: 90, duration: 900)
        HistoryStore.saveQueue([item], defaults: defaults)
        HistoryStore.saveRecent([recent], defaults: defaults)
        let savedQueue = defaults.data(forKey: HistoryStore.queueKey)
        let savedRecent = defaults.data(forKey: HistoryStore.recentKey)
        try require(recovery.inspect().isEmpty, "a file can appear in both playlists and recents")

        var other = item
        other.lastPosition = 732
        other.seasonID = nil
        var newer = recent
        newer.lastPosition = 233
        HistoryStore.saveQueue([item, other], defaults: defaults)
        HistoryStore.saveRecent([newer, recent], defaults: defaults)
        try require(
            defaults.data(forKey: HistoryStore.queueKey) == savedQueue
                && defaults.data(forKey: HistoryStore.recentKey) == savedRecent,
            "an ambiguous write cannot replace a valid list")

        let queueConflict = try JSONEncoder().encode([item, other])
        let recentConflict = try JSONEncoder().encode([newer, recent])
        defaults.set(queueConflict, forKey: HistoryStore.queueKey)
        defaults.set(recentConflict, forKey: HistoryStore.recentKey)
        let issues = recovery.inspect()
        try require(
            issues.count == 2 && issues.allSatisfy { $0.problem == .duplicateFiles && $0.checkpoint != nil }
                && HistoryStore.loadQueue(defaults: defaults).isEmpty
                && HistoryStore.loadRecent(defaults: defaults).isEmpty,
            "conflicting identities do not reach the native lists")
        HistoryStore.saveQueue([], defaults: defaults)
        HistoryStore.saveRecent([], defaults: defaults)
        try require(
            defaults.data(forKey: HistoryStore.queueKey) == queueConflict
                && defaults.data(forKey: HistoryStore.recentKey) == recentConflict,
            "an empty fallback cannot overwrite either conflict")
        for issue in issues { try recovery.restore(issue, resolution: .checkpoint) }
        try require(
            defaults.data(forKey: HistoryStore.queueKey) == savedQueue
                && defaults.data(forKey: HistoryStore.recentKey) == savedRecent,
            "recovery uses the previous exact checkpoints, not the conflicting lists")
        try require(
            try recovery.archive.read(.queue, slot: .incident)?.payload == queueConflict
                && recovery.archive.read(.recent, slot: .incident)?.payload == recentConflict,
            "explicit restore preserves the original conflicting entries")

        let initial = LibraryRecovery(
            defaults: defaults, archive: .init(directory: directory.appendingPathComponent("none")))
        let second = QueueMediaItem(path: "/other/Episode.mkv", title: "Episode", lastPosition: 42, watched: false)
        let film = QueueMediaItem(path: "/film.mkv", title: "Movie", lastPosition: 1.125)
        let items = [item, second, film, other, second, other]
        var raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(items)) as! [[String: Any]]
        raw[3]["futureField"] = ["speed": 0.8]
        let payload = try JSONSerialization.data(withJSONObject: raw)
        defaults.set(payload, forKey: HistoryStore.queueKey)
        defaults.set(recentConflict, forKey: HistoryStore.recentKey)
        let withoutCopies = initial.inspect()
        guard let queue = withoutCopies.first(where: { $0.collection == .queue }),
            let history = withoutCopies.first(where: { $0.collection == .recent })
        else { throw Failure(message: "missing collections for a first launch with duplicates") }
        try require(
            queue.checkpoint == nil && history.checkpoint == nil
                && queue.duplicates.map(\.id) == [item.id, second.id]
                && queue.duplicates.map { $0.entries.map(\.id) } == [[0, 3, 5], [1, 4]],
            "distinct paths with the same filename have independent choices in saved order")
        let invalid: [LibraryRecovery.Resolution] = [
            .reset, .keepEntries([:]), .keepEntries([item.id: 0]),
            .keepEntries([item.id: 1, second.id: 0]), .keepEntries([item.id: 3, second.id: 4, film.id: 2]),
        ]
        for resolution in invalid {
            do {
                try initial.restore(queue, resolution: resolution)
                throw Failure(message: "an invalid choice replaced the originals")
            } catch LibraryRecovery.Failure.invalidSelection {}
        }
        let choice = LibraryRecovery.Resolution.keepEntries([item.id: 3, second.id: 1])
        try require(defaults.data(forKey: HistoryStore.queueKey) == payload, "invalid choices preserve exact data")
        defaults.set(queueConflict, forKey: HistoryStore.queueKey)
        do {
            try initial.restore(queue, resolution: choice)
            throw Failure(message: "a stale choice was accepted")
        } catch LibraryRecovery.Failure.changedSinceInspection {}
        defaults.set(payload, forKey: HistoryStore.queueKey)
        try initial.restore(queue, resolution: choice)
        let updated = defaults.data(forKey: HistoryStore.queueKey)!
        let kept = try JSONSerialization.jsonObject(with: updated) as! [[String: Any]]
        try require(
            HistoryStore.loadQueue(defaults: defaults) == [second, film, other]
                && kept.count == 3 && (kept[2]["futureField"] as? [String: Double])?["speed"] == 0.8
                && defaults.data(forKey: HistoryStore.recentKey) == recentConflict,
            "kept records retain their positions, flags, unknown metadata and order; Recents stays intact")
        try initial.restore(history, resolution: .keepEntries([item.id: 0]))
        try require(
            initial.inspect().isEmpty && HistoryStore.loadRecent(defaults: defaults) == [newer]
                && defaults.data(forKey: HistoryStore.queueKey) == updated,
            "Recents can be resolved independently without a checkpoint")
        try require(
            try initial.archive.read(.queue, slot: .incident)?.payload == payload
                && initial.archive.read(.recent, slot: .incident)?.payload == recentConflict,
            "the original bytes remain recoverable after individual selection")
    }
}
