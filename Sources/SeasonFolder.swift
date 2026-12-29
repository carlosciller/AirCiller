import Foundation

struct SeasonFolderScan: Sendable {
    let movies: [URL]
    let seasonByMovie: [String: String]
    let issues: [LibraryImportIssue]
    let inspectedFiles: Int
}

struct LibraryImportIssue: Sendable {
    enum Reason: Sendable {
        case missingFolder, missingFile, missingVolume, denied, unreadable, unsupported, empty, noVideos
    }
    let url: URL
    let reason: Reason

    static func failure(_ error: Error, at url: URL, directory: Bool) -> Self {
        let cocoa = error as? CocoaError
        let posix = (error as? POSIXError) ?? (cocoa?.underlying as? POSIXError)
        let reason: Reason
        if cocoa?.code == .fileReadNoPermission || posix?.code == .EACCES || posix?.code == .EPERM {
            reason = .denied
        } else if cocoa?.code == .fileReadNoSuchFile || cocoa?.code == .fileNoSuchFile || posix?.code == .ENOENT {
            let parts = url.standardizedFileURL.pathComponents
            if parts.count >= 3, parts[1] == "Volumes",
                !FileManager.default.fileExists(atPath: "/Volumes/" + parts[2])
            {
                reason = .missingVolume
            } else {
                reason = directory ? .missingFolder : .missingFile
            }
        } else {
            reason = .unreadable
        }
        return Self(url: url, reason: reason)
    }
}

// A real folder can represent one season. Conflicting show or season markers
// are less trustworthy than the files themselves: keep those entries flat.
enum SeasonGrouping {
    private static let episode = try! NSRegularExpression(
        pattern:
            #"(?i)(?:^|[\s._\[(\-])(?:[st](\d{1,2})[\s._-]*[ec]\d{1,3}|(\d{1,2})x\d{1,3}|e\d{2,3}|(?:episode|episodio|cap[ií]tulo|ep)[\s._-]*\d{1,3})(?![\p{L}\d])"#
    )
    private static let season = try! NSRegularExpression(
        pattern: #"(?i)(?:^|[\s._\[(\-])(?:(?:season|temporada)[\s._-]*|[st](?=\d{2}))(\d{1,2})(?![\p{L}\d])"#)
    private static let extra = try! NSRegularExpression(
        pattern:
            #"(?i)(?:^|[\s._\[(\-])(?:extras?|bonus|trailer|tráiler|sample|featurette|behind[ ._-]the[ ._-]scenes)(?![\p{L}\d])"#
    )

    private static func normalized(_ value: String) -> String {
        value.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    static func membership(of movies: [URL]) throws -> [String: String] {
        var groups: [String: String] = [:]
        for (folder, files) in Dictionary(grouping: movies, by: { $0.deletingLastPathComponent() }) {
            try Task.checkCancellation()
            let name = folder.lastPathComponent
            let match = season.firstMatch(in: name, range: NSRange(name.startIndex..., in: name))
            var number = match.flatMap { Int((name as NSString).substring(with: $0.range(at: 1))) }
            var series: String?
            var candidates: [URL] = []
            lazy var titles = Set(files.lazy.map { normalized($0.deletingPathExtension().lastPathComponent) })
            for file in files {
                try Task.checkCancellation()
                let title = file.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
                let range = NSRange(title.startIndex..., in: title)
                guard let marker = episode.firstMatch(in: title, range: range) else {
                    if match != nil, extra.firstMatch(in: title, range: range) == nil { candidates.append(file) }
                    continue
                }
                let end = NSMaxRange(marker.range)
                let suffix = NSRange(location: end, length: range.length - end)
                guard extra.firstMatch(in: title, range: suffix) == nil else { continue }
                // A leading “Sample” or “Trailer” can also be the show's name.
                // Ignore it only if the matching full episode is right here.
                if let tag = extra.firstMatch(in: title, options: .anchored, range: range),
                    NSMaxRange(tag.range) < marker.range.location,
                    titles.contains(normalized((title as NSString).substring(from: NSMaxRange(tag.range))))
                {
                    continue
                }
                let prefix = normalized((title as NSString).substring(to: marker.range.location))
                let value = [1, 2].compactMap { index -> Int? in
                    let part = marker.range(at: index)
                    return part.location == NSNotFound ? nil : Int((title as NSString).substring(with: part))
                }.first
                if let value, let number, value != number {
                    candidates.removeAll()
                    break
                }
                if let series, !prefix.isEmpty, series != prefix {
                    candidates.removeAll()
                    break
                }
                if !prefix.isEmpty { series = prefix }
                number = number ?? value
                candidates.append(file)
            }
            for file in candidates { groups[file.path] = folder.path }
        }
        return groups
    }
}

/// On-demand enumeration only; symbolic-link directories are not traversed.
enum SeasonFolderImporter {
    static func scan(
        _ directory: URL,
        progress: @Sendable (Int) -> Void = { _ in }
    ) throws -> SeasonFolderScan {
        try Task.checkCancellation()
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        let root = try directory.resourceValues(forKeys: keys)
        guard root.isDirectory == true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        var movies: [URL] = []
        var issues: [LibraryImportIssue] = []
        var inspected = 0
        func visit(_ folder: URL) throws {
            try Task.checkCancellation()
            let children: [URL]
            do {
                children = try manager.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
            } catch {
                issues.append(.failure(error, at: folder, directory: true))
                return
            }
            for child in children {
                try Task.checkCancellation()
                inspected += 1
                if inspected % 64 == 0 { progress(inspected) }
                do {
                    let values = try child.resourceValues(forKeys: keys)
                    if values.isDirectory == true {
                        if values.isSymbolicLink != true { try visit(child) }
                    } else if values.isRegularFile == true,
                        MediaFileTypes.accepts(child)
                    {
                        if manager.isReadableFile(atPath: child.path) {
                            movies.append(child.standardizedFileURL)
                        } else {
                            issues.append(.init(url: child, reason: .denied))
                        }
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    issues.append(.failure(error, at: child, directory: child.hasDirectoryPath))
                }
            }
        }
        try visit(directory)
        try Task.checkCancellation()
        movies.sort {
            let comparison = $0.path.localizedStandardCompare($1.path)
            return comparison == .orderedSame ? $0.path < $1.path : comparison == .orderedAscending
        }
        progress(inspected)
        if movies.isEmpty && issues.isEmpty {
            issues.append(.init(url: directory, reason: inspected == 0 ? .empty : .noVideos))
        }
        return SeasonFolderScan(
            movies: movies, seasonByMovie: try SeasonGrouping.membership(of: movies),
            issues: issues, inspectedFiles: inspected)
    }
}
