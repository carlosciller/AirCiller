import Foundation

@main
struct MediaProbeValidationSmokeTest {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AirCiller-ProbeValidation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = root.appendingPathComponent("ffprobe-fixture")
        let movie = root.appendingPathComponent("fixture.mkv")
        try await verifySelectiveExtradata(fixture: fixture, movie: movie)
        try await verifyMetadataLimit(fixture: fixture, movie: movie)
        try await verifyReadErrors(fixture: fixture, movie: movie)
        try verifySidecarRoles(in: root)
        for duration in ["nan", "inf", "1e100", "-1", "12.5"] {
            let json = """
                {"streams":[{"index":0,"codec_type":"video","codec_name":"h264","profile":"High"}],
                 "format":{"duration":"\(duration)","format_name":"matroska,webm","size":"68400000000","bit_rate":"74200000"},
                 "chapters":[{"id":0,"start_time":"0","end_time":"10"},
                             {"id":1,"start_time":"nan","end_time":"inf"}]}
                """
            try "#!/bin/sh\nprintf '%s' '\(json)'\n".write(to: fixture, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
            do {
                let probe = try await MediaProbeService.probe(url: movie, ffprobeURL: fixture)
                guard duration == "12.5", probe.duration == 12.5, probe.chapters.count == 1 else {
                    throw Failure.acceptedInvalidData
                }
                precondition(probe.containerLabel(for: movie) == "MKV" && probe.videoLabel == "H.264")
                precondition(probe.videoProfile == "High" && probe.bitrateLabel?.hasSuffix(" Mb/s") == true)
                precondition(probe.sizeLabel != nil)
            } catch AirCillerError.probeFailed {
                guard duration != "12.5" else { throw Failure.rejectedValidData }
            }
        }
        for (programs, duration, accepted) in [(1, "60", true), (2, "60", false), (1, "0", false)] {
            let programJSON = Array(repeating: "{\"program_id\":1}", count: programs).joined(separator: ",")
            let json = """
                {"streams":[{"index":0,"codec_type":"video","codec_name":"hevc"}],
                 "programs":[\(programJSON)],"format":{"format_name":"mpegts","start_time":"3601.379","duration":"\(duration)"}}
                """
            try "#!/bin/sh\nprintf '%s' '\(json)'\n".write(to: fixture, atomically: true, encoding: .utf8)
            do {
                let media = try await MediaProbeService.probe(url: movie, ffprobeURL: fixture)
                guard accepted, media.packetTimeOrigin == 3601.379 else { throw Failure.acceptedInvalidData }
                precondition(media.containerLabel(for: movie) == "MPEG-TS" && media.videoLabel == "HEVC")
                precondition(media.sizeLabel == nil && media.bitrateLabel == nil)
            } catch AirCillerError.probeFailed {
                guard !accepted else { throw Failure.rejectedValidData }
            }
        }
        for (fields, precision, eligible) in [
            ("\"sample_fmt\":\"s16\",\"bits_per_sample\":0", Int?.some(16), true),
            ("\"sample_fmt\":\"s32\",\"bits_per_raw_sample\":\"24\"", Int?.some(24), true),
            ("\"sample_fmt\":\"s32\",\"bits_per_raw_sample\":\"20\"", Int?.some(20), false),
            ("\"sample_fmt\":\"s32\",\"bits_per_sample\":0", Int?.none, false),
        ] {
            let json = """
                {"streams":[{"index":0,"codec_type":"video","codec_name":"h264"},
                {"index":1,"codec_type":"audio","codec_name":"pcm_bluray",
                "sample_rate":"48000","channels":2,"channel_layout":"stereo",\(fields)}],
                "format":{"duration":"8"}}
                """
            try "#!/bin/sh\nprintf '%s' '\(json)'\n".write(to: fixture, atomically: true, encoding: .utf8)
            let probe = try await MediaProbeService.probe(url: movie, ffprobeURL: fixture)
            guard let audio = probe.audioTracks.first, audio.sampleRate == 48_000,
                audio.bitsPerSample == precision, audio.canPrepareLosslessFLAC == eligible
            else { throw Failure.acceptedInvalidData }
        }
        print("Blu-ray PCM precision: explicit raw bits, decoder-specific signed16, no s32 inference: OK")
        print("Invalid media durations are rejected; invalid chapters are ignored: OK")
        print("Transport streams require one program and a finite duration: OK")
    }

