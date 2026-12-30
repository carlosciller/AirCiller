import Foundation

/// Immutable record of a completed local preparation, not receiver/HDMI metadata.
struct PreparedPlaybackInformation: Equatable {
    enum Route: String {
        case directMP4 = "MP4"
        case hls = "HLS/fMP4 VOD"

        var diagnosticName: String { self == .directMP4 ? "direct MP4" : rawValue }
    }

    // Keep technical fields, never filenames, track labels or subtitle text.
    struct Tracks: Equatable {
        let audioCodec: String?
        let outputMode: AudioOutputMode?
        let subtitleCodec: String?
        let subtitleKind: String?

        init(audio: AudioTrack?, outputMode: AudioOutputMode, subtitle: SubtitleTrack?) {
            audioCodec = audio?.codec
            self.outputMode = audio == nil ? nil : outputMode
            subtitleCodec = subtitle?.codec
            subtitleKind = subtitle.map { track in
                if track.isDescribedAsForced { return "forced" }
                return track.isDescribedAsSDH ? "sdh" : "standard"
            }
        }
    }

    let route: Route
    let audio: String
    let subtitles: String
    private let audioID: String?
    let tracks: Tracks
    private let bitmapID: String?

    func convertedAudioLabel(for id: String?, mode: AudioOutputMode) -> String? {
        guard id != nil, id == audioID, mode == tracks.outputMode, mode != .original else { return nil }
        return audio
    }

    func hasRecognized(_ track: SubtitleTrack?) -> Bool {
        bitmapID != nil && bitmapID == track?.id
    }

    init(route: Route, audio: AudioTrack?, outputMode: AudioOutputMode, subtitle: SubtitleTrack?) {
        self.route = route
        self.audioID = audio?.id
        tracks = Tracks(audio: audio, outputMode: outputMode, subtitle: subtitle)
        self.bitmapID = subtitle?.usesBitmapOCR == true ? subtitle?.id : nil
        if let audio {
            self.audio =
                switch outputMode {
                case .original: L10n.format("%@, sin recodificar", audio.technicalDescription)
                case .compatible: L10n.text("Convertido a E-AC-3 con pérdida (hasta 5.1)")
                case .stereo: L10n.text("Convertido a AAC estéreo con pérdida")
                case .losslessFLAC: L10n.text("Convertido a FLAC sin pérdida; no conserva objetos Atmos")
                }
        } else {
            self.audio = L10n.text("Sin audio")
        }
        subtitles =
            subtitle == nil
            ? L10n.text("Desactivados")
            : L10n.text(route == .directMP4 ? "Texto seleccionable en MP4" : "WebVTT seleccionable")
    }
}
