import Foundation

enum MediaProbeService {
    static func probe(
        url: URL, ffprobeURL explicitFFprobeURL: URL? = nil,
        onStarted: (@Sendable (Process) -> Void)? = nil
    ) async throws -> MediaProbe {
        do {
            guard let ffprobeURL = explicitFFprobeURL ?? Executables.find("ffprobe") else {
                throw AirCillerError.ffprobeMissing
            }

            let arguments = [
                "-v", "error",
                "-show_entries",
                "format=format_name,duration,size,bit_rate:program=program_id:stream=index,codec_type,codec_name,profile,level,width,height,r_frame_rate,color_transfer,channels,channel_layout,sample_rate,sample_fmt,bits_per_sample,bits_per_raw_sample:stream_tags=language,title:stream_disposition=default,forced,hearing_impaired,attached_pic:stream_side_data:chapter=id,start_time,end_time:chapter_tags=title",
                "-of", "json",
                url.path,
            ]
            let response = try await readResponse(executable: ffprobeURL, arguments: arguments, onStarted: onStarted)
            let isTransportStream = response.format?.formatName == "mpegts"
            if isTransportStream, (response.programs?.count ?? 0) > 1 {
                // Selecting video and audio independently could mix two TV channels.
                throw AirCillerError.probeFailed(
                    L10n.text(
                        "Este TS contiene varios programas. Abre un archivo con un solo programa; AirCiller todavía no permite elegir entre ellos."
                    )
                )
            }
            let videoStreams = response.streams.filter { $0.codecType == "video" }
            let candidates = videoStreams.map {
                VideoStreamCandidate(
                    index: $0.index,
                    width: $0.width,
                    height: $0.height,
                    isDefault: $0.disposition?.defaultValue == 1,
                    isAttachedPicture: $0.disposition?.attachedPic == 1
                )
            }
            guard let videoIndex = VideoStreamSelection.primaryStreamIndex(in: candidates),
                let video = videoStreams.first(where: { $0.index == videoIndex })
            else {
                throw AirCillerError.noVideo
            }

            // Only hvcC identification consumes extradata. A global -show_data
            // also hex-dumps Matroska font attachments, multiplying their size
            // in the JSON response. Keep track/side-data discovery separate.
            var codecIdentifier: String?
            if video.codecName?.lowercased() == "hevc" {
                let configuration = try await readResponse(
                    executable: ffprobeURL,
                    arguments: [
                        "-v", "error", "-select_streams", String(video.index),
                        "-show_entries", "stream=index,codec_name,extradata", "-show_data", "-of", "json", url.path,
                    ], onStarted: onStarted)
                guard let selected = configuration.streams.first(where: { $0.index == video.index }) else {
                    throw AirCillerError.noVideo
                }
                codecIdentifier = hevcCodecIdentifier(from: selected)
            }

            let sideData = video.sideDataList?.first(where: {
                $0.sideDataType?.localizedCaseInsensitiveContains("DOVI") == true
            })

            let audioTracks = response.streams.compactMap { stream -> AudioTrack? in
                guard stream.codecType == "audio" else { return nil }
                return AudioTrack(
                    streamIndex: stream.index,
                    codec: stream.codecName ?? "unknown",
                    profile: stream.profile,
                    channels: stream.channels,
                    channelLayout: stream.channelLayout,
                    language: stream.tags?.language,
                    title: stream.tags?.title,
                    isDefault: stream.disposition?.defaultValue == 1,
                    sampleRate: stream.sampleRate.flatMap(Int.init),
                    bitsPerSample: stream.effectiveBitsPerSample
                )
            }

            var subtitleTracks = response.streams.compactMap { stream -> SubtitleTrack? in
                guard stream.codecType == "subtitle" else { return nil }
                return SubtitleTrack(
                    streamIndex: stream.index,
                    codec: stream.codecName ?? "unknown",
                    language: stream.tags?.language,
                    title: stream.tags?.title,
                    isDefault: stream.disposition?.defaultValue == 1,
                    isForced: stream.disposition?.forced == 1,
                    isHearingImpaired: stream.disposition?.hearingImpaired == 1,
                    externalPath: nil
                )
            }
            subtitleTracks.append(contentsOf: discoverExternalSubtitles(for: url))

            let chapters = (response.chapters ?? []).enumerated().compactMap { offset, chapter -> MediaChapter? in
                guard let start = Double(chapter.startTime), let end = Double(chapter.endTime),
                    start.isFinite, end.isFinite, start >= 0, end > start,
                    end < Double(Int.max / 1000)
                else { return nil }
                return MediaChapter(
                    id: offset,
                    start: start,
                    end: end,
                    title: chapter.tags?.title ?? L10n.format("Capítulo %lld", Int64(offset + 1))
                )
            }

            let duration = Double(response.format?.duration ?? "") ?? 0
            guard duration.isFinite, duration >= 0, duration < Double(Int.max / 1000) else {
                throw AirCillerError.probeFailed(L10n.text("El archivo contiene una duración no válida."))
            }
            if isTransportStream, duration == 0 {
                throw AirCillerError.probeFailed(
                    L10n.text(
                        "No se puede determinar la duración de este TS. Usa un archivo completo, sin cifrar y con tiempos válidos."
                    )
                )
            }
            return MediaProbe(
                duration: duration,
                fileSize: Int64(response.format?.size ?? ""),
                bitRate: Int64(response.format?.bitRate ?? ""),
                videoStreamIndex: video.index,
                videoCodec: video.codecName ?? "unknown",
                videoProfile: video.profile,
                videoLevel: video.level,
                hevcCodecIdentifier: codecIdentifier,
                width: video.width,
                height: video.height,
                frameRate: video.frameRate,
                colorTransfer: video.colorTransfer,
                isDolbyVision: sideData != nil,
                dolbyVisionProfile: sideData?.dolbyVisionProfile,
                dolbyVisionLevel: sideData?.dolbyVisionLevel,
                dolbyVisionCompatibilityID: sideData?.dolbyVisionCompatibilityID,
                audioTracks: audioTracks,
                subtitleTracks: subtitleTracks,
                chapters: chapters
            )
        }
    }

