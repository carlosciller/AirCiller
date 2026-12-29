import Foundation

struct StreamDemandProfile: Sendable, Equatable {
    let averageBitsPerSecond: Double
    let peakBitsPerSecond: Double?
    let peakTime: Double?
    let windowDuration: Double
    let isMeasured: Bool

    /// Direct MP4 can use a measured source ratio to estimate the output
    /// peak. Only an observed time window locates a peak in this profile.
    var measuredPeakStart: Double? {
        guard isMeasured, let peakTime, peakTime.isFinite, peakTime >= 0,
            let peakBitsPerSecond, peakBitsPerSecond.isFinite, peakBitsPerSecond > 0
        else { return nil }
        return peakTime
    }

    var safeTargetBitsPerSecond: Double? {
        peakBitsPerSecond.map { $0 * 1.5 }
    }

    var variabilityRatio: Double? {
        guard let peakBitsPerSecond, averageBitsPerSecond > 0 else { return nil }
        return peakBitsPerSecond / averageBitsPerSecond
    }
}

struct MediaDemandAnalysis: Sendable {
    let duration: Double
    let windowDuration: Double
    let bytesByStreamAndWindow: [Int: [Int: Int64]]
    let totalBytesByStream: [Int: Int64]

    func profile(
        videoStreamIndex: Int,
        audioStreamIndex: Int?,
        fixedAudioBitsPerSecond: Double? = nil
    ) -> StreamDemandProfile? {
        var streamIndices = [videoStreamIndex]
        if let audioStreamIndex { streamIndices.append(audioStreamIndex) }

        let totalBytes = streamIndices.reduce(0.0) {
            $0 + Double(totalBytesByStream[$1] ?? 0)
        }
        guard duration.isFinite, duration > 0, windowDuration.isFinite, windowDuration > 0,
            totalBytes > 0
        else { return nil }

        // A damaged timestamp must not turn a sparse packet map into billions
        // of empty iterations on the main actor.
        let windows = Set(streamIndices.flatMap { Array(bytesByStreamAndWindow[$0]?.keys ?? [:].keys) })
        var peak = 0.0
        var peakTime = 0.0
        for window in windows.sorted() where window >= 0 {
            let bytes = streamIndices.reduce(0.0) {
                $0 + Double(bytesByStreamAndWindow[$1]?[window] ?? 0)
            }
            let start = Double(window) * windowDuration
            guard start < duration else { continue }
            let measuredDuration = min(windowDuration, max(0.001, duration - start))
            let rate = Double(bytes) * 8 / measuredDuration
            if rate > peak {
                peak = rate
                peakTime = start
            }
        }

        let fixedAudio = max(0, fixedAudioBitsPerSecond ?? 0)
        return StreamDemandProfile(
            averageBitsPerSecond: Double(totalBytes) * 8 / duration + fixedAudio,
            peakBitsPerSecond: peak > 0 ? peak + fixedAudio : nil,
            peakTime: peak > 0 ? peakTime : nil,
            windowDuration: windowDuration,
            isMeasured: peak > 0
        )
    }
}

enum StreamDemandAnalyzer {
    static let windowDuration = 6.0

