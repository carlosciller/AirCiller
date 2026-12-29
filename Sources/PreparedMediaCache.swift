import CryptoKit
import Darwin
import Foundation

/// Retains finalized HLS bases or complete direct MP4 files under one budget.
/// HLS subtitles and master playlists never enter this cache; direct MP4 keys
/// include their embedded subtitles. Media is immutable after admission;
/// session playlists are independent copies because subtitle alignment edits them.
actor PreparedMediaCache {
    typealias CapacityReader = @Sendable (URL) -> Int64?

    struct Key: Sendable {
        let digest: String
        fileprivate let source: SourceIdentity
        fileprivate let engine: SourceIdentity?
        fileprivate let separateAudio: Bool
        fileprivate let directFile: Bool
        fileprivate let dependencies: [SourceIdentity]

        fileprivate var isCurrent: Bool {
            source.isCurrent() && (engine?.isCurrent() ?? true) && dependencies.allSatisfy { $0.isCurrent() }
        }
    }

    private struct Manifest: Codable {
        let version: Int
        let key: String
        let files: [CachedFile]
    }

    private struct CachedFile: Codable {
        let name: String
        let size: Int64
        let modifiedSeconds: Int64
        let modifiedNanoseconds: Int64
        let digest: String?
    }

    struct SourceIdentity: Codable, Equatable, Sendable {
        let path: String
        let device: Int32
        let inode: UInt64
        let size: Int64
        let modifiedSeconds: Int64
        let modifiedNanoseconds: Int64
        let changedSeconds: Int64
        let changedNanoseconds: Int64

        init(_ url: URL) throws {
            let url = url.standardizedFileURL
            let attributes = try PreparedMediaCache.regularFile(url)
            guard FileManager.default.isReadableFile(atPath: url.path) else { throw CacheError.invalidFile }
            path = url.path
            device = attributes.st_dev
            inode = attributes.st_ino
            size = attributes.st_size
            modifiedSeconds = Int64(attributes.st_mtimespec.tv_sec)
            modifiedNanoseconds = Int64(attributes.st_mtimespec.tv_nsec)
            changedSeconds = Int64(attributes.st_ctimespec.tv_sec)
            changedNanoseconds = Int64(attributes.st_ctimespec.tv_nsec)
        }

        func isCurrent() -> Bool {
            (try? SourceIdentity(URL(fileURLWithPath: path))) == self
        }
    }

    private enum CacheError: Error {
        case invalidFile
        case invalidDirectory
        case invalidManifest
        case invalidPlaylist
        case changedSource
        case destinationExists
    }

    private static let formatVersion = 1
    private static let maximumFiles = 50_000
    private static let maximumManifestBytes: Int64 = 16 * 1_024 * 1_024
    private static let maximumPlaylistBytes: Int64 = 8 * 1_024 * 1_024
    private let rootDirectory: URL
    private var limitBytes: Int64
    private var hasAppliedBudget = false

    init(rootDirectory: URL, limitBytes: Int64) {
        self.rootDirectory = rootDirectory.standardizedFileURL
        self.limitBytes = max(0, limitBytes)
    }

    /// No subtitle identity or resume position: neither changes this HLS base.
    /// The caller supplies a version for the bundled engine and packaging rules.
    nonisolated static func makeKey(
        source: URL,
        probe: MediaProbe,
        audio: AudioTrack?,
        outputMode: AudioOutputMode,
        audioDelay: Double,
        multiplexed: Bool,
        engineVersion: String,
        engineURL: URL? = nil
    ) throws -> Key {
        guard audioDelay.isFinite, probe.duration.isFinite, !engineVersion.isEmpty else {
            throw CacheError.invalidManifest
        }
        let identity = try SourceIdentity(source)
        let engineIdentity = try engineURL.map(SourceIdentity.init)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let sourceData = try encoder.encode(identity)
        var parameters: [String] = [
            String(formatVersion), engineVersion,
            String(probe.videoStreamIndex), probe.videoCodec, probe.videoProfile ?? "",
            String(probe.videoLevel ?? -1), probe.hevcCodecIdentifier ?? "",
            String(probe.width ?? -1), String(probe.height ?? -1), probe.frameRate ?? "",
            probe.colorTransfer ?? "", String(probe.isDolbyVision),
            String(probe.dolbyVisionProfile ?? -1), String(probe.dolbyVisionLevel ?? -1),
            String(probe.dolbyVisionCompatibilityID ?? -1), String(probe.duration.bitPattern),
            String(multiplexed), String(audio?.streamIndex ?? -1), audio?.codec ?? "",
            audio?.profile ?? "", String(audio?.channels ?? -1), audio?.channelLayout ?? "",
            outputMode.rawValue,
            abs(audioDelay) < 0.001
                ? "0" : String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), audioDelay),
        ]
        if outputMode == .losslessFLAC {
            parameters += [String(audio?.sampleRate ?? -1), String(audio?.bitsPerSample ?? -1)]
        }
        var data = sourceData
        data.append(try encoder.encode(engineIdentity))
        data.append(try encoder.encode(parameters))
        return Key(
            digest: hash(data), source: identity, engine: engineIdentity, separateAudio: audio != nil && !multiplexed,
            directFile: false, dependencies: [])
    }

    /// The caller supplies the exact mux arguments with only the output and
    /// generated OCR path made stable. Original sidecars remain file dependencies;
    /// recognized text participates by content, not its temporary filename.
    nonisolated static func makeDirectKey(
        source: URL, engineURL: URL, arguments: [String], subtitleInputs: [URL],
        recognizedText: Data? = nil, policyVersion: String = "direct-mp4-v1"
    ) throws -> Key {
        guard !policyVersion.isEmpty, !arguments.isEmpty else { throw CacheError.invalidManifest }
        let identity = try SourceIdentity(source)
        let engine = try SourceIdentity(engineURL)
        let dependencies = try subtitleInputs.map(SourceIdentity.init)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode([identity, engine] + dependencies)
        data.append(try encoder.encode([policyVersion] + arguments))
        data.append(try encoder.encode(recognizedText.map(hash)))
        return Key(
            digest: hash(data), source: identity, engine: engine, separateAudio: false,
            directFile: true, dependencies: dependencies)
    }

    /// Cache corruption and I/O failures are optimization misses, not playback
    /// failures. Cancellation remains observable to the owning preparation task.
    func checkout(key: Key, into directory: URL) throws -> Bool {
        try Task.checkCancellation()
        guard limitBytes > 0, key.isCurrent else { return false }
        var created: [URL] = []
        var staging: URL?
        do {
            try ensureRoot(create: false)
            try Self.requireDirectory(directory)
            let entry = entryURL(key.digest)
            let files = try validatedFiles(in: entry, key: key)
            guard
                try FileManager.default.contentsOfDirectory(atPath: directory.path)
                    .allSatisfy({ !Self.isCachedName($0, key: key) })
            else {
                throw CacheError.destinationExists
            }
            // Nothing serves this private session until preparation completes. Link immutable
            // HLS payloads once, tracking each for rollback before validation. Only publish
            // the independent playlists (or single direct MP4) after all checks pass.
            // Concurrent subtitle extraction owns its own files in the same directory.
            let temporary = directory.appendingPathComponent(".hls-cache-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
            staging = temporary
            var stagedNames: [String] = []
            for file in files {
                try Task.checkCancellation()
                let source = entry.appendingPathComponent(file.name, isDirectory: false)
                let metadata = Self.isPlaylist(file.name)
                let staged = key.directFile || metadata
                let target = (staged ? temporary : directory).appendingPathComponent(file.name, isDirectory: false)
                if metadata {
                    try FileManager.default.copyItem(at: source, to: target)
                } else {
                    try FileManager.default.linkItem(at: source, to: target)
                }
                if staged { stagedNames.append(file.name) } else { created.append(target) }
                guard try Self.matches(file, url: target) else { throw CacheError.invalidFile }
            }
            try Task.checkCancellation()
            guard key.isCurrent else { throw CacheError.changedSource }
            for name in stagedNames {
                try Task.checkCancellation()
                let target = directory.appendingPathComponent(name, isDirectory: false)
                let source = temporary.appendingPathComponent(name, isDirectory: false)
                try FileManager.default.moveItem(at: source, to: target)
                created.append(target)
            }
            try Task.checkCancellation()
            guard key.isCurrent else { throw CacheError.changedSource }
            try? FileManager.default.removeItem(at: temporary)
            staging = nil
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: entry.path)
            return true
        } catch {
            for file in created { try? FileManager.default.removeItem(at: file) }
            if let staging { try? FileManager.default.removeItem(at: staging) }
            if error is CancellationError { throw error }
            return false
        }
    }

    /// Admission follows route-specific validation. HLS admission precedes
    /// session-specific subtitle/master work; direct MP4 is already final.
    /// Never mutate admitted media.
    @discardableResult
    func store(key: Key, from directory: URL) throws -> Bool {
        try Task.checkCancellation()
        guard limitBytes > 0, key.isCurrent else { return false }
        var staging: URL?
        do {
            try ensureRoot(create: true)
            guard try Self.requireDirectory(directory).st_dev == Self.requireDirectory(rootDirectory).st_dev else {
                return false
            }
            let names = try cachedNames(in: directory, key: key)
            var files: [CachedFile] = []
            var bytes: Int64 = 0
            for name in names.sorted() {
                try Task.checkCancellation()
                let file = directory.appendingPathComponent(name, isDirectory: false)
                let attributes = try Self.regularFile(file)
                guard attributes.st_size > 0, attributes.st_size <= limitBytes - bytes else { return false }
                bytes += attributes.st_size
                files.append(
                    CachedFile(
                        name: name, size: attributes.st_size,
                        modifiedSeconds: Int64(attributes.st_mtimespec.tv_sec),
                        modifiedNanoseconds: Int64(attributes.st_mtimespec.tv_nsec),
                        digest: Self.isPlaylist(name) ? Self.hash(try Self.readPlaylist(file)) : nil
                    )
                )
            }
            let manifest = Manifest(version: Self.formatVersion, key: key.digest, files: files)
            let manifestData = try JSONEncoder().encode(manifest)
            guard manifestData.count <= Self.maximumManifestBytes,
                Int64(manifestData.count) <= limitBytes - bytes
            else { return false }
            bytes += Int64(manifestData.count)
            let entry = entryURL(key.digest)
            if (try? validatedFiles(in: entry, key: key)) != nil {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: entry.path)
                return true
            }
            if Self.itemExists(entry) { try removeEntry(entry) }

            // An interrupted admission stays in the owning session's temporary
            // directory, which already has bounded lifetime/crash cleanup.
            let temporary = directory.appendingPathComponent(".hls-admission-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
            staging = temporary
            for file in files {
                try Task.checkCancellation()
                let source = directory.appendingPathComponent(file.name, isDirectory: false)
                let target = temporary.appendingPathComponent(file.name, isDirectory: false)
                if Self.isPlaylist(file.name) {
                    try FileManager.default.copyItem(at: source, to: target)
                } else {
                    try FileManager.default.linkItem(at: source, to: target)
                }
                guard try Self.matches(file, url: target) else { throw CacheError.invalidFile }
            }
            try manifestData.write(to: temporary.appendingPathComponent("manifest.json"), options: .atomic)
            _ = try validatedFiles(in: temporary, key: key)
            try Task.checkCancellation()
            guard key.isCurrent else { throw CacheError.changedSource }
            _ = try prune(to: limitBytes - bytes)
            try Task.checkCancellation()
            guard key.isCurrent else { throw CacheError.changedSource }
            // Atomic rename never falls back to copying a complete movie if the
            // filesystem layout changes during preparation.
            let moved = temporary.withUnsafeFileSystemRepresentation { source in
                entry.withUnsafeFileSystemRepresentation { destination in
                    guard let source, let destination else { return false }
                    return rename(source, destination) == 0
                }
            }
            guard moved else { throw CacheError.invalidDirectory }
            staging = nil
            return true
        } catch {
            if let staging { try? FileManager.default.removeItem(at: staging) }
            if error is CancellationError { throw error }
            return false
        }
    }

    func setLimitBytes(_ value: Int64) throws {
        let requested = max(0, value)
        guard !hasAppliedBudget || requested != limitBytes else { return }
        limitBytes = requested
        hasAppliedBudget = false
        _ = try prune()
        hasAppliedBudget = true
    }

    /// Removes only the retained entry. A session's existing hard links remain
    /// available until its owner closes that session.
    func invalidate(key: Key) throws {
        try Task.checkCancellation()
        guard Self.itemExists(rootDirectory) else { return }
        try ensureRoot(create: false)
        let entry = entryURL(key.digest)
        if Self.itemExists(entry) { try removeEntry(entry) }
    }

    @discardableResult
    func prune() throws -> Int64 {
        try prune(to: limitBytes)
    }

    func clear() throws {
        _ = try prune(to: 0)
    }

    func sizeBytes() throws -> Int64 {
        try entries().reduce(0) { total, entry in
            guard entry.bytes <= Int64.max - total else { throw CacheError.invalidManifest }
            return total + entry.bytes
        }
    }

    /// Reclaim only completed cache entries on the preparation's filesystem.
    /// Removing a cached hard link may free no payload bytes while an active
    /// session owns another link, so actual capacity is re-read after each entry.
    @discardableResult
    func reclaimSpace(
        requiredFreeBytes: Int64,
        forDirectory directory: URL,
        capacityReader: CapacityReader = PreparedMediaCache.availableCapacity
    ) throws -> Int64? {
        try Task.checkCancellation()
        guard requiredFreeBytes > 0, var available = capacityReader(directory), available >= 0 else {
            return nil
        }
        guard available < requiredFreeBytes, Self.itemExists(rootDirectory) else { return available }
        try ensureRoot(create: false)
        guard try Self.requireDirectory(directory).st_dev == Self.requireDirectory(rootDirectory).st_dev else {
            return available
        }
        let candidates = try entries().sorted {
            $0.modified == $1.modified ? $0.url.lastPathComponent < $1.url.lastPathComponent : $0.modified < $1.modified
        }
        for entry in candidates {
            try Task.checkCancellation()
            guard available < requiredFreeBytes else { break }
            try removeEntry(entry.url)
            guard let current = capacityReader(directory), current >= 0 else { return nil }
            available = current
        }
        return available
    }

    nonisolated static func availableCapacity(_ directory: URL) -> Int64? {
        guard let values = try? FileManager.default.attributesOfFileSystem(forPath: directory.path),
            let free = (values[.systemFreeSize] as? NSNumber)?.int64Value,
            free >= 0
        else { return nil }
        return free
    }

    private func prune(to budget: Int64) throws -> Int64 {
        var entries = try entries()
        var total: Int64 = 0
        for entry in entries {
            guard entry.bytes <= Int64.max - total else { throw CacheError.invalidManifest }
            total += entry.bytes
        }
        entries.sort {
            $0.modified == $1.modified ? $0.url.lastPathComponent < $1.url.lastPathComponent : $0.modified < $1.modified
        }
        for entry in entries where total > budget || entry.bytes == 0 {
            try Task.checkCancellation()
            try removeEntry(entry.url)
            total -= entry.bytes
        }
        return total
    }

    private func entries() throws -> [(url: URL, bytes: Int64, modified: Date)] {
        try Task.checkCancellation()
        guard Self.itemExists(rootDirectory) else { return [] }
        try ensureRoot(create: false)
        return try FileManager.default.contentsOfDirectory(
            at: rootDirectory, includingPropertiesForKeys: nil
        ).filter { Self.isEntryName($0.lastPathComponent) }.map { entry in
            try Task.checkCancellation()
            guard (try? Self.requireDirectory(entry)) != nil else {
                return (entry, 0, Date.distantPast)
            }
            let files = try FileManager.default.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)
            var bytes: Int64 = 0
            for file in files {
                try Task.checkCancellation()
                if let attributes = try? Self.regularFile(file) {
                    guard attributes.st_size <= Int64.max - bytes else { throw CacheError.invalidManifest }
                    bytes += attributes.st_size
                }
            }
            let modified =
                (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? .distantPast
            return (entry, bytes, modified)
        }
    }

    private func validatedFiles(in entry: URL, key: Key) throws -> [CachedFile] {
        try Self.requireDirectory(entry)
        let manifestURL = entry.appendingPathComponent("manifest.json")
        let attributes = try Self.regularFile(manifestURL)
        guard attributes.st_size > 0, attributes.st_size <= Self.maximumManifestBytes else {
            throw CacheError.invalidManifest
        }
        let data = try Self.readBounded(manifestURL, maximumBytes: Self.maximumManifestBytes)
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        guard manifest.version == Self.formatVersion, manifest.key == key.digest,
            !manifest.files.isEmpty, manifest.files.count <= Self.maximumFiles
        else { throw CacheError.invalidManifest }
        var names = Set<String>()
        for file in manifest.files {
            try Task.checkCancellation()
            guard Self.isCachedName(file.name, key: key), names.insert(file.name).inserted,
                file.size > 0, try Self.matches(file, url: entry.appendingPathComponent(file.name, isDirectory: false))
            else { throw CacheError.invalidManifest }
        }
        guard try cachedNames(in: entry, key: key) == names else {
            throw CacheError.invalidManifest
        }
        return manifest.files
    }

    private func cachedNames(in directory: URL, key: Key) throws -> Set<String> {
        if key.directFile {
            _ = try Self.regularFile(directory.appendingPathComponent("movie.mp4"))
            return ["movie.mp4"]
        }
        return try baseNames(in: directory, separateAudio: key.separateAudio)
    }

    private nonisolated static func isCachedName(_ name: String, key: Key) -> Bool {
        key.directFile ? name == "movie.mp4" : isBaseName(name)
    }

    private func baseNames(in directory: URL, separateAudio: Bool) throws -> Set<String> {
        let timelineURL = directory.appendingPathComponent(HLSAudioTimelineInfo.fileName)
        let adjusted = Self.itemExists(timelineURL)
        if adjusted {
            _ = try Self.regularFile(timelineURL)
            guard separateAudio, try HLSAudioTimelineInfo.load(directory: directory) != nil else {
                throw CacheError.invalidPlaylist
            }
        }
        var names = try playlistNames(in: directory, rendition: "video", adjusted: adjusted)
        if separateAudio { names.formUnion(try playlistNames(in: directory, rendition: "audio", adjusted: adjusted)) }
        if adjusted { names.insert(HLSAudioTimelineInfo.fileName) }
        guard names.count <= Self.maximumFiles else { throw CacheError.invalidManifest }
        return names
    }

    private func playlistNames(in directory: URL, rendition: String, adjusted: Bool) throws -> Set<String> {
        let name = "\(rendition).m3u8"
        let data = try Self.readPlaylist(directory.appendingPathComponent(name, isDirectory: false))
        guard let text = String(data: data, encoding: .utf8) else { throw CacheError.invalidPlaylist }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard lines.first == "#EXTM3U", lines.last == "#EXT-X-ENDLIST",
            lines.contains("#EXT-X-PLAYLIST-TYPE:VOD"),
            lines.contains("#EXT-X-MAP:URI=\"\(rendition)-init.mp4\"")
        else { throw CacheError.invalidPlaylist }
        if adjusted {
            guard lines.contains("#EXT-X-VERSION:8"),
                lines.filter({ $0 == "#EXT-X-PROGRAM-DATE-TIME:2000-01-01T00:00:00.000Z" }).count == 1
            else { throw CacheError.invalidPlaylist }
        }
        var names: Set<String> = [name, "\(rendition)-init.mp4"]
        var expectsSegment = false
        var segmentCount = 0
        var gap = false
        var seenGaps: Set<String> = []
        var trailingGap = false
        for line in lines {
            try Task.checkCancellation()
            if line == "#EXT-X-GAP" {
                guard adjusted, !gap, !expectsSegment, !trailingGap else { throw CacheError.invalidPlaylist }
                gap = true
            } else if line.hasPrefix("#EXTINF:") {
                guard !expectsSegment,
                    let value = line.dropFirst(8).split(separator: ",", omittingEmptySubsequences: false).first,
                    let duration = Double(value),
                    duration.isFinite, duration > 0
                else { throw CacheError.invalidPlaylist }
                expectsSegment = true
            } else if !line.hasPrefix("#") {
                guard expectsSegment, !trailingGap else { throw CacheError.invalidPlaylist }
                if gap {
                    guard seenGaps.insert(line).inserted,
                        (line == "\(rendition)-leading-gap.m4s" && segmentCount == 0)
                            || (line == "\(rendition)-trailing-gap.m4s" && segmentCount > 0)
                    else { throw CacheError.invalidPlaylist }
                    trailingGap = line == "\(rendition)-trailing-gap.m4s"
                    gap = false
                } else {
                    guard Self.isSegment(line, rendition: rendition), names.insert(line).inserted else {
                        throw CacheError.invalidPlaylist
                    }
                    segmentCount += 1
                }
                guard names.count <= Self.maximumFiles else { throw CacheError.invalidManifest }
                expectsSegment = false
            } else if adjusted && line == "#EXT-X-PROGRAM-DATE-TIME:2000-01-01T00:00:00.000Z" {
                continue
            } else if line == "#EXTM3U" || line == "#EXT-X-ENDLIST"
                || line == "#EXT-X-PLAYLIST-TYPE:VOD" || line == "#EXT-X-INDEPENDENT-SEGMENTS"
                || line == "#EXT-X-MAP:URI=\"\(rendition)-init.mp4\""
                || line.hasPrefix("#EXT-X-VERSION:") || line.hasPrefix("#EXT-X-TARGETDURATION:")
                || line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:")
            {
                continue
            } else {
                // No remote keys, variant references, byteranges or arbitrary URLs.
                throw CacheError.invalidPlaylist
            }
        }
        guard !expectsSegment, !gap, segmentCount > 0 else { throw CacheError.invalidPlaylist }
        return names
    }

    private func ensureRoot(create: Bool) throws {
        let parent = rootDirectory.deletingLastPathComponent()
        if create && !Self.itemExists(parent) {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        // Check the app-owned directory before creating PreparedHLS beneath it.
        // Checking the leaf alone can admit media through a linked parent.
        try Self.requireDirectory(parent)
        if create && !Self.itemExists(rootDirectory) {
            try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: false)
        }
        try Self.requireDirectory(rootDirectory)
    }

    private func entryURL(_ digest: String) -> URL {
        rootDirectory.appendingPathComponent(digest, isDirectory: true)
    }

    private func removeEntry(_ entry: URL) throws {
        // Standardize both paths now: before a cache exists, Foundation can keep
        // /private/var; once created, the same URL can standardize to /var.
        try ensureRoot(create: false)
        guard entry.deletingLastPathComponent().standardizedFileURL.path == rootDirectory.standardizedFileURL.path,
            Self.isEntryName(entry.lastPathComponent)
        else { throw CacheError.invalidDirectory }
        // FileManager unlinks symlinks, never follows them when removing items.
        try FileManager.default.removeItem(at: entry)
    }

    private nonisolated static func readPlaylist(_ url: URL) throws -> Data {
        let attributes = try regularFile(url)
        guard attributes.st_size > 0, attributes.st_size <= maximumPlaylistBytes else {
            throw CacheError.invalidPlaylist
        }
        return try readBounded(url, maximumBytes: maximumPlaylistBytes)
    }

    private nonisolated static func readBounded(_ url: URL, maximumBytes: Int64) throws -> Data {
        let descriptor = url.withUnsafeFileSystemRepresentation { pointer in
            pointer.map { open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) } ?? -1
        }
        guard descriptor >= 0 else { throw CacheError.invalidFile }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var attributes = stat()
        guard fstat(descriptor, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
            attributes.st_size > 0, attributes.st_size <= maximumBytes,
            let data = try handle.read(upToCount: Int(maximumBytes) + 1),
            data.count <= maximumBytes
        else { throw CacheError.invalidFile }
        return data
    }

    private nonisolated static func matches(_ file: CachedFile, url: URL) throws -> Bool {
        let attributes = try regularFile(url)
        guard attributes.st_size == file.size,
            Int64(attributes.st_mtimespec.tv_sec) == file.modifiedSeconds,
            Int64(attributes.st_mtimespec.tv_nsec) == file.modifiedNanoseconds
        else { return false }
        if isPlaylist(file.name) { return file.digest == hash(try readPlaylist(url)) }
        return file.digest == nil
    }

    private nonisolated static func isPlaylist(_ name: String) -> Bool {
        name == "video.m3u8" || name == "audio.m3u8" || name == "audio-timeline.json"
    }

    private nonisolated static func isBaseName(_ name: String) -> Bool {
        isPlaylist(name) || name == "video-init.mp4" || name == "audio-init.mp4"
            || isSegment(name, rendition: "video") || isSegment(name, rendition: "audio")
    }

    private nonisolated static func isSegment(_ name: String, rendition: String) -> Bool {
        let prefix = "\(rendition)-"
        guard name.hasPrefix(prefix), name.hasSuffix(".m4s") else { return false }
        let digits = name.dropFirst(prefix.count).dropLast(4)
        return digits.count == 8 && digits.utf8.allSatisfy { (48...57).contains($0) }
    }

    private nonisolated static func isEntryName(_ name: String) -> Bool {
        name.utf8.count == 64 && name.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private nonisolated static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func regularFile(_ url: URL) throws -> stat {
        var attributes = stat()
        guard
            url.withUnsafeFileSystemRepresentation({ pointer in
                pointer.map { lstat($0, &attributes) } ?? -1
            }) == 0, attributes.st_mode & S_IFMT == S_IFREG, attributes.st_size >= 0
        else {
            throw CacheError.invalidFile
        }
        return attributes
    }

    @discardableResult
    private nonisolated static func requireDirectory(_ url: URL) throws -> stat {
        var attributes = stat()
        guard
            url.withUnsafeFileSystemRepresentation({ pointer in
                pointer.map { lstat($0, &attributes) } ?? -1
            }) == 0, attributes.st_mode & S_IFMT == S_IFDIR
        else {
            throw CacheError.invalidDirectory
        }
        return attributes
    }

    private nonisolated static func itemExists(_ url: URL) -> Bool {
        var attributes = stat()
        return url.withUnsafeFileSystemRepresentation { pointer in
            pointer.map { lstat($0, &attributes) == 0 } ?? false
        }
    }
}
