import AVFoundation
import CryptoKit
import Foundation

/// Only called on the two small files generated in a new, guarded work directory.
@MainActor @main
struct LocalMediaRoundTrip {
    enum Failure: Error {
        case fixture, cache, inventory, mux, videoOrAudio, subtitles
    }

    static func main() async {
        do {
            guard let engine = Executables.find("ffmpeg") else { throw Failure.fixture }
            let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            for route in ["hls", "direct"] {
                try await check(route, in: root, engine: engine)
            }
        } catch {
            FileHandle.standardError.write(Data("Local media check failed: \(error)\n".utf8))
            exit(1)
        }
    }

    static func check(_ route: String, in root: URL, engine: URL) async throws {
        let direct = route == "direct"
        let input = root.appendingPathComponent(route + ".mkv")
        let probe = try await MediaProbeService.probe(url: input)
        guard let audio = probe.audioTracks.first, let subtitle = probe.subtitleTracks.first,
            probe.videoCodec == (direct ? "hevc" : "h264"), probe.isHDR == direct,
            audio.codec == (direct ? "eac3" : "aac"), audio.channels == (direct ? 6 : 2)
        else { throw Failure.fixture }

        let cache = PreparedMediaCache(
            rootDirectory: root.appendingPathComponent(route + "-cache"), limitBytes: 512 * 1_024 * 1_024)
        var cold: SHA256Digest?
        for pass in ["cold", "hot"] {
            let folder = root.appendingPathComponent("\(route)-\(pass)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let hit: Bool
            if direct {
                hit = try await checkDirect(input, probe, audio, subtitle, engine, folder, cache)
            } else {
                let result = try await HLSPreparationService.prepare(
                    input: input, probe: probe, audio: audio, outputMode: .original, audioDelay: 0,
                    subtitle: subtitle, subtitleDelay: 0, outputDirectory: folder, ffmpegURL: engine, cache: cache)
                hit = result.usedCache
                let playlist = try String(contentsOf: folder.appendingPathComponent("subtitles.m3u8"), encoding: .utf8)
                let cues = try playlist.split(separator: "\n").filter { $0.hasSuffix(".vtt") }.map {
                    try String(contentsOf: folder.appendingPathComponent(String($0)), encoding: .utf8)
                }
                guard playlist.contains("#EXT-X-ENDLIST"), cues.first?.contains("First caption") == true,
                    cues.last?.contains("Final caption") == true,
                    cues.filter({ $0.contains("Boundary caption") }).count == 2
                else { throw Failure.subtitles }
            }

            guard hit == (pass == "hot") else { throw Failure.cache }
            var hash = SHA256()
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() {
                let bytes = try Data(contentsOf: folder.appendingPathComponent(name), options: .mappedIfSafe)
                hash.update(data: Data(name.utf8) + [0] + Data(SHA256.hash(data: bytes)))
            }
            let digest = hash.finalize()
            if let cold, cold != digest { throw Failure.inventory }
            cold = digest
            print(route, pass, "hit:", hit, digest)
        }
    }

    static func checkDirect(
        _ input: URL, _ probe: MediaProbe, _ audio: AudioTrack, _ subtitle: SubtitleTrack,
        _ engine: URL, _ folder: URL, _ cache: PreparedMediaCache
    ) async throws -> Bool {
        func arguments(_ output: URL) -> [String] {
            DirectFileCommandBuilder.arguments(
                input: input, output: output, probe: probe, audio: audio, outputMode: .original,
                audioDelay: 0, subtitle: subtitle, subtitleDelay: 0)
        }

        let output = folder.appendingPathComponent("movie.mp4")
        let key = try PreparedMediaCache.makeDirectKey(
            source: input, engineURL: engine, arguments: arguments(URL(fileURLWithPath: "/movie.mp4")),
            subtitleInputs: [])
        let result = try await DirectPreparationCache.prepare(
            directory: folder, cache: cache, key: key,
            build: {
                let mux = try await CapturedProcess.run(executable: engine, arguments: arguments(output))
                guard mux.status == 0 else { throw Failure.mux }
            },
            validate: {
                let info = try await MediaProbeService.probe(url: output)
                guard info.isHDR, info.videoCodec == "hevc", info.audioTracks.first?.codec == "eac3",
                    info.audioTracks.first?.channels == 6
                else { throw Failure.videoOrAudio }
                return info
            })
        let asset = AVURLAsset(url: output)
        // AVFoundation can offer a forced-only option for a single physical track.
        guard try await asset.load(.isPlayable), result.probe.subtitleTracks.count == 1,
            let group = try await asset.loadMediaSelectionGroup(for: .legible),
            let english = group.options.first(where: {
                $0.extendedLanguageTag?.hasPrefix("en") == true
                    && !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
            })
        else { throw Failure.subtitles }
        let item = AVPlayerItem(asset: asset)
        item.select(english, in: group)
        let captions = try await CapturedProcess.run(
            executable: engine,
            arguments: ["-nostdin", "-v", "error", "-i", output.path, "-map", "0:s:0", "-f", "srt", "pipe:1"],
            outputPolicy: .complete)
        let text = String(decoding: captions.output, as: UTF8.self)
        guard item.currentMediaSelection.selectedMediaOption(in: group) == english, captions.status == 0,
            ["First caption", "Boundary caption", "Final caption"].allSatisfy({ text.contains($0) })
        else { throw Failure.subtitles }
        if !result.usedCache {
            guard try await cache.store(key: key, from: folder) else { throw Failure.cache }
        }
        return result.usedCache
    }
}
