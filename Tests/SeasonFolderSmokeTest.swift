import Foundation

@main
struct SeasonFolderSmokeTest {
    static func main() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("AirCillerSeason-\(UUID())")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        for name in ["Episode 10.mkv", "Episode 2.mkv", "Episode 1.MP4", ".hidden.mkv", "notes.txt"] {
            try Data("fixture".utf8).write(to: root.appendingPathComponent(name))
        }
        let extras = root.appendingPathComponent("Extras")
        try manager.createDirectory(at: extras, withIntermediateDirectories: true)
        try Data("extra".utf8).write(to: extras.appendingPathComponent("Interview.mov"))
        try manager.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
        let result = try SeasonFolderImporter.scan(root)
        guard
            result.movies.map(\.lastPathComponent) == [
                "Episode 1.MP4", "Episode 2.mkv", "Episode 10.mkv", "Interview.mov",
            ], result.issues.isEmpty, result.seasonByMovie.count == 3,
            result.seasonByMovie.values.allSatisfy({ $0 == root.standardizedFileURL.path })
        else { throw Failure("sorted movies or nested extras: \(result)") }
        try groupingExamples(root)
        let cancelled = Task {
            try Task.checkCancellation()
            return try SeasonFolderImporter.scan(root)
        }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            throw Failure()
        } catch is CancellationError {}
        let inaccessible = root.appendingPathComponent("Unavailable")
        try manager.createDirectory(at: inaccessible, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: inaccessible.appendingPathComponent("Episode.mkv"))
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: inaccessible.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: inaccessible.path) }
        let partial = try SeasonFolderImporter.scan(root)
        let unreadablePaths = partial.issues.map { $0.url.standardizedFileURL.path }
        guard partial.movies.map(\.path) == result.movies.map(\.path),
            partial.issues.first?.reason == .denied,
            unreadablePaths.contains(inaccessible.standardizedFileURL.path)
        else {
            FileHandle.standardError.write(
                Data(
                    "Partial failure fixture: actual=\(partial.movies.map(\.path)), expected=\(result.movies.map(\.path)), unreadable=\(unreadablePaths), expectedUnavailable=\(inaccessible.path)\n"
                        .utf8))
            throw Failure()
        }
        let many = root.appendingPathComponent("Many")
        try manager.createDirectory(at: many, withIntermediateDirectories: true)
        for index in 0..<128 {
            try Data("fixture".utf8).write(to: many.appendingPathComponent("Episode \(index).mkv"))
        }
        let began = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let running = Task.detached {
            try SeasonFolderImporter.scan(many) { _ in
                began.signal()
                resume.wait()
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !hasStarted(began) {
            guard ContinuousClock.now < deadline else {
                running.cancel()
                resume.signal()
                throw Failure()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        running.cancel()
        resume.signal()
        do {
            _ = try await running.value
            throw Failure()
        } catch is CancellationError {}
        print(
            "Season folders: numeric order, recursion, extras, hidden files, symlink cycles, partial failures and in-flight cancellation: OK"
        )
    }

    private static func groupingExamples(_ root: URL) throws {
        let cases: [([String], [String])] = [
            (["Harbour/Harbour (2005).mkv"], []),
            (["Film 01.mp4", "Film 02.mp4", "1917.mkv", "Film.1920x1080.mkv"], []),
            (["Show.S01E01.mkv", "Preview.mp4"], ["Show.S01E01.mkv"]),
            (
                ["Episode 1.mkv", "Episode 2.mp4", "Episode 3.mp4", "Episode import.mp4"],
                ["Episode 1.mkv", "Episode 2.mp4", "Episode 3.mp4"]
            ),
            (["Tides/Season 1/01.mp4", "Tides/Season 1/Trailer.mov"], ["Tides/Season 1/01.mp4"]),
            (["Tides/Temporada 2/Piloto.mkv"], ["Tides/Temporada 2/Piloto.mkv"]),
            (["Mar.1x01.mkv", "Mar.1x02.mp4"], ["Mar.1x01.mkv", "Mar.1x02.mp4"]),
            (["Mar - Capítulo 1.mkv"], ["Mar - Capítulo 1.mkv"]),
            (["T2/T2 Trainspotting.mkv", "S1/Drama.mp4"], []),
            (["Series/E01 - Pilot.mkv", "Series/E02.mkv"], ["Series/E01 - Pilot.mkv", "Series/E02.mkv"]),
            (["Extra.S01E01.mkv", "Extra.S01E01.Trailer.mp4"], ["Extra.S01E01.mkv"]),
            (
                ["Sample.Tides.S01E01.mp4", "Tides.S01E01.mkv", "Tides.S01E02.mkv", "Tráiler - Tides S01E02.mov"],
                ["Tides.S01E01.mkv", "Tides.S01E02.mkv"]
            ),
            (
                ["Trailer Park.S01E01.mkv", "Trailer Park.S01E02.mkv"],
                ["Trailer Park.S01E01.mkv", "Trailer Park.S01E02.mkv"]
            ),
            (["Bonus.Show.S01E01.mkv", "Show.S01E02.mp4"], []),
            (["One.S01E01.mp4", "Other.S01E02.mp4"], []),
            (["Show.S01E01.mkv", "Show.S02E01.mkv"], []),
            (["S01/01.mkv", "S02/01.mkv", "Extras/Interview.mov"], ["S01/01.mkv", "S02/01.mkv"]),
        ]
        for (names, episodes) in cases {
            let urls = names.map { root.appendingPathComponent($0) }
            let membership = try SeasonGrouping.membership(of: urls)
            for (url, name) in zip(urls, names) {
                let expected = episodes.contains(name) ? url.deletingLastPathComponent().path : nil
                guard membership[url.path] == expected else {
                    throw Failure("Incorrect folder decision for \(name)")
                }
            }
        }
        let missing = CocoaError(.fileReadNoSuchFile)
        guard LibraryImportIssue.failure(missing, at: root, directory: false).reason == .missingFile,
            LibraryImportIssue.failure(missing, at: root, directory: true).reason == .missingFolder,
            LibraryImportIssue.failure(
                missing, at: URL(fileURLWithPath: "/Volumes/\(UUID())/film.mkv"), directory: false
            ).reason == .missingVolume
        else { throw Failure("missing location classification") }
    }
    // Nonblocking poll; the scanner's pause itself remains on its detached worker.
    private static func hasStarted(_ semaphore: DispatchSemaphore) -> Bool {
        semaphore.wait(timeout: .now()) == .success
    }
    private struct Failure: Error {
        let reason: String
        init(_ reason: String = "scan or cancellation") { self.reason = reason }
    }
}