    private static func verifyReadErrors(fixture: URL, movie: URL) async throws {
        let fallback = "No se pudo leer el archivo. Comprueba que esté disponible y vuelve a intentarlo."
        let missing = "Comprueba que el archivo siga en su ubicación y que la unidad esté conectada."
        let denied = "No tienes permiso para leer este archivo. Revisa sus permisos en el Finder."
        let invalid = "No se reconoce el formato. Comprueba si terminó la descarga o la copia."
        for (code, expected) in [(-2, missing), (-13, denied), (-1, denied), (-1_094_995_529, invalid), (42, fallback)]
        {
            try """
            #!/bin/sh
            printf '%s' '{"error":{"code":\(code),"string":"Private metadata"}}'
            printf 'Private path %s' "$*" >&2
            exit 1
            """.write(to: fixture, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
            do {
                _ = try await MediaProbeService.probe(url: movie, ffprobeURL: fixture)
                preconditionFailure("Accepted an unsuccessful media probe")
            } catch AirCillerError.probeFailed(let message) {
                precondition(message == L10n.text(expected), "Explain the probe error without private output")
            }
        }
    }

    private static func verifyMetadataLimit(fixture: URL, movie: URL) async throws {
        try """
        #!/bin/sh
        /bin/dd if=/dev/zero bs=65536 count=256 2>/dev/null
        printf '%s' '{"streams":[{"index":0,"codec_type":"video","codec_name":"h264"}],"format":{"duration":"95"}}'
        """.write(to: fixture, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
        do {
            _ = try await MediaProbeService.probe(url: movie, ffprobeURL: fixture)
            throw Failure.acceptedInvalidData
        } catch AirCillerError.probeFailed(let message) {
            guard message.contains("16 MiB") else { throw Failure.rejectedValidData }
        }
    }

    private static func verifySelectiveExtradata(fixture: URL, movie: URL) async throws {
        let metadata =
            #"{"streams":[{"index":0,"codec_type":"video","codec_name":"mjpeg","width":4000,"height":4000,"disposition":{"attached_pic":1}},{"index":4,"codec_type":"video","codec_name":"hevc","width":1920,"height":1080,"color_transfer":"smpte2084","side_data_list":[{"side_data_type":"DOVI configuration record","dv_profile":8,"dv_bl_signal_compatibility_id":1}]},{"index":6,"codec_type":"audio","codec_name":"eac3","channels":6},{"index":7,"codec_type":"subtitle","codec_name":"hdmv_pgs_subtitle","tags":{"language":"eng"}}],"format":{"duration":"12.5"}}"#
        let configuration =
            #"{"streams":[{"index":4,"codec_name":"hevc","extradata":"\n00000000: 0101 0000 0000 0000 0000 0000 78","side_data_list":[{},{}]}]}"#
        try """
        #!/bin/sh
        case "$*" in
          *-select_streams*)
            case "$*" in *'-select_streams 4'*) ;; *) exit 81;; esac
            printf '%s' '\(configuration)';;
          *)
            case "$*" in *-show_data*|*extradata*) exit 82;; esac
            printf '%s' '\(metadata)';;
        esac
        """.write(to: fixture, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
        let result = try await MediaProbeService.probe(url: movie, ffprobeURL: fixture)
        guard result.videoStreamIndex == 4, result.hevcCodecIdentifier == "hvc1.1.00000000.L120",
            result.isDolbyVision, result.dolbyVisionProfile == 8, result.dolbyVisionCompatibilityID == 1,
            result.audioTracks.first?.streamIndex == 6, result.subtitleTracks.first?.streamIndex == 7,
            result.duration == 12.5
        else { throw Failure.rejectedValidData }
        print("Probe extradata: only selected HEVC video, no attachment dump; HDR, audio and subtitles retained: OK")
    }

    private static func verifySidecarRoles(in root: URL) throws {
        let title = "Forced Perspective"
        let movie = root.appendingPathComponent(title + ".mkv")
        let idx = root.appendingPathComponent(title + ".idx")
        let sub = root.appendingPathComponent(title + ".sub")
        try Data([0, 0, 1, 0xBA, 0, 0, 0, 0]).write(to: sub)
        let index =
            "# VobSub index file, v7\nsize: 720x576\npalette: "
            + Array(repeating: "ffffff", count: 16).joined(separator: ", ")
            + "\nlangidx: 0\nid: en, index: 0\nalt: Dialogue\ntimestamp: 00:00:00:000, filepos: 0\n"
        try index.write(to: idx, atomically: true, encoding: .utf8)
        let discovered = MediaProbeService.discoverExternalSubtitles(for: movie)
        let manual = try MediaProbeService.externalTracks(url: sub, movieStem: title)
        guard discovered.count == 1, manual == discovered, !manual[0].isDescribedAsForced else {
            throw Failure.rejectedValidData
        }
        for (label, forced, sdh) in [
            ("es.no_forzados", false, false), ("es.forzados", true, false), ("en.unforced", false, false),
            ("en.non-SDH", false, false), ("eng.sdh", false, true), ("en.hearing-impaired", false, true),
            ("en.forced.sdh", true, true),
        ] {
            let url = root.appendingPathComponent("\(title).\(label).srt")
            let track = MediaProbeService.externalTrack(url: url, movieStem: title)
            guard track.isForced == forced, track.isHearingImpaired == sdh,
                track.isDescribedAsForced == forced, track.isDescribedAsSDH == sdh
            else { throw Failure.rejectedValidData }
        }
        let languages: [(String, String?)] = [
            ("Español de España", "spa"), ("en español", "spa"), ("Castellano.SDH", "spa"),
            ("English CC", "eng"), ("Inglés.forzados", "eng"), ("[Spanish]", "spa"),
            ("fr-CA.forced", "fra"), ("en_GB SDH", "eng"), ("SDH_es", "spa"),
            ("es.English commentary", "spa"), ("Castellano (from English master)", nil),
            ("en.es", nil), ("Chino de Hong Kong", "zho"), ("Ruso", "rus"), ("Türkçe", "tur"),
            ("Polski", "pol"), ("Nederlands", "nld"), ("", nil),
        ]
        for (label, expected) in languages {
            let film = "The English Patient"
            let name = film + (label.isEmpty ? "" : "." + label) + ".srt"
            let track = MediaProbeService.externalTrack(url: root.appendingPathComponent(name), movieStem: film)
            let choices = LanguageNames.playbackPreferenceOptions.map(\.code).filter {
                SubtitleTrackSelection.preferredTrack(in: [track], language: $0) != nil
            }
            guard track.language == expected, choices == (expected.map { [$0] } ?? []), track.isSelectable
            else { throw Failure.rejectedValidData }
        }
        print("Subtitle labels: scoped VobSub pairs, explicit and negative sidecar roles: OK")
    }

    private enum Failure: Error { case acceptedInvalidData, rejectedValidData }
}
