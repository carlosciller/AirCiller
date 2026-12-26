import Foundation

@main
struct DiagnosticsReportSmokeTest {
    static func main() throws {
        let privatePath = "/" + ["Users", "placeholder", "My Movie", "private"].joined(separator: "/")
        let volumePath = "/" + ["Volumes", "External", "Secret Movie"].joined(separator: "/")
        let privateAddress = ["192", "168", "1", "33"].joined(separator: ".")
        let snapshot = DiagnosticsReportSnapshot(
            appVersion: "0.10.3",
            appBuild: "43",
            systemVersion: "macOS 27.0",
            architecture: "arm64",
            appLanguage: "en",
            playbackState: "playing",
            playbackRoute: "HLS/fMP4 VOD",
            currentTime: 90,
            duration: 7_200,
            rebufferEvents: 1,
            networkReady: true,
            videoCodec: "hevc",
            videoDimensions: "3840x2160",
            dolbyVisionProfile: 8,
            hdr: true,
            audioCodec: "eac3",
            audioMode: "original",
            subtitleCodec: "webvtt",
            subtitleKind: "standard",
            receiver: DiagnosticReceiver(model: "AppleTV14,1", osVersion: "26.6", protocolVersion: "AirPlay 2"),
            authorizationState: "authorized",
            ffmpeg: DiagnosticComponent(version: "9.0.1", source: "Homebrew \(privatePath)", isReady: true),
            airPlay: DiagnosticComponent(
                version: "Python 3.13.7 token=abc123, source \(volumePath)", source: privateAddress, isReady: false)
        )
        let report = DiagnosticsReport.render(
            snapshot,
            generatedAt: Date(timeIntervalSince1970: 0)
        )
        let required = [
            "AirCiller: 0.10.3 (43)",
            "Playback route: HLS/fMP4 VOD",
            "Receiver model: AppleTV14,1",
            "Receiver system: tvOS 26.6",
            "Receiver protocol: AirPlay 2",
            "AirPlay engine: Python 3.13.7",
            "[address removed] · unavailable",
            "[path removed]",
            "[secret removed]",
            "[address removed]",
        ]
        for (index, value) in required.enumerated() where !report.contains(value) {
            throw NSError(domain: "DiagnosticsReportSmokeTest.MissingRedaction", code: index + 1)
        }
        let forbidden = [privatePath, volumePath, "Secret Movie", "abc123", privateAddress]
        for (index, value) in forbidden.enumerated() where report.contains(value) {
            throw NSError(domain: "DiagnosticsReportSmokeTest.LeakedValue", code: index + 1)
        }
        for id in ["Mac16,8", "MacBookAir10,1", "MacBookPro18,2", "iMac19,1", "Macmini8,1"] {
            let mac = DiagnosticReceiver(model: id, osVersion: "27.0.1", protocolVersion: "AirPlay")
            precondition(mac.model == id && mac.system == "macOS 27.0.1")
        }
        for value in [
            "Personal Laptop", "AppleTV14,1\n", "fe80::1%en0", "27.0\nLabel: Private Host", privateAddress, "Apple TV",
        ] {
            let custom = DiagnosticReceiver(model: value, osVersion: "27.0", protocolVersion: value)
            precondition(custom.model == "unknown" && custom.system == "unknown" && custom.protocolVersion == "unknown")
            precondition(
                DiagnosticReceiver(model: "Mac16,8", osVersion: value, protocolVersion: "AirPlay").system == "unknown")
        }
        print("Local diagnostics are useful and exclude personal paths, addresses, and credentials: OK")
    }
}
