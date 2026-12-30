import Foundation

/// Resolves the playback tools shipped as part of the AirCiller app release.
enum BundledEngine {
    static let ffmpegRelativePath = "Engine/ffmpeg/bin/ffmpeg"
    static let ffprobeRelativePath = "Engine/ffmpeg/bin/ffprobe"
    static let airPlayPythonRelativePath = "Engine/airplay/python/bin/python3"

    struct AirPlayInstallation {
        let script: URL
        let vendor: URL
        let artwork: URL
        let python: URL
    }

    static func airPlayInstallation(resources: URL? = Bundle.main.resourceURL) -> AirPlayInstallation? {
        guard let resources, let python = airPlayPython(resources: resources) else { return nil }
        let script = resources.appendingPathComponent("AirCillerAirPlay.py")
        let vendor = resources.appendingPathComponent("VendorPython", isDirectory: true)
        let artwork = resources.appendingPathComponent("AirCillerArtwork.png")
        guard hasType(script, .typeRegular), hasType(vendor, .typeDirectory), hasType(artwork, .typeRegular) else {
            return nil
        }
        return AirPlayInstallation(script: script, vendor: vendor, artwork: artwork, python: python)
    }

    private static func hasType(_ url: URL, _ type: FileAttributeType, fileManager: FileManager = .default) -> Bool {
        let attributes = try? fileManager.attributesOfItem(atPath: url.path)
        return attributes?[.type] as? FileAttributeType == type
    }

    static var isRequired: Bool {
        isRequired(infoDictionary: Bundle.main.infoDictionary)
    }

    static func isRequired(infoDictionary: [String: Any]?) -> Bool {
        infoDictionary?["ACBundledEngineRequired"] as? Bool == true
    }

    static func ffmpegExecutable(
        named name: String,
        resources: URL? = Bundle.main.resourceURL,
        fileManager: FileManager = .default
    ) -> URL? {
        let relativePath: String
        switch name {
        case "ffmpeg": relativePath = ffmpegRelativePath
        case "ffprobe": relativePath = ffprobeRelativePath
        default: return nil
        }
        if let bundled = executable(relativePath: relativePath, resources: resources, fileManager: fileManager) {
            return bundled
        }
        #if AIRCILLER_STANDALONE_TESTS
            // Explicit tool paths for standalone fixtures, never compiled into app builds.
            guard !isRequired, Bundle.main.bundleURL.pathExtension != "app",
                let path = ProcessInfo.processInfo.environment["AIRCILLER_TEST_\(name.uppercased())"],
                path.hasPrefix("/"), fileManager.isExecutableFile(atPath: path)
            else { return nil }
            return URL(fileURLWithPath: path)
        #else
            return nil
        #endif
    }

    static func airPlayPython(
        resources: URL? = Bundle.main.resourceURL,
        fileManager: FileManager = .default
    ) -> URL? {
        executable(
            relativePath: airPlayPythonRelativePath,
            resources: resources,
            fileManager: fileManager
        )
    }

    private static func executable(
        relativePath: String,
        resources: URL?,
        fileManager: FileManager
    ) -> URL? {
        guard let resources else { return nil }
        let url = resources.appendingPathComponent(relativePath)
        guard fileManager.isExecutableFile(atPath: url.path) else { return nil }
        let resolved = url.resolvingSymlinksInPath()
        var root = resources.resolvingSymlinksInPath()
        var path = relativePath
        #if AIRCILLER_STANDALONE_TESTS
            // CLI benchmarks share the verified Engine directory, never a
            // host binary. Keep the same checks inside that pinned tree.
            if relativePath.hasPrefix("Engine/ffmpeg/") {
                root = root.appendingPathComponent("Engine").resolvingSymlinksInPath()
                path = String(relativePath.dropFirst("Engine/".count))
            }
        #endif
        let directory = root.appendingPathComponent(path).deletingLastPathComponent()
        guard resolved.deletingLastPathComponent().path == directory.path,
            hasType(resolved, .typeRegular, fileManager: fileManager)
        else { return nil }
        return url
    }
}