    private static func readResponse(
        executable: URL, arguments: [String], onStarted: (@Sendable (Process) -> Void)?
    ) async throws -> ProbeResponse {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let output = Pipe()
        let errors = Pipe()
        let outputBuffer = ProcessDataBuffer()
        let errorBuffer = ProcessDataBuffer(maximumBytes: 64_000)
        output.fileHandleForReading.readabilityHandler = { outputBuffer.append($0.availableData) }
        errors.fileHandleForReading.readabilityHandler = { errorBuffer.append($0.availableData) }
        process.standardOutput = output
        process.standardError = errors
        defer {
            output.fileHandleForReading.readabilityHandler = nil
            errors.fileHandleForReading.readabilityHandler = nil
            try? output.fileHandleForReading.close()
            try? errors.fileHandleForReading.close()
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
        }
        let status = try await CancellableProcess(process).run {
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            onStarted?(process)
        }
        output.fileHandleForReading.readabilityHandler = nil
        errors.fileHandleForReading.readabilityHandler = nil
        outputBuffer.append(output.fileHandleForReading.readDataToEndOfFile())
        errorBuffer.append(errors.fileHandleForReading.readDataToEndOfFile())
        try Task.checkCancellation()
        guard status == 0 else {
            let message = String(data: errorBuffer.snapshot, encoding: .utf8) ?? "ffprobe error"
            throw AirCillerError.probeFailed(message.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return try JSONDecoder().decode(ProbeResponse.self, from: outputBuffer.snapshot)
    }

    static func externalTrack(url: URL, movieStem: String? = nil) -> SubtitleTrack {
        let extensionName = url.pathExtension.lowercased()
        let codec =
            switch extensionName {
            case "sup": "hdmv_pgs_subtitle"
            case "srt": "subrip"
            case "vtt": "webvtt"
            default: extensionName
            }
        let name = url.deletingPathExtension().lastPathComponent
        let label: String
        if let movieStem, name == movieStem || name.hasPrefix(movieStem + ".") || name.hasPrefix(movieStem + " ") {
            // The title of the movie is not a language or accessibility tag.
            label = String(name.dropFirst(movieStem.count).drop(while: { $0 == "." || $0 == " " }))
        } else {
            label = name
        }
        return SubtitleTrack(
            streamIndex: extensionName == "sup" ? 0 : nil,
            codec: codec,
            language: inferredLanguage(from: label),
            title: label,
            isDefault: false,
            isForced: label.localizedCaseInsensitiveContains("forced"),
            isHearingImpaired: label.localizedCaseInsensitiveContains("sdh"),
            externalPath: url.path
        )
    }

    static func externalTracks(url: URL, movieStem: String? = nil) throws -> [SubtitleTrack] {
        if ["idx", "sub"].contains(url.pathExtension.lowercased()) {
            return try ExternalVobSub(url: url).tracks
        }
        return [externalTrack(url: url, movieStem: movieStem)]
    }

    static func discoverExternalSubtitles(for videoURL: URL) -> [SubtitleTrack] {
        let directory = videoURL.deletingLastPathComponent()
        let base = videoURL.deletingPathExtension().lastPathComponent
        guard
            let files = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        else { return [] }

        // Only discover the index; choosing either half manually resolves the pair.
        let allowed = Set(["srt", "ass", "ssa", "vtt", "sup", "idx"])
        let dotted = base + "."
        let spaced = base + " "
        var candidates: [URL] = []
        var longerTitles = Set<String>()
        for file in files {
            let name = file.lastPathComponent
            guard name.hasPrefix(dotted) || name.hasPrefix(spaced), !file.hasDirectoryPath else { continue }
            if allowed.contains(file.pathExtension.lowercased()) {
                candidates.append(file)
            } else if MediaFileTypes.accepts(file) {
                let title = file.deletingPathExtension().lastPathComponent
                if title != base { longerTitles.insert(title) }
            }
        }
        return
            candidates
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .flatMap { file -> [SubtitleTrack] in
                let stem = file.deletingPathExtension().lastPathComponent
                // "Film 2.es" belongs to "Film 2" if both films are present.
                // Check whole title boundaries, never partial matches like 2 and 20.
                if !longerTitles.isEmpty {
                    if longerTitles.contains(stem) { return [] }
                    for cut in stem.indices where stem[cut] == " " || stem[cut] == "." {
                        if longerTitles.contains(String(stem[..<cut])) { return [] }
                    }
                }
                return (try? externalTracks(url: file, movieStem: base)) ?? []
            }
    }

    private static func inferredLanguage(from name: String) -> String? {
        // Carry the same three-letter language as embedded tracks into MP4.
        // A region in a tag such as fr-CA is not a second language.
        let tags = name.split { !$0.isLetter && $0 != "-" && $0 != "_" }
        for tag in tags.reversed() {
            let parts = tag.split { $0 == "-" || $0 == "_" }
            for index in parts.indices.reversed() {
                if index > 0, parts[index].count == 2,
                    let language = LanguageNames.canonical(String(parts[index - 1]))
                {
                    return language
                }
                if let language = LanguageNames.canonical(String(parts[index])) { return language }
            }
        }
        return nil
    }

    private static func hevcCodecIdentifier(from stream: ProbeStream) -> String? {
        guard stream.codecName?.lowercased() == "hevc",
            let dump = stream.extradata
        else { return nil }
        let bytes = extradataBytes(from: dump)
        guard bytes.count >= 13, bytes[0] == 1 else { return nil }

        let profileByte = bytes[1]
        let profileSpace = Int(profileByte >> 6)
        let tier = (profileByte & 0x20) != 0 ? "H" : "L"
        let profileIDC = Int(profileByte & 0x1F)
        let spacePrefix: String
        switch profileSpace {
        case 1: spacePrefix = "A"
        case 2: spacePrefix = "B"
        case 3: spacePrefix = "C"
        default: spacePrefix = ""
        }

        let compatibility = bytes[2...5]
            .map { String(format: "%02X", $0) }
            .joined()
        let level = Int(bytes[12])
        var constraintBytes = Array(bytes[6...11])
        while constraintBytes.last == 0 { constraintBytes.removeLast() }
        let constraints =
            constraintBytes
            .map { String(format: "%02X", $0) }
            .joined(separator: ".")

        var value = "hvc1.\(spacePrefix)\(profileIDC).\(compatibility).\(tier)\(level)"
        if !constraints.isEmpty { value += ".\(constraints)" }
        return value
    }

    private static func extradataBytes(from dump: String) -> [UInt8] {
        var bytes: [UInt8] = []
        for line in dump.components(separatedBy: .newlines) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let payload =
                line[line.index(after: colon)...]
                .components(separatedBy: "  ")
                .first ?? ""
            for group in payload.split(whereSeparator: { $0.isWhitespace }) {
                let text = String(group)
                guard text.count.isMultiple(of: 2),
                    text.allSatisfy({ $0.isHexDigit })
                else { continue }
                var index = text.startIndex
                while index < text.endIndex {
                    let end = text.index(index, offsetBy: 2)
                    if let byte = UInt8(text[index..<end], radix: 16) {
                        bytes.append(byte)
                    }
                    index = end
                }
            }
        }
        return bytes
    }
}

private struct ProbeResponse: Decodable {
    let streams: [ProbeStream]
    let format: ProbeFormat?
    let chapters: [ProbeChapter]?
    let programs: [ProbeProgram]?
}

private struct ProbeProgram: Decodable {}

private struct ProbeFormat: Decodable {
    let formatName: String?
    let duration: String?
    let size: String?
    let bitRate: String?

