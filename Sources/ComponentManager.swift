import Foundation
import Observation

@Observable
@MainActor
final class ComponentManager {
    private(set) var statuses: [ManagedComponent: ManagedComponentStatus] = [:]
    var hasRefreshed: Bool { !statuses.isEmpty }

    func status(for component: ManagedComponent) -> ManagedComponentStatus {
        statuses[component] ?? .missing(component)
    }

    func refresh() async {
        guard !Task.isCancelled else { return }
        let snapshot = await Self.scan()
        guard !Task.isCancelled else { return }
        statuses = snapshot.statuses
    }

    nonisolated static func ffmpegVersion(from output: String) -> String? {
        firstMatch(in: output, pattern: #"ffmpeg version\s+([^\s]+)"#)
    }

    nonisolated static func pythonVersion(from output: String) -> String? {
        firstMatch(in: output, pattern: #"Python\s+(\d+\.\d+\.\d+)"#)
    }

    nonisolated static func isCompatiblePythonVersion(_ version: String?) -> Bool {
        guard let version else { return false }
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts[0] == "3" && parts[1] == "13"
    }

    private nonisolated static func scan() async -> ComponentSnapshot {
        async let ffmpeg = videoStatus()
        async let airPlay = airPlayStatus()
        return await ComponentSnapshot(statuses: [.ffmpeg: ffmpeg, .airPlay: airPlay])
    }

    private nonisolated static func videoStatus() async -> ManagedComponentStatus {
        guard let ffmpeg = BundledEngine.ffmpegExecutable(named: "ffmpeg"),
            let ffprobe = BundledEngine.ffmpegExecutable(named: "ffprobe")
        else { return .missing(.ffmpeg) }

        async let encoder = commandOutput(ffmpeg)
        async let probe = commandOutput(ffprobe)
        let version = await encoder.flatMap(ffmpegVersion(from:))
        let probeVersion = await probe.flatMap { firstMatch(in: $0, pattern: #"ffprobe version\s+([^\s]+)"#) }
        return ManagedComponentStatus(
            component: .ffmpeg, version: version, path: ffmpeg.path, source: "AirCiller",
            isCompatible: version != nil && version == probeVersion)
    }

    private nonisolated static func airPlayStatus() async -> ManagedComponentStatus {
        guard let installation = BundledEngine.airPlayInstallation() else { return .missing(.airPlay) }
        let result = try? await runProcess(
            executablePath: installation.python.path,
            arguments: AirPlayRuntimeProbe.arguments(script: installation.script),
            environment: AirPlayRuntimeProbe.environment(vendorDirectory: installation.vendor),
            maximumOutputBytes: 262_144
        )
        let version = result.flatMap { pythonVersion(from: $0.output) }
        let ready = result.map { AirPlayRuntimeProbe.isReady(status: $0.status, output: $0.output) } ?? false
        return ManagedComponentStatus(
            component: .airPlay, version: version, path: installation.python.path, source: "AirCiller",
            isCompatible: isCompatiblePythonVersion(version) && ready)
    }

    private nonisolated static func commandOutput(_ executable: URL) async -> String? {
        guard
            let result = try? await runProcess(
                executablePath: executable.path,
                arguments: ["-version"],
                environment: nil,
                maximumOutputBytes: 262_144
            ), result.status == 0
        else { return nil }
        return result.output
    }

    private nonisolated static func runProcess(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        maximumOutputBytes: Int
    ) async throws -> ProcessResult {
        let result = try await CapturedProcess.run(
            executable: URL(fileURLWithPath: executablePath),
            arguments: arguments,
            environment: environment,
            maximumOutputBytes: maximumOutputBytes
        )
        return ProcessResult(
            status: result.status,
            output: String(decoding: result.output + result.errorOutput, as: UTF8.self)
        )
    }

    private nonisolated static func firstMatch(in text: String, pattern: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = expression.firstMatch(in: text, range: range), match.numberOfRanges > 1,
            let capture = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[capture])
    }

}

private struct ComponentSnapshot: Sendable {
    let statuses: [ManagedComponent: ManagedComponentStatus]
}

private struct ProcessResult: Sendable {
    let status: Int32
    let output: String
}
