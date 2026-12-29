import Darwin
import Foundation

struct AirCillerStorageSnapshot: Equatable, Sendable {
    // Missing folders are empty. Unreadable folders have no reliable count.
    let subtitleCacheBytes: Int64?
    let preparedMediaBytes: Int64?
}

enum AirCillerStorage {
    // Serialize launch cleanup and Settings operations away from the main
    // actor. Session leases protect media even if Play starts during a sweep.
    actor Maintenance {
        private let temporaryRoot: URL
        private let subtitleRoot: URL?
        private let hasPeer: @Sendable () -> Bool

        init(temporaryRoot: URL, subtitles: URL? = nil, hasPeer: @escaping @Sendable () -> Bool = { false }) {
            self.temporaryRoot = temporaryRoot
            subtitleRoot = subtitles
            self.hasPeer = hasPeer
        }

        private func subtitles() throws -> URL {
            try subtitleRoot ?? subtitleCacheDirectory()
        }

        func cleanAtLaunch() {
            try? clearTemporaryMedia(excluding: nil)
            try? trimSubtitles()
        }

        func measure(excluding active: URL?) -> AirCillerStorageSnapshot {
            AirCillerStorage.snapshot(
                subtitles: try? subtitles(), temporaryRoot: temporaryRoot, excluding: active, hasPeer: hasPeer)
        }

        func trimSubtitles() throws {
            _ = try pruneFiles(in: subtitles(), limitBytes: subtitleCacheLimitBytes)
        }

        func clearSubtitles() throws {
            try clearSubtitleCache(in: subtitles())
        }

        func clearTemporaryMedia(excluding active: URL?) throws {
            try clearPreparedMedia(in: temporaryRoot, excluding: active, hasPeer: hasPeer)
        }
    }

    static let subtitleCacheLimitOptionsMB = [128, 256, 512, 1_024, 2_048]
    static let defaultSubtitleCacheLimitMB = 512
    static let preparedMediaCacheLimitOptionsGiB = [0, 4, 8, 16, 32, 64]
    static let defaultPreparedMediaCacheLimitGiB = 8

    private static let subtitleCacheLimitKey = "subtitleOCRCacheLimitMB"
    private static let preparedMediaCacheLimitKey = "preparedHLSCacheLimitGiB"

    static var preparedMediaCacheLimitGiB: Int {
        preparedMediaCacheLimitGiB(in: .standard)
    }

    static var preparedMediaCacheLimitBytes: Int64 {
        Int64(preparedMediaCacheLimitGiB) * 1_024 * 1_024 * 1_024
    }

    static func preparedMediaCacheLimitGiB(in defaults: UserDefaults) -> Int {
        // Zero is an explicit Off choice, not the default for a missing key.
        guard let saved = defaults.object(forKey: preparedMediaCacheLimitKey) as? Int,
            preparedMediaCacheLimitOptionsGiB.contains(saved)
        else { return defaultPreparedMediaCacheLimitGiB }
        return saved
    }

    @discardableResult
    static func savePreparedMediaCacheLimitGiB(_ value: Int, in defaults: UserDefaults = .standard) -> Int {
        let safeValue =
            preparedMediaCacheLimitOptionsGiB.contains(value)
            ? value : defaultPreparedMediaCacheLimitGiB
        defaults.set(safeValue, forKey: preparedMediaCacheLimitKey)
        return safeValue
    }

    static func preparedMediaCacheDirectory() -> URL {
        URL.cachesDirectory
            .appendingPathComponent("local.carlosciller.AirCiller", isDirectory: true)
            .appendingPathComponent("PreparedHLS", isDirectory: true)
    }

    static var subtitleCacheLimitMB: Int {
        let saved = UserDefaults.standard.integer(forKey: subtitleCacheLimitKey)
        return subtitleCacheLimitOptionsMB.contains(saved) ? saved : defaultSubtitleCacheLimitMB
    }

    static var subtitleCacheLimitBytes: Int64 {
        Int64(subtitleCacheLimitMB) * 1_024 * 1_024
    }

    static func saveSubtitleCacheLimitMB(_ value: Int) {
        let safeValue =
            subtitleCacheLimitOptionsMB.contains(value)
            ? value
            : defaultSubtitleCacheLimitMB
        UserDefaults.standard.set(safeValue, forKey: subtitleCacheLimitKey)
    }

    static func subtitleCacheDirectory() throws -> URL {
        #if AIRCILLER_PLAYBACK_CHECKS
            if let trace = BitmapCancellationTrace.current { return trace.cacheDirectory }
        #endif
        guard
            let base = FileManager.default.urls(
                for: .cachesDirectory,
                in: .userDomainMask
            ).first
        else {
            throw AirCillerError.subtitlePreparationFailed(
                "macOS no proporcionó una carpeta de caché para el OCR."
            )
        }
        let directory =
            base
            .appendingPathComponent("local.carlosciller.AirCiller", isDirectory: true)
            .appendingPathComponent("SubtitleOCR", isDirectory: true)
        _ = try subtitleDirectoryExists(directory)
        return directory
    }

