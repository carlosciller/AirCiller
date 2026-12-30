import Foundation

enum AirPlayRuntimeProbe {
    static let marker = "AirCiller AirPlay engine ready"

    static func arguments(script: URL) -> [String] {
        [
            "-c",
            """
            import pyatv, aiohttp, requests, zeroconf
            import runpy, sys
            print("Python", sys.version.split()[0])
            bridge = runpy.run_path(sys.argv[1])
            if callable(bridge.get("play_command")):
                print("\(marker)")
            """,
            script.path,
        ]
    }

    static func environment(
        vendorDirectory: URL,
        base: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        // A launcher may supply a different interpreter home or add packages
        // from the user's current directory. Probe and play from the same tree.
        var environment = base.filter { !$0.key.hasPrefix("PYTHON") && $0.key != "__PYVENV_LAUNCHER__" }
        environment["PYTHONPATH"] = vendorDirectory.path
        environment["PYTHONNOUSERSITE"] = "1"
        environment["PYTHONSAFEPATH"] = "1"
        environment["PYTHONIOENCODING"] = "utf-8"
        environment["PYTHONPYCACHEPREFIX"] =
            FileManager.default.temporaryDirectory
            .appendingPathComponent("AirCiller-PythonCache", isDirectory: true).path
        return environment
    }

    static func isReady(status: Int32, output: String) -> Bool {
        status == 0 && output.split(whereSeparator: \.isNewline).contains(Substring(marker))
    }
}