    enum CodingKeys: String, CodingKey {
        case duration, size
        case bitRate = "bit_rate"
        case formatName = "format_name"
    }
}

private struct ProbeStream: Decodable {
    let index: Int
    let codecType: String?
    let codecName: String?
    let profile: String?
    let level: Int?
    let extradata: String?
    let width: Int?
    let height: Int?
    let frameRate: String?
    let colorTransfer: String?
    let channels: Int?
    let channelLayout: String?
    let sampleRate: String?
    let bitsPerSample: Int?
    let bitsPerRawSample: String?
    let sampleFormat: String?

    var effectiveBitsPerSample: Int? {
        if let raw = bitsPerRawSample.flatMap(Int.init), raw > 0 { return raw }
        if let bitsPerSample, bitsPerSample > 0 { return bitsPerSample }
        // This pinned decoder accepts only 16/24-bit Blu-ray PCM. It reports
        // 24 raw bits explicitly but omits precision for its signed16 output.
        // Do not infer precision from s32: that can contain 20 or 24 bits.
        if codecName == "pcm_bluray", sampleFormat == "s16" { return 16 }
        return nil
    }
    let tags: ProbeTags?
    let disposition: ProbeDisposition?
    let sideDataList: [ProbeSideData]?

    enum CodingKeys: String, CodingKey {
        case index, profile, level, extradata, width, height, channels, tags, disposition
        case codecType = "codec_type"
        case codecName = "codec_name"
        case frameRate = "r_frame_rate"
        case colorTransfer = "color_transfer"
        case channelLayout = "channel_layout"
        case sampleRate = "sample_rate"
        case bitsPerSample = "bits_per_sample"
        case bitsPerRawSample = "bits_per_raw_sample"
        case sampleFormat = "sample_fmt"
        case sideDataList = "side_data_list"
    }
}

private struct ProbeTags: Decodable {
    let language: String?
    let title: String?
}

private struct ProbeDisposition: Decodable {
    let defaultValue: Int?
    let forced: Int?
    let hearingImpaired: Int?
    let attachedPic: Int?

    enum CodingKeys: String, CodingKey {
        case defaultValue = "default"
        case forced
        case hearingImpaired = "hearing_impaired"
        case attachedPic = "attached_pic"
    }
}

private struct ProbeSideData: Decodable {
    // ffprobe emits empty side-data objects in the selective HEVC extradata query.
    let sideDataType: String?
    let dolbyVisionProfile: Int?
    let dolbyVisionLevel: Int?
    let dolbyVisionCompatibilityID: Int?

    enum CodingKeys: String, CodingKey {
        case sideDataType = "side_data_type"
        case dolbyVisionProfile = "dv_profile"
        case dolbyVisionLevel = "dv_level"
        case dolbyVisionCompatibilityID = "dv_bl_signal_compatibility_id"
    }
}

private struct ProbeChapter: Decodable {
    let id: Int64?
    let startTime: String
    let endTime: String
    let tags: ProbeTags?

    enum CodingKeys: String, CodingKey {
        case id, tags
        case startTime = "start_time"
        case endTime = "end_time"
    }
}

enum Executables {
    static func find(_ name: String) -> URL? {
        BundledEngine.ffmpegExecutable(named: name)
    }
}
