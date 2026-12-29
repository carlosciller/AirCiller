import Foundation

@main
struct FLACManifestSmokeTest {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let playlist = "#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:6,\nsegment.m4s\n#EXT-X-ENDLIST\n"
        for name in ["video.m3u8", "audio.m3u8"] {
            try playlist.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        for name in ["init.mp4", "segment.m4s"] {
            try Data(repeating: 0, count: 1000).write(to: directory.appendingPathComponent(name))
        }
        let probe = MediaProbe(
            duration: 6, fileSize: nil, bitRate: 1_000_000, videoStreamIndex: 0, videoCodec: "h264",
            videoProfile: "High", videoLevel: 31, hevcCodecIdentifier: nil, width: 1280, height: 720,
            frameRate: "24/1", colorTransfer: nil, isDolbyVision: false, dolbyVisionProfile: nil,
            dolbyVisionLevel: nil, dolbyVisionCompatibilityID: nil, audioTracks: [], subtitleTracks: [], chapters: [])
        let subtitle = SubtitleTrack(
            streamIndex: 2, codec: "webvtt", language: "eng", title: nil, isDefault: true,
            isForced: false, isHearingImpaired: false, externalPath: nil)
        // A misleading title must not be enough to advertise an incompatible
        // codec as Dolby Digital Plus JOC. Keep the original label in the menu.
        let cases: [(String, String, String?, Int, Bool)] = [
            ("aac", "Atmosphere", nil, 2, false), ("ac3", "Dolby Atmos", nil, 6, false),
            ("flac", "From Dolby Atmos", nil, 8, false), ("eac3", "Atmosphere", nil, 6, false),
            ("eac3", "English (non-Atmos)", nil, 6, false), ("eac3", "Sin Dolby Atmos", nil, 6, false),
            ("eac3", "Mixed from Atmos", nil, 6, false), ("eac3", "English Atmos", nil, 6, true),
            ("EAC3", "English.DDP5.1.DolbyAtmos", nil, 6, true),
            ("eac3", "Original", "Dolby Digital Plus + Dolby Atmos", 6, true),
        ]
        for (codec, title, profile, channels, expected) in cases {
            let audio = AudioTrack(
                streamIndex: 1, codec: codec, profile: profile, channels: channels, channelLayout: nil,
                language: "eng", title: title, isDefault: true)
            guard audio.isAtmos == expected, audio.displayName.contains(title) else { throw Failure.invalidManifest }
            for mode in [AudioOutputMode.original, .compatible, .stereo] {
                try SubtitleService.writeMasterPlaylist(
                    probe: probe, audio: audio, audioOutputMode: mode,
                    subtitle: subtitle, outputDirectory: directory)
                let master = try String(contentsOf: directory.appendingPathComponent("master.m3u8"), encoding: .utf8)
                guard master.contains("/JOC") == (expected && mode == .original) else { throw Failure.invalidManifest }
                if !expected && mode == .original {
                    guard master.contains("CHANNELS=\"\(channels)\"") else { throw Failure.invalidManifest }
                }
            }
        }
        print("Atmos: source codec, profile and title hints, real channel counts and converted output: OK")

        for channels in [1, 2, 6, 8] {
            let audio = AudioTrack(
                streamIndex: 1, codec: "FLAC", profile: nil, channels: channels, channelLayout: nil,
                language: "eng", title: nil, isDefault: true)
            for mode in AudioOutputMode.allCases {
                for selectedSubtitle in [nil, subtitle] {
                    try SubtitleService.writeMasterPlaylist(
                        probe: probe, audio: audio, audioOutputMode: mode,
                        subtitle: selectedSubtitle, outputDirectory: directory)
                    let master = try String(
                        contentsOf: directory.appendingPathComponent("master.m3u8"), encoding: .utf8)
                    guard master.contains("fLaC") == (mode == .original || mode == .losslessFLAC),
                        master.contains("wvtt") == (selectedSubtitle != nil),
                        mode != .original || master.contains("CHANNELS=\"\(channels)\"")
                    else { throw Failure.invalidManifest }
                }
            }
        }
        let pcm = AudioTrack(
            streamIndex: 1, codec: "pcm_s24le", profile: nil, channels: 8, channelLayout: "7.1",
            language: "eng", title: nil, isDefault: true, sampleRate: 48_000, bitsPerSample: 24)
        try SubtitleService.writeMasterPlaylist(
            probe: probe, audio: pcm, audioOutputMode: .losslessFLAC,
            subtitle: subtitle, outputDirectory: directory)
        let embedded = try String(contentsOf: directory.appendingPathComponent("master.m3u8"), encoding: .utf8)
        guard embedded.contains("fLaC"), embedded.contains("TYPE=AUDIO"),
            embedded.contains("TYPE=SUBTITLES"), embedded.contains("CHANNELS=\"8\""),
            embedded.contains("audio.m3u8")
        else { throw Failure.invalidManifest }
        let invalid = playlist.replacingOccurrences(of: "#EXTINF:6,", with: "#EXTINF:1e-18,")
        try invalid.write(to: directory.appendingPathComponent("audio.m3u8"), atomically: true, encoding: .utf8)
        do {
            try SubtitleService.writeMasterPlaylist(
                probe: probe, audio: pcm, audioOutputMode: .losslessFLAC, subtitle: nil, outputDirectory: directory)
            throw Failure.invalidManifest
        } catch AirCillerError.invalidVODPackage {}
        print("Original and multiplexed FLAC codec identifiers, channel counts, subtitles and explicit conversions: OK")
    }

    private enum Failure: Error { case invalidManifest }
}