    static func snapshot(
        subtitles: URL?, temporaryRoot: URL, excluding activeDirectory: URL? = nil,
        hasPeer: () -> Bool = { false }
    ) -> AirCillerStorageSnapshot {
        AirCillerStorageSnapshot(
            subtitleCacheBytes: subtitles.flatMap { root in
                measuredBytes(in: root) { try subtitleDirectoryExists(root) ? [root] : [] }
            },
            preparedMediaBytes: measuredBytes(in: temporaryRoot) {
                try readPreparedMediaDirectories(in: temporaryRoot, excluding: activeDirectory, hasPeer: hasPeer)
            })
    }

    // Validate, read and refresh the same file. A stale link must never turn
    // into another file's captions or change the original's modification date.
    static func cachedSubtitle<Result>(at url: URL, sources: [URL], parse: (String) -> Result?) -> Result? {
        guard (try? subtitleDirectoryExists(url.deletingLastPathComponent())) == true else { return nil }
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var attributes = stat()
        guard fstat(descriptor, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
            attributes.st_nlink == 1, attributes.st_size > 0,
            attributes.st_size <= 128 * 1_024 * 1_024,
            sources.allSatisfy({ unchanged($0, since: attributes.st_mtimespec) }),
            let data = try? file.read(upToCount: Int(attributes.st_size) + 1),
            data.count == attributes.st_size, let text = String(data: data, encoding: .utf8),
            let result = parse(text)
        else { return nil }
        _ = futimes(descriptor, nil)
        return result
    }

    // Replacing a file can preserve its name, size and modification date.
    // Its filesystem change time still advances, even through an alias.
    private static func unchanged(_ source: URL, since cached: timespec) -> Bool {
        var attributes = stat()
        guard stat(source.path, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG else { return false }
        let changed = attributes.st_ctimespec
        return (changed.tv_sec, changed.tv_nsec) <= (cached.tv_sec, cached.tv_nsec)
    }

    static func writeCachedSubtitle(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        if try !subtitleDirectoryExists(directory) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard try subtitleDirectoryExists(directory) else { throw CocoaError(.fileWriteUnknown) }
        }
        var attributes = stat()
        if lstat(url.path, &attributes) == 0 {
            guard attributes.st_mode & S_IFMT == S_IFREG, attributes.st_nlink == 1 else {
                throw CocoaError(.fileWriteUnknown)
            }
        } else if errno != ENOENT {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try data.write(to: url, options: .atomic)
        _ = try? pruneFiles(in: directory, limitBytes: subtitleCacheLimitBytes)
    }

    static func clearSubtitleCache(in directory: URL) throws {
        guard try subtitleDirectoryExists(directory) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    // Both directories below the system cache location belong to AirCiller.
    // fileExists follows links and conflates missing paths with access errors.
    private static func subtitleDirectoryExists(_ directory: URL) throws -> Bool {
        do {
            for url in [directory.deletingLastPathComponent(), directory] {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                    throw CocoaError(.fileReadUnknown)
                }
            }
            return true
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return false
        }
    }

    static func clearPreparedMedia(
        in root: URL, excluding activeDirectory: URL? = nil, hasPeer: () -> Bool = { false }
    ) throws {
        try forEachInactiveDirectory(in: root, excluding: activeDirectory, hasPeer: hasPeer) { directory in
            try FileManager.default.removeItem(at: directory)
        }
    }

    @discardableResult
    static func pruneFiles(in directory: URL, limitBytes: Int64) throws -> Int64 {
        guard limitBytes >= 0, try subtitleDirectoryExists(directory) else { return 0 }
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .contentModificationDateKey,
        ]
        var files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ).compactMap { url -> CachedFile? in
            guard let values = try? url.resourceValues(forKeys: keys),
                values.isRegularFile == true, values.isSymbolicLink == false
            else { return nil }
            return CachedFile(
                url: url,
                bytes: Int64(values.fileSize ?? 0),
                modifiedAt: values.contentModificationDate ?? .distantPast
            )
        }
        var total = files.reduce(Int64.zero) { $0 + $1.bytes }
        guard total > limitBytes else { return total }
        files.sort {
            if $0.modifiedAt == $1.modifiedAt { return $0.url.path < $1.url.path }
            return $0.modifiedAt < $1.modifiedAt
        }
        for file in files where total > limitBytes {
            try FileManager.default.removeItem(at: file.url)
            total -= file.bytes
        }
        return max(0, total)
    }

    static func preparedMediaDirectories(
        in root: URL,
        excluding activeDirectory: URL? = nil
    ) -> [URL] {
        (try? readPreparedMediaDirectories(in: root, excluding: activeDirectory)) ?? []
    }

