import CoreGraphics
import Foundation
import ImageIO

struct PGSSubtitleConversion: Sendable {
    let webVTT: String
    let cueCount: Int
    let averageConfidence: Float
    let usedCache: Bool
}

/// Converts PGS and VobSub bitmap subtitles to selectable WebVTT text.
///
/// FFmpeg is used only to decode the selected subtitle stream into transparent
/// PNG frames. Apple Vision then performs local OCR. The movie itself is never
/// decoded, modified, uploaded or burned into the picture.
enum PGSSubtitleConverter {
    private static let cacheVersion = 3

    static func convert(
        track: SubtitleTrack,
        videoURL: URL,
        videoDuration: Double,
        maximumRenderedFrames: Int? = nil,
        cacheDirectory explicitCacheDirectory: URL? = nil,
        progress: (@Sendable (_ completed: Int, _ total: Int) -> Void)? = nil
    ) async throws -> PGSSubtitleConversion {
        try Task.checkCancellation()
        guard videoDuration.isFinite, videoDuration > 0 else {
            throw AirCillerError.subtitlePreparationFailed("Los subtítulos no están alineados con el vídeo.")
        }
        #if AIRCILLER_PLAYBACK_CHECKS
            let trace = BitmapCancellationTrace.current
            trace?.conversionStarted()
            defer { trace?.conversionFinished() }
        #endif
        let codec = track.codec.lowercased()
        guard ["hdmv_pgs_subtitle", "dvd_subtitle"].contains(codec),
            let streamIndex = track.streamIndex
        else {
            throw AirCillerError.unsupportedSubtitle(
                "Esta conversión local solo admite pistas gráficas PGS y VobSub."
            )
        }

        let inputURL = track.externalPath.map(URL.init(fileURLWithPath:)) ?? videoURL
        var bitmapCompanion: URL?
        if track.externalPath != nil {
            if codec == "dvd_subtitle" {
                let pair = try ExternalVobSub(url: inputURL)
                guard pair.indexURL.path == inputURL.path,
                    pair.tracks.contains(where: { $0.id == track.id })
                else { throw AirCillerError.unsupportedSubtitle("La pista VobSub seleccionada ya no está disponible.") }
                bitmapCompanion = pair.bitmapURL
            } else {
                guard inputURL.pathExtension.lowercased() == "sup", streamIndex == 0 else {
                    throw AirCillerError.unsupportedSubtitle("El archivo externo debe ser un subtítulo PGS (.sup).")
                }
                let file = try FileHandle(forReadingFrom: inputURL)
                defer { try? file.close() }
                guard try file.read(upToCount: 2) == Data([0x50, 0x47]) else {
                    throw AirCillerError.unsupportedSubtitle("El archivo externo debe ser un subtítulo PGS (.sup).")
                }
            }
        }
        let cacheDirectory = explicitCacheDirectory ?? (try? AirCillerStorage.subtitleCacheDirectory())
        let cacheURL = cacheDirectory?.appendingPathComponent(
            cacheFileName(
                track: track, videoURL: videoURL, videoDuration: videoDuration, bitmapCompanion: bitmapCompanion)
        )
        let sources = [inputURL, bitmapCompanion].compactMap { $0 }
        if maximumRenderedFrames == nil, let cacheURL,
            let hit = cachedConversion(at: cacheURL, sources: sources, duration: videoDuration)
        {
            progress?(1, 1)
            return hit
        }

        let workingDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AirCiller-Bitmap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: workingDirectory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: workingDirectory) }
        #if AIRCILLER_PLAYBACK_CHECKS
            trace?.recordDirectory(workingDirectory)
        #endif

        let frameBounds = try await renderFrames(
            videoURL: inputURL,
            streamIndex: streamIndex,
            codec: codec,
            outputDirectory: workingDirectory,
            maximumFrames: maximumRenderedFrames,
            preserveTimestamps: track.externalPath != nil,
            bitmapCompanion: bitmapCompanion
        )
        try Task.checkCancellation()

        let groups = try frameGroups(
            in: workingDirectory,
            videoDuration: videoDuration,
            isTruncated: maximumRenderedFrames != nil,
            frameBounds: frameBounds
        )
        let visibleGroups = groups.filter { $0.bounds != nil }
        guard !visibleGroups.isEmpty else {
            throw AirCillerError.subtitlePreparationFailed(
                "La pista gráfica no produjo ninguna imagen de subtítulo."
            )
        }

        let recognitionLanguages = preferredRecognitionLanguages(for: track.language)
        progress?(0, visibleGroups.count)
        let cues = try await recognize(
            groups: visibleGroups,
            recognitionLanguages: recognitionLanguages,
            workerLimit: recognitionWorkerLimit,
            progress: progress
        )
        try Task.checkCancellation()

        let mergedCues = mergeAdjacentDuplicates(cues)
        guard !mergedCues.isEmpty else {
            throw AirCillerError.subtitlePreparationFailed(
                "Apple Vision no encontró texto legible en la pista gráfica elegida."
            )
        }
        let averageConfidence =
            mergedCues.reduce(Float.zero) { $0 + $1.confidence }
            / Float(mergedCues.count)
        let webVTT = makeWebVTT(
            cues: mergedCues,
            averageConfidence: averageConfidence
        )

        if maximumRenderedFrames == nil, let cacheURL {
            try Task.checkCancellation()
            // The converted text is already in memory. An unavailable cache
            // may cost another OCR pass next time, not this playback.
            try? AirCillerStorage.writeCachedSubtitle(Data(webVTT.utf8), to: cacheURL)
            try Task.checkCancellation()
        }
        return PGSSubtitleConversion(
            webVTT: webVTT,
            cueCount: mergedCues.count,
            averageConfidence: averageConfidence,
            usedCache: false
        )
    }

    struct FrameGroup: Sendable {
        let start: Double
        let end: Double
        let imageURL: URL
        let bounds: CGRect?
    }

    private struct SubtitleLayout: Sendable {
        let canvasWidth: Int
        let canvasHeight: Int
        let bounds: CGRect
    }

    private struct RenderedSubtitle {
        let image: CGImage
        let layout: SubtitleLayout
    }

    private struct RecognizedCue: Sendable {
        let start: Double
        var end: Double
        let settings: String
        let text: String
        let confidence: Float
    }

    private struct CacheMetadata {
        let cueCount: Int
        let averageConfidence: Float
    }

    private static func renderFrames(
        videoURL: URL,
        streamIndex: Int,
        codec: String,
        outputDirectory: URL,
        maximumFrames: Int?,
        preserveTimestamps: Bool = false,
        bitmapCompanion: URL? = nil
    ) async throws -> [Int64: CGRect] {
        guard let ffmpegURL = Executables.find("ffmpeg") else {
            throw AirCillerError.ffmpegMissing
        }
        let outputPattern = outputDirectory.appendingPathComponent("frame-%016d.png").path

        let process = Process()
        process.executableURL = ffmpegURL
        var arguments = ["-hide_banner", "-nostdin", "-loglevel", "info"]
        var timelineFilter = ""
        if preserveTimestamps {
            // Raw PGS timestamps belong to the movie timeline. Do not shift
            // a delayed first caption to zero or apply the movie's TS origin.
            arguments += ["-copyts"]
        } else if let origin = try await transportTimeOrigin(videoURL: videoURL) {
            // Keep the subtitle's absolute clock until the filter. FFmpeg's
            // automatic TS offset can otherwise move the first bitmap to zero.
            arguments += ["-copyts"]
            let seconds = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), origin)
            timelineFilter = "setpts='max(0,PTS-(\(seconds))/TB)',"
        }
        if codec == "hdmv_pgs_subtitle" {
            let canvasSize = try await detectedCanvasSize(
                ffmpegURL: ffmpegURL,
                videoURL: videoURL,
                streamIndex: streamIndex
            )
            arguments += ["-canvas_size", "\(canvasSize.width)x\(canvasSize.height)"]
        }
        if let bitmapCompanion {
            // Explicit companion avoids the demuxer's case-sensitive extension guess.
            arguments += ["-f", "vobsub", "-sub_name", bitmapCompanion.path]
        }
        arguments += [
            "-i", videoURL.path,
            "-filter_complex",
            "[0:\(streamIndex)]\(timelineFilter)split=2[bitmap][bounds];[bounds]alphaextract,bbox=min_val=1,nullsink",
            "-map", "[bitmap]",
        ]
        if let maximumFrames, maximumFrames > 0 {
            arguments += ["-frames:v", String(maximumFrames)]
        }
        arguments += [
            "-c:v", "png",
            // Sparse transparent subtitle canvases do not benefit from Paeth
            // prediction. Keep lossless compression and identical decoded pixels.
            "-compression_level", "6", "-pred", "none",
            "-fps_mode", "passthrough",
            "-frame_pts", "1",
            "-y", outputPattern,
        ]
        process.arguments = arguments

        let errors = Pipe()
        let errorBuffer = ProcessDataBuffer(maximumBytes: 16_000_000)
        errors.fileHandleForReading.readabilityHandler = { handle in
            errorBuffer.append(handle.availableData)
        }
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        defer {
            errors.fileHandleForReading.readabilityHandler = nil
            try? errors.fileHandleForReading.close()
            try? errors.fileHandleForWriting.close()
        }
        let status = try await CancellableProcess(process).run {
            try? errors.fileHandleForWriting.close()
            #if AIRCILLER_PLAYBACK_CHECKS
                BitmapCancellationTrace.current?.recordProcess(process)
            #endif
        }
        errors.fileHandleForReading.readabilityHandler = nil
        errorBuffer.append(errors.fileHandleForReading.readDataToEndOfFile())

        guard status == 0 else {
            let message =
                String(data: errorBuffer.snapshot, encoding: .utf8)
                ?? "FFmpeg no pudo decodificar la pista gráfica."
            throw AirCillerError.subtitlePreparationFailed(
                message.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return parsedFrameBounds(from: errorBuffer.snapshot)
    }

    private static func transportTimeOrigin(videoURL: URL) async throws -> Double? {
        guard let ffprobeURL = Executables.find("ffprobe") else {
            throw AirCillerError.ffprobeMissing
        }
        let process = Process()
        process.executableURL = ffprobeURL
        process.arguments = [
            "-v", "error", "-select_streams", "v:0",
            "-show_entries", "format=format_name:stream=start_time",
            "-of", "json", videoURL.path,
        ]
        let output = Pipe()
        let buffer = ProcessDataBuffer(maximumBytes: 64_000)
        output.fileHandleForReading.readabilityHandler = { buffer.append($0.availableData) }
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        defer {
            output.fileHandleForReading.readabilityHandler = nil
            try? output.fileHandleForReading.close()
            try? output.fileHandleForWriting.close()
        }
        let status = try await CancellableProcess(process).run {
            try? output.fileHandleForWriting.close()
        }
        output.fileHandleForReading.readabilityHandler = nil
        buffer.append(output.fileHandleForReading.readDataToEndOfFile())
        guard status == 0 else {
            throw AirCillerError.subtitlePreparationFailed(
                "No se pudo determinar el inicio del vídeo para sincronizar los subtítulos.")
        }
        return try transportTimeOrigin(from: buffer.snapshot)
    }

    static func transportTimeOrigin(from data: Data) throws -> Double? {
        struct Timeline: Decodable {
            struct Format: Decodable { let formatName: String }
            struct Stream: Decodable { let startTime: String? }
            let format: Format
            let streams: [Stream]
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let timeline = try decoder.decode(Timeline.self, from: data)
        guard timeline.format.formatName == "mpegts" else { return nil }
        guard let text = timeline.streams.first?.startTime,
            let seconds = Double(text), seconds.isFinite
        else {
            throw AirCillerError.subtitlePreparationFailed(
                "No se pudo determinar el inicio del vídeo para sincronizar los subtítulos.")
        }
        return seconds
    }

    private static func detectedCanvasSize(
        ffmpegURL: URL,
        videoURL: URL,
        streamIndex: Int
    ) async throws -> (width: Int, height: Int) {
        let process = Process()
        process.executableURL = ffmpegURL
        process.arguments = [
            "-hide_banner", "-nostdin", "-loglevel", "warning",
            "-i", videoURL.path,
            "-filter_complex", "[0:\(streamIndex)]null[pgs]",
            "-map", "[pgs]",
            "-frames:v", "2",
            "-f", "null", "-",
        ]
        let errors = Pipe()
        let errorBuffer = ProcessDataBuffer(maximumBytes: 256_000)
        errors.fileHandleForReading.readabilityHandler = { handle in
            errorBuffer.append(handle.availableData)
        }
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        _ = try await CancellableProcess(process).run {
            try? errors.fileHandleForWriting.close()
        }
        errors.fileHandleForReading.readabilityHandler = nil
        errorBuffer.append(errors.fileHandleForReading.readDataToEndOfFile())
        if let text = String(data: errorBuffer.snapshot, encoding: .utf8),
            let expression = try? NSRegularExpression(
                pattern: #"incoming frame - w:\s*([0-9]+) h:\s*([0-9]+)"#
            ),
            let match = expression.matches(
                in: text,
                range: NSRange(text.startIndex..., in: text)
            ).last,
            let widthRange = Range(match.range(at: 1), in: text),
            let heightRange = Range(match.range(at: 2), in: text),
            let width = Int(text[widthRange]),
            let height = Int(text[heightRange]),
            width > 0, height > 0
        {
            return (width, height)
        }
        // The subtitle canvas can differ from the video, for example a 1080p
        // bitmap track carried alongside a 720p encode. Keep its declared size.
        if let subtitleSize = try? await detectedStreamSize(videoURL: videoURL, streamSpecifier: String(streamIndex)) {
            return subtitleSize
        }
        try Task.checkCancellation()
        return try await detectedStreamSize(videoURL: videoURL, streamSpecifier: "v:0")
    }

    private static func detectedStreamSize(videoURL: URL, streamSpecifier: String) async throws -> (
        width: Int, height: Int
    ) {
        guard let ffprobeURL = Executables.find("ffprobe") else {
            throw AirCillerError.ffprobeMissing
        }
        let process = Process()
        process.executableURL = ffprobeURL
        process.arguments = [
            "-v", "error",
            "-select_streams", streamSpecifier,
            "-show_entries", "stream=width,height",
            "-of", "json",
            videoURL.path,
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        defer {
            try? output.fileHandleForReading.close()
            try? output.fileHandleForWriting.close()
        }
        let status = try await CancellableProcess(process).run {
            try? output.fileHandleForWriting.close()
        }
        struct StreamSize: Decodable {
            struct Stream: Decodable {
                let width: Int?
                let height: Int?
            }
            let streams: [Stream]
        }
        // TS also reports nested program streams. Read the root stream once.
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let size = try? JSONDecoder().decode(StreamSize.self, from: data).streams.first
        guard status == 0,
            let width = size?.width, let height = size?.height,
            width > 0, height > 0
        else {
            throw AirCillerError.subtitlePreparationFailed(
                "FFmpeg no pudo determinar el lienzo de la pista gráfica."
            )
        }
        return (width, height)
    }

    static func frameGroups(
        in directory: URL,
        videoDuration: Double,
        isTruncated: Bool,
        frameBounds: [Int64: CGRect]
    ) throws -> [FrameGroup] {
        let files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        let timedFiles = files.compactMap { url -> (url: URL, time: Double)? in
            guard url.pathExtension.lowercased() == "png",
                let time = frameTime(from: url)
            else { return nil }
            return (url, time)
        }.sorted { $0.time < $1.time }
        guard let first = timedFiles.first else { return [] }

        var groups: [FrameGroup] = []
        var currentURL = first.url
        var currentData = try Data(contentsOf: first.url, options: .mappedIfSafe)
        var currentStart = first.time

        for frame in timedFiles.dropFirst() {
            try Task.checkCancellation()
            let data = try Data(contentsOf: frame.url, options: .mappedIfSafe)
            guard data != currentData else { continue }
            if frame.time > currentStart {
                groups.append(
                    FrameGroup(
                        start: currentStart,
                        end: frame.time,
                        imageURL: currentURL,
                        bounds: frameBounds[frameTimestamp(currentStart)]
                    )
                )
            }
            currentURL = frame.url
            currentData = data
            currentStart = frame.time
        }

        let fallbackEnd = isTruncated ? currentStart + 5 : videoDuration
        groups.append(
            FrameGroup(
                start: currentStart,
                end: fallbackEnd,
                imageURL: currentURL,
                bounds: frameBounds[frameTimestamp(currentStart)]
            )
        )
        // A clear can arrive after the movie ends, or the last bitmap can have
        // no clear at all. Neither case may extend the prepared movie timeline.
        // Frame-limited diagnostic extraction retains its explicit five-second tail.
        guard !isTruncated else { return groups }
        return groups.compactMap { group in
            let end = min(group.end, videoDuration)
            guard end > group.start else { return nil }
            return FrameGroup(start: group.start, end: end, imageURL: group.imageURL, bounds: group.bounds)
        }
    }

    /// The automatically inserted subtitle-to-video bridge uses AV_TIME_BASE,
    /// hence `-frame_pts 1` writes microseconds into each filename.
    private static func frameTime(from url: URL) -> Double? {
        let stem = url.deletingPathExtension().lastPathComponent
        guard let value = stem.split(separator: "-").last.flatMap({ Int64($0) }) else { return nil }
        return Double(value) / 1_000_000
    }

    private static func frameTimestamp(_ seconds: Double) -> Int64 {
        Int64((seconds * 1_000_000).rounded())
    }

    private static func parsedFrameBounds(from data: Data) -> [Int64: CGRect] {
        guard let text = String(data: data, encoding: .utf8),
            let expression = try? NSRegularExpression(
                pattern: #"pts:(-?[0-9]+).*?x1:([0-9]+) x2:([0-9]+) y1:([0-9]+) y2:([0-9]+)"#
            )
        else { return [:] }
        let range = NSRange(text.startIndex..., in: text)
        var values: [Int64: CGRect] = [:]
        for match in expression.matches(in: text, range: range) where match.numberOfRanges == 6 {
            let captures = (1..<6).compactMap { index -> Int64? in
                guard let range = Range(match.range(at: index), in: text) else { return nil }
                return Int64(text[range])
            }
            guard captures.count == 5 else { continue }
            let x1 = captures[1]
            let x2 = captures[2]
            let y1 = captures[3]
            let y2 = captures[4]
            values[captures[0]] = CGRect(
                x: Int(x1),
                y: Int(y1),
                width: Int(x2 - x1 + 1),
                height: Int(y2 - y1 + 1)
            )
        }
        return values
    }

    private static var recognitionWorkerLimit: Int {
        let host = ProcessInfo.processInfo
        // Full PGS and VobSub tracks benefit from eight requests with modern
        // Vision. Keep the original bound for older systems and smaller Macs.
        if #available(macOS 15.0, *),
            host.activeProcessorCount >= 8, host.physicalMemory >= 16 * 1024 * 1024 * 1024
        {
            return 8
        }
        return 4
    }

    private static func recognize(
        groups: [FrameGroup],
        recognitionLanguages: [String],
        workerLimit: Int,
        progress: (@Sendable (_ completed: Int, _ total: Int) -> Void)?
    ) async throws -> [RecognizedCue] {
        let concurrency = min(workerLimit, groups.count)
        return try await withThrowingTaskGroup(of: IndexedCue.self) { taskGroup in
            var nextIndex = 0
            for _ in 0..<concurrency {
                let index = nextIndex
                let frame = groups[index]
                taskGroup.addTask {
                    IndexedCue(
                        index: index,
                        cue: try await recognize(
                            group: frame,
                            recognitionLanguages: recognitionLanguages
                        )
                    )
                }
                nextIndex += 1
            }

            var completed = 0
            var recognized: [IndexedCue] = []
            recognized.reserveCapacity(groups.count)
            while let result = try await taskGroup.next() {
                try Task.checkCancellation()
                #if AIRCILLER_PLAYBACK_CHECKS
                    if result.cue != nil { BitmapCancellationTrace.current?.recognizedCue() }
                #endif
                recognized.append(result)
                completed += 1
                progress?(completed, groups.count)
                if nextIndex < groups.count {
                    let index = nextIndex
                    let frame = groups[index]
                    taskGroup.addTask {
                        IndexedCue(
                            index: index,
                            cue: try await recognize(
                                group: frame,
                                recognitionLanguages: recognitionLanguages
                            )
                        )
                    }
                    nextIndex += 1
                }
            }
            return
                recognized
                .sorted { $0.index < $1.index }
                .compactMap(\.cue)
        }
    }

    private static func recognize(
        group: FrameGroup,
        recognitionLanguages: [String]
    ) async throws -> RecognizedCue? {
        try Task.checkCancellation()
        guard let bounds = group.bounds,
            let rendered = try renderedSubtitle(at: group.imageURL, bounds: bounds)
        else {
            return nil
        }
        #if AIRCILLER_PLAYBACK_CHECKS
            let trace = BitmapCancellationTrace.current
            trace?.recognitionStarted()
            defer { trace?.recognitionFinished() }
        #endif
        let result = try await SubtitleOCRService.recognize(
            in: rendered.image,
            preferredLanguages: recognitionLanguages
        )
        try Task.checkCancellation()
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, group.end > group.start else { return nil }
        return RecognizedCue(
            start: group.start,
            end: group.end,
            settings: cueSettings(for: rendered.layout),
            text: escapedWebVTTText(text),
            confidence: result.confidence
        )
    }

    private struct IndexedCue: Sendable {
        let index: Int
        let cue: RecognizedCue?
    }

    private static func renderedSubtitle(
        at url: URL,
        bounds: CGRect
    ) throws -> RenderedSubtitle? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw AirCillerError.subtitlePreparationFailed(
                "No se pudo abrir una imagen temporal de la pista gráfica."
            )
        }
        let padding = max(12, Int((Double(image.height) * 0.018).rounded()))
        let crop = bounds.insetBy(dx: -CGFloat(padding), dy: -CGFloat(padding))
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            .integral
        guard let cropped = image.cropping(to: crop) else {
            throw AirCillerError.subtitlePreparationFailed(
                "No se pudo recortar una imagen temporal de la pista gráfica."
            )
        }
        return RenderedSubtitle(
            image: cropped,
            layout: SubtitleLayout(
                canvasWidth: image.width,
                canvasHeight: image.height,
                bounds: bounds
            )
        )
    }

    private static func cueSettings(for layout: SubtitleLayout) -> String {
        let width = max(1, Double(layout.canvasWidth))
        let height = max(1, Double(layout.canvasHeight))
        let position = clamp(Double(layout.bounds.midX) / width * 100)
        // The decoded PNG rows and WebVTT percentage lines both run from the
        // top of the composition. Keeping that coordinate preserves captions
        // authored near the top or bottom of the Blu-ray frame.
        let line = clamp(Double(layout.bounds.midY) / height * 100)
        let textWidth = Double(layout.bounds.width) / width * 100
        let size = min(96, max(30, textWidth + 12))
        return
            "line:\(percentage(line))%,center position:\(percentage(position))%,center align:center size:\(percentage(size))%"
    }

    private static func mergeAdjacentDuplicates(_ cues: [RecognizedCue]) -> [RecognizedCue] {
        var merged: [RecognizedCue] = []
        for cue in cues.sorted(by: { $0.start < $1.start }) {
            if var previous = merged.last,
                previous.text == cue.text,
                previous.settings == cue.settings,
                cue.start <= previous.end + 0.15
            {
                previous.end = max(previous.end, cue.end)
                merged[merged.count - 1] = previous
            } else {
                merged.append(cue)
            }
        }
        return merged
    }

    private static func makeWebVTT(
        cues: [RecognizedCue],
        averageConfidence: Float
    ) -> String {
        var blocks = [
            "WEBVTT",
            "NOTE AirCiller Bitmap OCR v\(cacheVersion); cues=\(cues.count); confidence=\(String(format: "%.4f", averageConfidence))",
        ]
        blocks += cues.map { cue in
            "\(timestamp(cue.start)) --> \(timestamp(cue.end)) \(cue.settings)\n\(cue.text)"
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    private static func cachedConversion(at url: URL, sources: [URL], duration: Double) -> PGSSubtitleConversion? {
        AirCillerStorage.cachedSubtitle(at: url, sources: sources) { cached in
            guard cached.hasPrefix("WEBVTT\n"), let metadata = cacheMetadata(in: cached),
                SubtitleService.hasCompleteBitmapCues(cached, expected: metadata.cueCount, duration: duration)
            else { return nil }
            return PGSSubtitleConversion(
                webVTT: cached, cueCount: metadata.cueCount,
                averageConfidence: metadata.averageConfidence, usedCache: true)
        }
    }

    private static func cacheMetadata(in webVTT: String) -> CacheMetadata? {
        let supportedPrefixes = [
            "NOTE AirCiller Bitmap OCR v\(cacheVersion);",
            "NOTE AirCiller PGS OCR v\(cacheVersion);",
        ]
        guard
            let note = webVTT.split(separator: "\n", maxSplits: 2).dropFirst().first,
            supportedPrefixes.contains(where: note.hasPrefix)
        else { return nil }
        let fields = note.split(separator: ";").reduce(into: [String: String]()) { result, field in
            let pair = field.split(separator: "=", maxSplits: 1).map(String.init)
            if pair.count == 2 {
                result[pair[0].trimmingCharacters(in: .whitespaces)] = pair[1]
            }
        }
        guard let cueText = fields["cues"], let cueCount = Int(cueText),
            let confidenceText = fields["confidence"],
            let averageConfidence = Float(confidenceText), (0...1).contains(averageConfidence)
        else { return nil }
        return CacheMetadata(cueCount: cueCount, averageConfidence: averageConfidence)
    }

    static func cacheFileName(
        track: SubtitleTrack, videoURL: URL, videoDuration: Double, bitmapCompanion: URL? = nil
    ) -> String {
        let inputURL = track.externalPath.map(URL.init(fileURLWithPath:)) ?? videoURL
        let attributes = try? FileManager.default.attributesOfItem(atPath: inputURL.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        var identityParts = [
            "v\(cacheVersion)",
            inputURL.standardizedFileURL.path,
            String(size),
            String(format: "%.3f", modified),
            String(track.streamIndex ?? -1),
            track.codec.lowercased(),
            track.language ?? "und",
            // Both embedded and external final cues depend on the supplied
            // duration, which can differ between container and prepared timelines.
            String(videoDuration),
        ]
        if track.externalPath != nil {
            // The final bitmap can remain visible until the movie ends.
            // Reusing a sidecar with a different duration must not reuse that end.
            identityParts += ["external-pgs-v1", String(videoDuration)]
            if track.codec.lowercased() == "dvd_subtitle",
                let bitmap = bitmapCompanion ?? (try? ExternalVobSub(url: inputURL).bitmapURL)
            {
                let bitmapAttributes = try? FileManager.default.attributesOfItem(atPath: bitmap.path)
                identityParts += [
                    "external-vobsub-v1", bitmap.path,
                    String((bitmapAttributes?[.size] as? NSNumber)?.int64Value ?? 0),
                    String((bitmapAttributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0),
                ]
            }
        }
        let identity = identityParts.joined(separator: "|")
        return String(format: "%016llx.vtt", fnv1a64(identity))
    }

    private static func fnv1a64(_ value: String) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }

    private static func preferredRecognitionLanguages(for language: String?) -> [String] {
        guard let language else { return [] }
        switch language.lowercased().split(separator: "-").first.map(String.init) {
        case "eng", "en": return ["en-US"]
        case "spa", "es": return ["es-ES"]
        case "cat", "ca": return ["ca-ES"]
        case "fra", "fre", "fr": return ["fr-FR"]
        case "deu", "ger", "de": return ["de-DE"]
        case "ita", "it": return ["it-IT"]
        case "por", "pt": return ["pt-PT"]
        case "jpn", "ja": return ["ja-JP"]
        case "kor", "ko": return ["ko-KR"]
        case "zho", "chi", "zh": return ["zh-Hans"]
        default: return []
        }
    }

    private static func escapedWebVTTText(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func timestamp(_ seconds: Double) -> String {
        let milliseconds = Int((max(0, seconds) * 1000).rounded())
        return String(
            format: "%02d:%02d:%02d.%03d",
            milliseconds / 3_600_000,
            (milliseconds % 3_600_000) / 60_000,
            (milliseconds % 60_000) / 1000,
            milliseconds % 1000
        )
    }

    private static func percentage(_ value: Double) -> String {
        let rounded = (value * 1000).rounded() / 1000
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(rounded)
    }

    private static func clamp(_ value: Double) -> Double {
        min(98, max(2, value))
    }
}