    static func analyze(
        url: URL, duration: Double, packetTimeOrigin: Double = 0, ffprobeURL: URL? = nil,
        onStarted: (@Sendable (Process) -> Void)? = nil
    ) async throws -> MediaDemandAnalysis {
        do {
            guard let ffprobeURL = ffprobeURL ?? Executables.find("ffprobe") else {
                throw AirCillerError.ffprobeMissing
            }

            let process = Process()
            process.executableURL = ffprobeURL
            process.arguments = [
                "-v", "error",
                "-show_packets",
                "-show_entries", "packet=stream_index,pts_time,dts_time,size",
                "-of", "csv=p=0",
                url.path,
            ]

            let output = Pipe()
            let errors = Pipe()
            let packetAccumulator = PacketDemandAccumulator(
                duration: duration,
                windowDuration: windowDuration, packetTimeOrigin: packetTimeOrigin
            )
            let errorBuffer = ProcessDataBuffer(maximumBytes: 64_000)
            output.fileHandleForReading.readabilityHandler = { handle in
                packetAccumulator.append(handle.availableData)
            }
            errors.fileHandleForReading.readabilityHandler = { handle in
                errorBuffer.append(handle.availableData)
            }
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
            packetAccumulator.append(output.fileHandleForReading.readDataToEndOfFile())
            errorBuffer.append(errors.fileHandleForReading.readDataToEndOfFile())
            try Task.checkCancellation()

            guard status == 0 else {
                let message = String(data: errorBuffer.snapshot, encoding: .utf8) ?? "ffprobe error"
                throw AirCillerError.probeFailed(
                    message.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }

            return packetAccumulator.snapshot
        }
    }

    static func packagedHLSProfile(
        outputDirectory: URL,
        hasSeparateAudio: Bool
    ) throws -> StreamDemandProfile {
        let videoSegments = try SubtitleService.parseVODPlaylist(
            at: outputDirectory.appendingPathComponent("video.m3u8")
        )
        let audioSegments =
            hasSeparateAudio
            ? try SubtitleService.parseVODPlaylist(
                at: outputDirectory.appendingPathComponent("audio.m3u8")
            )
            : []
        guard !videoSegments.isEmpty else {
            throw AirCillerError.invalidVODPackage("No hay segmentos para medir el caudal del stream.")
        }
        let hasAdjustedTimeline = try HLSAudioTimelineInfo.load(directory: outputDirectory) != nil
        if hasSeparateAudio || hasAdjustedTimeline {
            return try combinedHLSProfile(
                segments: videoSegments + audioSegments,
                duration: videoSegments.reduce(0) { $0 + $1.duration },
                directory: outputDirectory)
        }

        var totalBytes = 0.0
        var totalDuration = 0.0
        var peak = 0.0
        var peakTime = 0.0
        for (index, video) in videoSegments.enumerated() {
            let videoBytes = video.isGap ? 0 : try fileSize(outputDirectory.appendingPathComponent(video.fileName))
            let audioBytes =
                index < audioSegments.count && !audioSegments[index].isGap
                ? try fileSize(outputDirectory.appendingPathComponent(audioSegments[index].fileName))
                : 0
            let bytes = videoBytes + audioBytes
            totalBytes += bytes
            totalDuration += video.duration
            let rate = bytes * 8 / max(video.duration, 0.001)
            if rate > peak {
                peak = rate
                peakTime = video.startTime
            }
        }

        return StreamDemandProfile(
            averageBitsPerSecond: totalBytes * 8 / max(totalDuration, 0.001),
            peakBitsPerSecond: peak,
            peakTime: peakTime,
            windowDuration: windowDuration,
            isMeasured: true
        )
    }

    /// Video keyframes and audio frames define independent segment boundaries,
    /// even with zero adjustment. Measure their combined demand on the shared
    /// presentation clock so every audio segment contributes to totals and peaks.
    private static func combinedHLSProfile(
        segments: [HLSSegment], duration: Double, directory: URL
    ) throws -> StreamDemandProfile {
        var events: [(time: Double, delta: Double)] = []
        var totalBytes = 0.0
        for segment in segments where !segment.isGap {
            let bytes = try fileSize(directory.appendingPathComponent(segment.fileName))
            let rate = bytes / segment.duration
            totalBytes += bytes
            events.append((segment.startTime, rate))
            events.append((segment.startTime + segment.duration, -rate))
        }
        events.sort { $0.time < $1.time }
        var times = [0.0]
        var cumulative = [0.0]
        var rates = [0.0]
        var rate = 0.0
        for event in events {
            let previous = times.last!
            let bytes = cumulative.last! + rate * (event.time - previous)
            if event.time == previous {
                rate += event.delta
                rates[rates.count - 1] = rate
            } else {
                times.append(event.time)
                cumulative.append(bytes)
                rate += event.delta
                rates.append(rate)
            }
        }
        func bytesThrough(_ time: Double) -> Double {
            let time = min(max(time, 0), duration)
            var low = 0
            var high = times.count
            while low + 1 < high {
                let middle = (low + high) / 2
                if times[middle] <= time { low = middle } else { high = middle }
            }
            return cumulative[low] + rates[low] * (time - times[low])
        }
        let window = min(windowDuration, duration)
        var peak = 0.0
        var peakTime = 0.0
        for boundary in times {
            for candidate in [boundary, boundary - window] {
                let start = min(max(candidate, 0), max(0, duration - window))
                let bits = max(0, bytesThrough(start + window) - bytesThrough(start)) * 8 / window
                if bits > peak {
                    peak = bits
                    peakTime = start
                }
            }
        }
        return StreamDemandProfile(
            averageBitsPerSecond: totalBytes * 8 / duration,
            peakBitsPerSecond: peak, peakTime: peakTime,
            windowDuration: window, isMeasured: true)
    }

    static func directFileProfile(
        fileURL: URL,
        duration: Double,
        peakRatio: Double?
    ) throws -> StreamDemandProfile {
        let bytes = try fileSize(fileURL)
        let average = bytes * 8 / max(duration, 0.001)
        let ratio = min(max(peakRatio ?? 1.5, 1), 3)
        return StreamDemandProfile(
            averageBitsPerSecond: average,
            peakBitsPerSecond: average * ratio,
            peakTime: nil,
            windowDuration: windowDuration,
            isMeasured: peakRatio != nil
        )
    }

    static func estimatedProfile(probe: MediaProbe) -> StreamDemandProfile? {
        let average: Double?
        if let bitRate = probe.bitRate, bitRate > 0 {
            average = Double(bitRate)
        } else if let fileSize = probe.fileSize, fileSize > 0, probe.duration > 0 {
            average = Double(fileSize) * 8 / probe.duration
        } else {
            average = nil
        }
        guard let average else { return nil }
        return StreamDemandProfile(
            averageBitsPerSecond: average,
            peakBitsPerSecond: nil,
            peakTime: nil,
            windowDuration: windowDuration,
            isMeasured: false
        )
    }

    private static func fileSize(_ url: URL) throws -> Double {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        guard let size = values.fileSize else {
            throw AirCillerError.invalidVODPackage(
                L10n.format("No se pudo medir %@.", url.lastPathComponent))
        }
        return Double(size)
    }
}

final class PacketDemandAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private let duration: Double
    private let windowDuration: Double
    private let packetTimeOrigin: Double
    private var pending = [UInt8]()
    private var bytesByStreamAndWindow: [Int: [Int: Int64]] = [:]
    private var totalBytesByStream: [Int: Int64] = [:]

