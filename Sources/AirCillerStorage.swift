import Foundation

struct AirCillerStorageSnapshot: Equatable, Sendable {
    // Missing folders are empty. Unreadable folders have no reliable count.
    let subtitleCacheBytes: Int64?
    let preparedMediaBytes: Int64?
}

enum AirCillerStorage {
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

    static func setSubtitleCacheLimitMB(_ value: Int) throws {
        let safeValue =
            subtitleCacheLimitOptionsMB.contains(value)
            ? value
            : defaultSubtitleCacheLimitMB
        UserDefaults.standard.set(safeValue, forKey: subtitleCacheLimitKey)
        _ = try pruneSubtitleCache()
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
        return
            base
            .appendingPathComponent("local.carlosciller.AirCiller", isDirectory: true)
            .appendingPathComponent("SubtitleOCR", isDirectory: true)
    }

    static func snapshot(excluding activeDirectory: URL? = nil) -> AirCillerStorageSnapshot {
        return snapshot(
            subtitles: try? subtitleCacheDirectory(),
            temporaryRoot: FileManager.default.temporaryDirectory,
            excluding: activeDirectory)
    }

    static func snapshot(
        subtitles: URL?, temporaryRoot: URL, excluding activeDirectory: URL? = nil
    ) -> AirCillerStorageSnapshot {
        AirCillerStorageSnapshot(
            subtitleCacheBytes: subtitles.flatMap { root in measuredBytes(in: root) { [root] } },
            preparedMediaBytes: measuredBytes(in: temporaryRoot) {
                try readPreparedMediaDirectories(in: temporaryRoot, excluding: activeDirectory)
            })
    }

    static func touchCachedSubtitle(_ url: URL) {
        try? FileManager.default.setAttributes(
            [.modificationDate: Date()],
            ofItemAtPath: url.path
        )
    }

    @discardableResult
    static func pruneSubtitleCache() throws -> Int64 {
        let directory = try subtitleCacheDirectory()
        return try pruneFiles(in: directory, limitBytes: subtitleCacheLimitBytes)
    }

    static func clearSubtitleCache() throws {
        try clearSubtitleCache(in: subtitleCacheDirectory())
    }

    static func clearSubtitleCache(in directory: URL) throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    static func clearPreparedMedia(
        in root: URL = FileManager.default.temporaryDirectory,
        excluding activeDirectory: URL? = nil
    ) throws {
        let directories = try readPreparedMediaDirectories(
            in: root,
            excluding: activeDirectory
        )
        var firstError: (any Error)?
        for directory in directories {
            do {
                try FileManager.default.removeItem(at: directory)
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
    }

    @discardableResult
    static func pruneFiles(in directory: URL, limitBytes: Int64) throws -> Int64 {
        guard limitBytes >= 0,
            FileManager.default.fileExists(atPath: directory.path)
        else { return 0 }
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .fileSizeKey,
            .contentModificationDateKey,
        ]
        var files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ).compactMap { url -> CachedFile? in
            guard let values = try? url.resourceValues(forKeys: keys),
                values.isRegularFile == true
            else { return nil }
            return CachedFile(
                url: url,
                bytes: Int64(values.fileSize ?? 0),
                modifiedAt: values.contentModificationDate ?? .distantPast
            )
        }
        var total = files.reduce(Int64.zero) { $0 + $1.bytes }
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
        excluding activeDirectory: URL?
    ) throws -> [URL] {
        let excludedPath = activeDirectory?.resolvingSymlinksInPath().standardizedFileURL.path
        let values = try FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        return try values.filter { url in
            guard isPreparedMediaDirectoryName(url.lastPathComponent),
                url.resolvingSymlinksInPath().standardizedFileURL.path != excludedPath
            else { return false }
            return try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        }
    }

    static func isPreparedMediaDirectoryName(_ name: String) -> Bool {
        let prefix = "AirCiller-"
        guard name.hasPrefix(prefix) else { return false }
        return UUID(uuidString: String(name.dropFirst(prefix.count))) != nil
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
