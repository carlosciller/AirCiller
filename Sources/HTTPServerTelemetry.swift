import Foundation

struct HTTPServerTelemetry: Sendable, Equatable {
    let totalBytesSent: Int64
    let activeTransfers: Int
    let completedTransfers: Int
    let expectedDisconnects: Int
    let unexpectedErrors: Int
    let activeBitsPerSecond: Double?
    let observedCapacityBitsPerSecond: Double?
    let lastActivity: Date?
    let requests: HTTPFileRequests
    /// Legacy startup gate: any opened GET, including the local player.
    var hasConfirmedMediaRequest: Bool { requests.hasAccess }

    static let empty = HTTPServerTelemetry(
        totalBytesSent: 0,
        activeTransfers: 0,
        completedTransfers: 0,
        expectedDisconnects: 0,
        unexpectedErrors: 0,
        activeBitsPerSecond: nil,
        observedCapacityBitsPerSecond: nil,
        lastActivity: nil,
        requests: HTTPFileRequests()
    )
}

/// One entry per known resource type, at successful open and seek for GET,
/// before the response header. An address match is not proof of playback.
struct HTTPFileRequests: Sendable, Equatable {
    enum Resource: String, Sendable, CaseIterable {
        case mp4, videoSegment, audioSegment, subtitles, initialization, playlist

        init?(file: String) {
            switch file {
            case "movie.mp4": self = .mp4
            case "master.m3u8", "video.m3u8", "audio.m3u8", "subtitles.m3u8": self = .playlist
            case "video-init.mp4", "audio-init.mp4": self = .initialization
            default:
                // Timing-gap placeholders and intermediate files are not media segments.
                if file.wholeMatch(of: /video-[0-9]{8}\.m4s/) != nil {
                    self = .videoSegment
                } else if file.wholeMatch(of: /audio-[0-9]{8}\.m4s/) != nil {
                    self = .audioSegment
                } else if file.wholeMatch(of: /subtitles-[0-9]{8}\.vtt/) != nil {
                    self = .subtitles
                } else {
                    return nil
                }
            }
        }
    }

    private var firstAccess: TimeInterval?
    private(set) var destination: [Resource: TimeInterval] = [:]
    var hasAccess: Bool { firstAccess != nil }
    var mostSpecificRequest: Resource? { Resource.allCases.first { destination[$0] != nil } }

    mutating func record(
        file: String, expectedBytes: Int, fromDestination: Bool,
        at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        if firstAccess == nil { firstAccess = uptime }
        guard fromDestination, expectedBytes > 0, let kind = Resource(file: file),
            destination[kind] == nil, let firstAccess
        else { return }
        destination[kind] = max(0, uptime - firstAccess)
    }

    var diagnostics: String {
        guard hasAccess else { return "" }
        let entries = Resource.allCases.compactMap { kind -> String? in
            guard let seconds = destination[kind] else { return nil }
            return "\(kind.rawValue)=\(Int((seconds * 1_000).rounded()))"
        }
        let values = entries.isEmpty ? "none identified" : entries.joined(separator: ", ")
        return "\n\nHTTP GET from destination address (ms after first file open for any client; before response): "
            + values
    }
}