    private static func readPreparedMediaDirectories(
        in root: URL,
        excluding activeDirectory: URL?, hasPeer: () -> Bool = { false }
    ) throws -> [URL] {
        var directories: [URL] = []
        try forEachInactiveDirectory(in: root, excluding: activeDirectory, hasPeer: hasPeer) { directories.append($0) }
        return directories
    }

    private static func forEachInactiveDirectory(
        in root: URL, excluding activeDirectory: URL?, hasPeer: () -> Bool, perform: (URL) throws -> Void
    ) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: root.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw CocoaError(.fileReadUnknown) }
        let excludedPath = activeDirectory?.resolvingSymlinksInPath().standardizedFileURL.path
        let values = try FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [],
            options: [.skipsHiddenFiles]
        )
        // Versions through 0.20.3 never took a lease. Only ask about a peer
        // if a legacy candidate is actually in this directory listing.
        lazy var preserveLegacy = hasPeer()
        var firstError: (any Error)?
        for url in values where isPreparedMediaDirectoryName(url.lastPathComponent) {
            if !url.lastPathComponent.hasPrefix("AirCiller-Session-"), preserveLegacy { continue }
            do {
                let kind = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard kind.isDirectory == true, kind.isSymbolicLink == false,
                    url.resolvingSymlinksInPath().standardizedFileURL.path != excludedPath,
                    let lease = try leaseDirectory(url)
                else { continue }
                try withExtendedLifetime(lease) { try perform(url) }
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
    }

    // The test app and the regular app share macOS's per-user temporary
    // directory. The kernel drops this lock even when a session crashes.
    private static func leaseDirectory(_ url: URL) throws -> FileHandle? {
        let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return handle }
        if errno == EWOULDBLOCK { return nil }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    struct SessionDirectory: Sendable {
        let url: URL
        private let lease: FileHandle

        init(in root: URL = FileManager.default.temporaryDirectory) throws {
            // Older versions sweep AirCiller-<UUID> without checking ownership.
            // Publish this directory only once it is locked.
            let name = "AirCiller-Session-\(UUID())"
            let staging = root.appendingPathComponent("." + name, isDirectory: true)
            url = root.appendingPathComponent(name, isDirectory: true)
            let manager = FileManager.default
            try manager.createDirectory(
                at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            do {
                guard let handle = try leaseDirectory(staging) else { throw POSIXError(.EBUSY) }
                lease = handle
                try manager.moveItem(at: staging, to: url)
            } catch {
                try? manager.removeItem(at: staging)
                throw error
            }
        }
    }

    /// Stop detaches the player immediately. A cancelled producer still owns
    /// its files until it has joined its children, including FFmpeg.
    @MainActor final class SessionCleanup {
        private let queue = DispatchQueue(label: "AirCiller.session-cleanup", qos: .utility)
        private let removals = DispatchGroup()
        private var finishing = 0

        var isIdle: Bool { finishing == 0 && removals.wait(timeout: .now()) == .success }

        func retire(_ session: SessionDirectory, after producer: Task<Void, Never>?) {
            guard let producer else {
                enqueue(session)
                return
            }
            finishing += 1
            Task {
                await producer.value
                enqueue(session)
                finishing -= 1
            }
        }

        private func enqueue(_ session: SessionDirectory) {
            queue.async(group: removals) {
                withExtendedLifetime(session) {
                    try? FileManager.default.removeItem(at: session.url)
                }
            }
        }

        // Only at process exit. Never block the main actor on a producer
        // that may need it to finish. Launch cleanup recovers interruptions.
        func finishReadyRemovals() {
            _ = removals.wait(timeout: .now() + 2)
        }
    }

    static func isPreparedMediaDirectoryName(_ name: String) -> Bool {
        for prefix in ["AirCiller-Session-", "AirCiller-"] where name.hasPrefix(prefix) {
            return UUID(uuidString: String(name.dropFirst(prefix.count))) != nil
        }
        return false
    }

    private static func measuredBytes(in root: URL, directories: () throws -> [URL]) -> Int64? {
        do {
            let kind = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard kind.isDirectory == true, kind.isSymbolicLink == false else { return nil }
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return 0
        } catch {
            return nil
        }
        do {
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            var pending = try directories()
            var total: Int64 = 0
            while let folder = pending.popLast() {
                try Task.checkCancellation()
                let files = try FileManager.default.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
                for file in files {
                    try Task.checkCancellation()
                    let metadata = try file.resourceValues(forKeys: keys)
                    if metadata.isSymbolicLink == true { continue }
                    if metadata.isDirectory == true {
                        pending.append(file)
                    } else if metadata.isRegularFile == true {
                        guard let size = metadata.fileSize, size >= 0, Int64(size) <= Int64.max - total else {
                            return nil
                        }
                        total += Int64(size)
                    }
                }
            }
            return total
        } catch {
            return nil
        }
    }

    private struct CachedFile {
        let url: URL
        let bytes: Int64
        let modifiedAt: Date
    }
}
