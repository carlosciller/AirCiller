import Foundation

@main
struct BundledEngineSmokeTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AirCiller-BundledEngine-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        for relativePath in [
            BundledEngine.ffmpegRelativePath,
            BundledEngine.ffprobeRelativePath,
            BundledEngine.airPlayPythonRelativePath,
        ] {
            let url = root.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            _ = FileManager.default.createFile(atPath: url.path, contents: Data())
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: url.path
            )
        }

        try checkLinks(root)
        try checkInstallation(root)
        guard BundledEngine.ffmpegExecutable(named: "ffmpeg", resources: root) != nil,
            BundledEngine.ffmpegExecutable(named: "ffprobe", resources: root) != nil,
            BundledEngine.ffmpegExecutable(named: "anything", resources: root) == nil,
            BundledEngine.airPlayPython(resources: root) != nil,
            BundledEngine.isRequired(infoDictionary: ["ACBundledEngineRequired": true]),
            !BundledEngine.isRequired(infoDictionary: [:])
        else {
            throw NSError(domain: "BundledEngineSmokeTest", code: 1)
        }

        // Explicit test paths cannot override an available bundled executable.
        guard
            BundledEngine.ffmpegExecutable(named: "ffmpeg", resources: root)?.path
                == root.appendingPathComponent(BundledEngine.ffmpegRelativePath).path
        else { throw NSError(domain: "BundledEngineSmokeTest.Precedence", code: 2) }

        for relativePath in [
            BundledEngine.ffmpegRelativePath, BundledEngine.ffprobeRelativePath,
            BundledEngine.airPlayPythonRelativePath,
        ] {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o644], ofItemAtPath: root.appendingPathComponent(relativePath).path
            )
        }
        guard BundledEngine.airPlayPython(resources: root) == nil,
            BundledEngine.airPlayPython(resources: nil) == nil
        else { throw NSError(domain: "BundledEngineSmokeTest.Python", code: 3) }

        for name in ["ffmpeg", "ffprobe"] {
            #if AIRCILLER_STANDALONE_TESTS
                let path = ProcessInfo.processInfo.environment["AIRCILLER_TEST_\(name.uppercased())"]
                let expected = path.flatMap {
                    $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0)
                        ? URL(fileURLWithPath: $0) : nil
                }
            #else
                let expected: URL? = nil
            #endif
            guard BundledEngine.ffmpegExecutable(named: name, resources: root) == expected,
                BundledEngine.ffmpegExecutable(named: name, resources: nil) == expected
            else { throw NSError(domain: "BundledEngineSmokeTest.Unavailable", code: 4) }
        }
        try FileManager.default.removeItem(at: root)
        guard BundledEngine.airPlayPython(resources: root) == nil else {
            throw NSError(domain: "BundledEngineSmokeTest.Missing", code: 5)
        }
        print("Bundled engine precedence, unavailable tools and test-only explicit paths: OK")
    }

    private static func checkInstallation(_ root: URL) throws {
        let files = FileManager.default
        let script = root.appendingPathComponent("AirCillerAirPlay.py")
        let vendor = root.appendingPathComponent("VendorPython")
        let artwork = root.appendingPathComponent("AirCillerArtwork.png")
        try Data().write(to: artwork)
        try files.createDirectory(at: vendor, withIntermediateDirectories: false)
        precondition(BundledEngine.airPlayInstallation(resources: root) == nil)
        try Data().write(to: script)
        precondition(BundledEngine.airPlayInstallation(resources: root)?.script == script)
        try files.removeItem(at: vendor)
        try Data().write(to: vendor)
        precondition(BundledEngine.airPlayInstallation(resources: root) == nil)
        try files.removeItem(at: vendor)
        try files.createSymbolicLink(at: vendor, withDestinationURL: root)
        precondition(BundledEngine.airPlayInstallation(resources: root) == nil)
        try files.removeItem(at: vendor)
    }

    private static func checkLinks(_ root: URL) throws {
        let files = FileManager.default
        let python = root.appendingPathComponent(BundledEngine.airPlayPythonRelativePath)
        let version = python.deletingLastPathComponent().appendingPathComponent("python3.13")
        try files.moveItem(at: python, to: version)
        try files.createSymbolicLink(atPath: python.path, withDestinationPath: "python3.13")
        precondition(BundledEngine.airPlayPython(resources: root) == python)
        try files.removeItem(at: python)
        let otherBin = root.appendingPathComponent("Other/bin")
        try files.createDirectory(at: otherBin, withIntermediateDirectories: true)
        let outside = otherBin.appendingPathComponent("python3.13")
        try files.copyItem(at: version, to: outside)
        try files.createSymbolicLink(at: python, withDestinationURL: outside)
        precondition(BundledEngine.airPlayPython(resources: root) == nil, "Wrong interpreter directory")
        try files.removeItem(at: python)
        try files.createDirectory(at: python, withIntermediateDirectories: false)
        precondition(BundledEngine.airPlayPython(resources: root) == nil, "A directory is not an executable")
        try files.removeItem(at: python)
        try files.moveItem(at: version, to: python)
        let engine = root.appendingPathComponent("Engine")
        let pinned = root.appendingPathComponent("Pinned")
        try files.moveItem(at: engine, to: pinned)
        try files.createSymbolicLink(at: engine, withDestinationURL: pinned)
        #if AIRCILLER_STANDALONE_TESTS
            precondition(
                BundledEngine.ffmpegExecutable(named: "ffprobe", resources: root)?.path.hasPrefix(root.path) == true)
        #else
            precondition(BundledEngine.ffmpegExecutable(named: "ffprobe", resources: root) == nil)
        #endif
        try files.removeItem(at: engine)
        try files.moveItem(at: pinned, to: engine)
    }
}
