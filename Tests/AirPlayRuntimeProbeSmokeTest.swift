import Foundation

@main
struct AirPlayRuntimeProbeSmokeTest {
    static func main() throws {
        let vendor = URL(fileURLWithPath: "/private/tmp/AirCiller Vendor")
        let environment = AirPlayRuntimeProbe.environment(
            vendorDirectory: vendor,
            base: [
                "PATH": "/usr/bin", "PYTHONHOME": "/gone", "PYTHONPATH": "/old",
                "PYTHONINSPECT": "1", "PYTHONUSERBASE": "/other", "__PYVENV_LAUNCHER__": "/other/python",
            ]
        )
        let script = URL(fileURLWithPath: "/private/tmp/AirCiller Test/bridge.py")
        let arguments = AirPlayRuntimeProbe.arguments(script: script)
        guard arguments.contains(where: { $0.contains("import pyatv") && $0.contains("runpy.run_path") }),
            arguments.last == script.path,
            environment["PYTHONPATH"] == vendor.path,
            environment["PYTHONHOME"] == nil, environment["PYTHONINSPECT"] == nil,
            environment["PYTHONUSERBASE"] == nil, environment["__PYVENV_LAUNCHER__"] == nil,
            environment["PYTHONNOUSERSITE"] == "1", environment["PYTHONSAFEPATH"] == "1",
            environment["PATH"] == "/usr/bin",
            AirPlayRuntimeProbe.isReady(status: 0, output: AirPlayRuntimeProbe.marker),
            AirPlayRuntimeProbe.isReady(status: 0, output: "note\n\(AirPlayRuntimeProbe.marker)\n"),
            !AirPlayRuntimeProbe.isReady(status: 0, output: "missing: \(AirPlayRuntimeProbe.marker)"),
            !AirPlayRuntimeProbe.isReady(status: 1, output: AirPlayRuntimeProbe.marker),
            !AirPlayRuntimeProbe.isReady(status: 0, output: "Python 3.13.15")
        else {
            throw NSError(domain: "AirPlayRuntimeProbeSmokeTest", code: 1)
        }

        print("AirPlay readiness requires imports from the bundled engine, not only Python: OK")
    }
}