    init(duration: Double, windowDuration: Double, packetTimeOrigin: Double = 0) {
        self.duration = duration
        self.windowDuration = windowDuration
        self.packetTimeOrigin = packetTimeOrigin
    }

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        // A pipe read can split any field. Inspect only the new bytes for
        // line breaks and retain the incomplete row for the next read.
        let offset = pending.count
        pending.append(contentsOf: data)
        var start = 0
        for end in offset..<pending.count where pending[end] == UInt8(ascii: "\n") {
            process(pending[start..<end])
            start = end + 1
        }
        if start > 0 { pending.removeFirst(start) }
        lock.unlock()
    }

    var snapshot: MediaDemandAnalysis {
        lock.lock()
        if !pending.isEmpty {
            process(pending[...])
            pending.removeAll()
        }
        let analysis = MediaDemandAnalysis(
            duration: duration,
            windowDuration: windowDuration,
            bytesByStreamAndWindow: bytesByStreamAndWindow,
            totalBytesByStream: totalBytesByStream
        )
        lock.unlock()
        return analysis
    }

    private func process(_ line: ArraySlice<UInt8>) {
        // ffprobe can append side data after size. Decode only the numeric fields.
        let columns = line.split(separator: UInt8(ascii: ","), maxSplits: 4, omittingEmptySubsequences: false)
        guard columns.count >= 4 else { return }
        func field(_ index: Int) -> String { String(decoding: columns[index], as: UTF8.self) }
        guard let streamIndex = Int(field(0)), let size = Int64(field(3)) else { return }
        guard let time = Double(field(1)) ?? Double(field(2)), time.isFinite,
            size >= 0, streamIndex >= 0
        else { return }
        // ffprobe prints seconds to six decimal places. Subtract the same
        // container origin for every track and preserve exact window edges.
        let presentationTime =
            packetTimeOrigin == 0 ? time : ((time - packetTimeOrigin) * 1_000_000).rounded() / 1_000_000
        guard presentationTime >= 0,
            let window = Int(exactly: floor(presentationTime / windowDuration))
        else { return }
        let (windowBytes, windowOverflow) = (bytesByStreamAndWindow[streamIndex]?[window] ?? 0)
            .addingReportingOverflow(size)
        let (totalBytes, totalOverflow) = (totalBytesByStream[streamIndex] ?? 0).addingReportingOverflow(size)
        guard !windowOverflow, !totalOverflow else { return }
        bytesByStreamAndWindow[streamIndex, default: [:]][window] = windowBytes
        totalBytesByStream[streamIndex] = totalBytes
    }
}

enum StreamHealthLevel: Sendable, Equatable {
    case pending
    case excellent
    case good
    case tight
    case insufficient
    case error
}

enum StreamHealth {
    static func level(
        capacity: Double?,
        demand: StreamDemandProfile?,
        unexpectedErrors: Int = 0
    ) -> StreamHealthLevel {
        if unexpectedErrors > 0 { return .error }
        guard let capacity, let peak = demand?.peakBitsPerSecond, peak > 0 else {
            return .pending
        }
        let ratio = capacity / peak
        if ratio < 1 { return .insufficient }
        if ratio < 1.25 { return .tight }
        if ratio < 1.5 { return .good }
        if ratio < 2 { return .good }
        return .excellent
    }

    static func label(capacity: Double?, demand: StreamDemandProfile?) -> String {
        guard let capacity, let peak = demand?.peakBitsPerSecond, peak > 0 else {
            return "Se medirá al reproducir"
        }
        let ratio = capacity / peak
        if ratio < 1 { return "Insuficiente" }
        if ratio < 1.25 { return "Muy justo" }
        if ratio < 1.5 { return "Suficiente" }
        if ratio < 2 { return "Holgado" }
        return "Excelente"
    }
}
