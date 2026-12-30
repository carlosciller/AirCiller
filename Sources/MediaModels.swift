import Foundation

struct AudioTrack: Identifiable, Hashable, Sendable {
    let streamIndex: Int
    let codec: String
    let profile: String?
    let channels: Int?
    let channelLayout: String?
    let language: String?
    let title: String?
    let isDefault: Bool
    var sampleRate: Int? = nil
    var bitsPerSample: Int? = nil

    /// Packaging eligibility, not receiver acceptance. Unknown precision or
    /// speaker labels must not authorize an advertised lossless conversion.
    var canPrepareLosslessFLAC: Bool {
        let codecs = ["pcm_s16le", "pcm_s16be", "pcm_s24le", "pcm_s24be", "pcm_bluray", "truehd"]
        guard codecs.contains(codec.lowercased()),
            let sampleRate, sampleRate > 0,
            let bitsPerSample, [16, 24].contains(bitsPerSample),
            let channels, let channelLayout
        else { return false }
        if codec.lowercased() == "truehd" {
            // Independently checked 24-bit channel presentations; no precision
            // inference, object-audio preservation or lossy DTS-core fallback.
            guard bitsPerSample == 24,
                [44_100, 48_000, 88_200, 96_000, 176_400, 192_000].contains(sampleRate)
            else { return false }
        }
        let expectedPrecision: Int?
        switch codec.lowercased() {
        case "pcm_s16le", "pcm_s16be": expectedPrecision = 16
        case "pcm_s24le", "pcm_s24be": expectedPrecision = 24
        default: expectedPrecision = nil
        }
        if let expectedPrecision, bitsPerSample != expectedPrecision { return false }
        let layouts = [1: "mono", 2: "stereo", 6: "5.1(side)", 8: "7.1"]
        return layouts[channels] == channelLayout.lowercased()
    }

    var id: String { "audio-\(streamIndex)" }

    func originalAlternatives(in tracks: [AudioTrack]) -> [AudioTrack] {
        guard codec.lowercased() == "dts", let code = LanguageNames.canonical(language) else { return [] }
        return tracks.filter { $0.id != id && $0.canPassThrough && LanguageNames.canonical($0.language) == code }
    }

    /// This hint also feeds HLS channel signaling. A mix name such as
    /// "Atmosphere" is not a codec, and a converted source is not Atmos.
    var isAtmos: Bool {
        let type = codec.lowercased()
        guard type == "eac3" || type == "truehd" else { return false }
        return Self.hasAtmosLabel(profile) || Self.hasAtmosLabel(title)
    }

    private static func hasAtmosLabel(_ text: String?) -> Bool {
        guard let text, text.localizedCaseInsensitiveContains("atmos") else { return false }
        let words = text.lowercased().split { !$0.isLetter }
        for index in words.indices where words[index] == "atmos" || words[index] == "dolbyatmos" {
            let start = index > 0 && words[index - 1] == "dolby" ? index - 1 : index
            if start > 0, ["non", "no", "not", "without", "sin", "from"].contains(words[start - 1]) { continue }
            if index + 1 < words.count, ["off", "free", "disabled", "downmix"].contains(words[index + 1]) { continue }
            return true
        }
        return false
    }

    var canPassThrough: Bool {
        if codec.lowercased() == "flac" {
            // fMP4 retains FLAC STREAMINFO, not Matroska channel-mask overrides.
            // Do not silently reinterpret a non-native speaker layout on remux.
            let layouts = [
                1: "mono", 2: "stereo", 3: "3.0", 4: "quad", 5: "5.0(side)",
                6: "5.1(side)", 7: "6.1", 8: "7.1",
            ]
            guard let channels, let channelLayout else { return false }
            return layouts[channels] == channelLayout.lowercased()
        }
        return ["aac", "ac3", "eac3", "alac"].contains(codec.lowercased())
    }

    var displayName: String {
        TrackNames.combined(original: originalName, interpreted: interpretedName)
    }

    var originalName: String {
        TrackNames.original(
            language: language,
            title: title,
            fallback: L10n.format("Pista %lld", Int64(streamIndex))
        )
    }

    var interpretedName: String {
        guard let language = TrackNames.cleaned(language) else { return L10n.text("Audio") }
        return LanguageNames.name(for: language)
    }

    var technicalDescription: String {
        var parts = [codecDisplayName]
        if isAtmos {
            parts.append("Atmos")
        } else if let channelDescription {
            parts.append(channelDescription)
        }
        return parts.joined(separator: " · ")
    }

    /// Converted output is described separately by the selected audio plan.
    /// Do not label it with the source's Atmos objects or channel count.
    func sessionSummary(outputMode: AudioOutputMode) -> String {
        guard outputMode == .original else { return interpretedName }
        return [interpretedName, L10n.text("Original"), isAtmos ? "Atmos" : channelDescription]
            .compactMap { $0 }.joined(separator: " ")
    }

    /// Keep a long source title intact in the menu without hiding the useful
    /// distinction between tracks when the inspector is narrow.
    func inspectorDetail(outputMode: AudioOutputMode) -> String? {
        let name = TrackNames.cleaned(language).map(LanguageNames.name(for:))
        let layout = outputMode == .original ? (isAtmos ? "Atmos" : channelDescription) : nil
        let detail = [name, layout].compactMap { $0 }.joined(separator: " · ")
        return detail.isEmpty ? nil : detail
    }

    var codecDisplayName: String {
        switch codec.lowercased() {
        case "eac3": return "E-AC-3"
        case "ac3": return "AC-3"
        case "truehd": return "Dolby TrueHD"
        case "dts": return "DTS"
        case "aac": return "AAC"
        case "alac": return "ALAC"
        case "flac": return "FLAC"
        default: return codec.uppercased()
        }
    }

    var channelDescription: String? {
        switch channels {
        case 1: return L10n.text("Mono")
        case 2: return L10n.text("Estéreo")
        case 6: return "5.1"
        case 8: return "7.1"
        case .some(let channels): return L10n.format("%lld canales", Int64(channels))
        case nil: return nil
        }
    }
}

/// Names are hints, not stream dispositions. Match whole tags so that
/// "unforced", "non-SDH" and "no forzados" don't opt a full track in.
struct SubtitleRoles: Equatable, Sendable {
    private(set) var forced = false
    private(set) var sdh = false

    init(_ label: String?, forced: Bool = false, sdh: Bool = false) {
        self.forced = forced
        self.sdh = sdh
        guard let label, !label.isEmpty else { return }
        let words = label.lowercased().split { !$0.isLetter && !$0.isNumber }
        func asserted(_ index: Int, count: Int = 1) -> Bool {
            if index > 0, ["no", "non", "not", "without", "sin"].contains(words[index - 1]) {
                return false
            }
            let after = index + count
            guard after < words.endIndex else { return true }
            // "SDH, no forced" still describes SDH. A trailing "SDH: no" does not.
            if words[after] == "no" {
                return after + 1 < words.endIndex
                    && ["forced", "sdh", "hearing", "forzados", "forzadas"].contains(words[after + 1])
            }
            return !["false", "off", "disabled", "0"].contains(words[after])
        }
        for i in words.indices {
            switch words[i] {
            case "forced", "forzado", "forzados", "forzada", "forzadas":
                if asserted(i) { self.forced = true }
            case "sdh":
                if asserted(i) { self.sdh = true }
            case "hearing" where i + 1 < words.count && words[i + 1] == "impaired":
                if asserted(i, count: 2) { self.sdh = true }
            default:
                break
            }
        }
    }

    static func sidecarLabel(_ name: String, movieStem: String?) -> String {
        guard let movieStem, name == movieStem || name.hasPrefix(movieStem + ".") || name.hasPrefix(movieStem + " ")
        else { return name }
        return String(name.dropFirst(movieStem.count).drop(while: { $0 == "." || $0 == " " }))
    }
}

struct SubtitleTrack: Identifiable, Hashable, Sendable {
    let streamIndex: Int?
    let codec: String
    let language: String?
    let title: String?
    let isDefault: Bool
    let isForced: Bool
    let isHearingImpaired: Bool
    let externalPath: String?
    // Keep the selected download label separate from both the cache key
    // and title (which can supply missing tags for local files).
    var downloadName: String? = nil
    var bitmapCompanionPath: String? = nil
    var dvdStreamID: Int? = nil
    var bitmapIndexDate: Date? = nil

    // Only on Add/Play/Apply, never while rendering a track menu. The
    // extractor still validates content; this protects an existing stream
    // from being torn down for a missing or empty external input.
    func externalFileIssue() -> String? {
        guard let externalPath else { return nil }
        func properties(_ path: String) -> URLResourceValues? {
            let url = URL(filePath: path, directoryHint: .notDirectory).resolvingSymlinksInPath()
            guard
                let values = try? url.resourceValues(forKeys: [
                    .isRegularFileKey, .isReadableKey, .fileSizeKey, .contentModificationDateKey,
                ]), values.isRegularFile == true, values.isReadable == true
            else { return nil }
            return values
        }

        let source = properties(externalPath)
        if let bitmapCompanionPath {
            guard (source?.fileSize ?? 0) > 0, (properties(bitmapCompanionPath)?.fileSize ?? 0) > 0 else {
                return L10n.text(
                    "Comprueba que los archivos .idx y .sub sigan juntos o elige otra pista en Audio y subtítulos."
                )
            }
            if let bitmapIndexDate, source?.contentModificationDate != bitmapIndexDate {
                return L10n.text("El índice VobSub ha cambiado. Vuelve a añadirlo o elige otra pista.")
            }
            return nil
        }
        if (source?.fileSize ?? 0) > 0 { return nil }
        if source?.fileSize == 0, downloadName == nil {
            return L10n.text("El archivo de subtítulos está vacío. Elige otro archivo.")
        }
        return downloadName == nil
            ? L10n.text("Comprueba el archivo de subtítulos o elige otra opción en Audio y subtítulos.")
            : L10n.text("Vuelve a descargar los subtítulos o elige otra opción en Audio y subtítulos.")
    }

    var id: String {
        if let externalPath {
            if codec.lowercased() == "dvd_subtitle" {
                // A revised IDX can reuse the same demuxer position for a
                // different language or DVD substream.
                return "vobsub-\(streamIndex ?? -1)-\(dvdStreamID ?? -1)-\(language ?? "und")-\(externalPath)"
            }
            return "external-\(externalPath)"
        }
        return "subtitle-\(streamIndex ?? -1)"
    }

    var isTextBased: Bool {
        ["subrip", "srt", "ass", "ssa", "webvtt", "mov_text"].contains(codec.lowercased())
    }

    var usesAdvancedTextStyling: Bool {
        ["ass", "ssa"].contains(codec.lowercased())
    }

    var usesBitmapOCR: Bool {
        ["hdmv_pgs_subtitle", "dvd_subtitle"].contains(codec.lowercased())
    }

    var isSelectable: Bool {
        isTextBased || usesBitmapOCR
    }

    var inspectorDetail: String? {
        let name = TrackNames.cleaned(language).map(LanguageNames.name(for:))
        // Origin and filename are in the menu. Keep the two facts that
        // change what you read together in the narrow inspector.
        let roles = qualifiers(includeOrigin: false)
        let facts = [name, roles.isEmpty ? nil : roles.joined(separator: " ")].compactMap { $0 }
        if facts.isEmpty { return externalPath == nil ? nil : L10n.text("externos") }
        guard facts.joined(separator: " ") != originalName else { return nil }
        return facts.joined(separator: " · ")
    }

    var selectionNotice: String? {
        if usesBitmapOCR {
            return L10n.text("El Mac reconocerá los subtítulos. La primera vez puede tardar.")
        }
        if usesAdvancedTextStyling {
            return L10n.text("Algunos estilos ASS se simplifican al reproducir.")
        }
        return nil
    }

    var stylingNotice: String? {
        if usesBitmapOCR {
            return L10n.text(
                "Apple Vision reconoce esta pista en el Mac. AirCiller guarda el texto en caché como WebVTT seleccionable, con los mismos tiempos y posiciones aproximadas. El vídeo no se modifica."
            )
        }
        if usesAdvancedTextStyling {
            return L10n.text(
                "En WebVTT, AirCiller conserva posición, alineación y formato básico. En MP4 HDR y con karaoke, movimiento, rotación o dibujos ASS, el estilo se simplifica."
            )
        }
        return nil
    }

    fileprivate var describedRoles: SubtitleRoles {
        SubtitleRoles(title, forced: isForced, sdh: isHearingImpaired)
    }

    var isDescribedAsForced: Bool { describedRoles.forced }
    var isDescribedAsSDH: Bool { describedRoles.sdh }

    var displayName: String {
        TrackNames.combined(original: originalName, interpreted: interpretedName)
    }

    var originalName: String {
        if let externalPath {
            if let downloadName { return downloadName }
            if codec.lowercased() == "dvd_subtitle", let title = TrackNames.cleaned(title) { return title }
            return URL(filePath: externalPath, directoryHint: .notDirectory).deletingPathExtension().lastPathComponent
        }
        return TrackNames.original(
            language: language,
            title: title,
            fallback: L10n.format("Pista %lld", Int64(streamIndex ?? 0))
        )
    }

    var interpretedName: String {
        let base = TrackNames.cleaned(language).map(LanguageNames.name(for:)) ?? L10n.text("Subtítulos")
        return ([base] + qualifiers(includeOrigin: true)).joined(separator: " ")
    }

    private func qualifiers(includeOrigin: Bool) -> [String] {
        var qualifiers: [String] = []
        if includeOrigin, externalPath != nil {
            qualifiers.append(L10n.text("externos"))
        }
        let roles = describedRoles
        if roles.forced {
            qualifiers.append(L10n.text("forzados"))
        }
        if roles.sdh {
            qualifiers.append("SDH")
        }
        return qualifiers
    }

    var unsupportedReason: String? {
        guard !isSelectable else { return nil }
        return L10n.format(
            "Apple TV no admite esta clase de subtítulo (%@) como pista HLS nativa.", codec)
    }
}

/// Keep source names intact for the closed menu. Add a format only to
/// disambiguate names, and a track identifier only when that isn't enough.
struct InspectorTrackOption: Identifiable {
    let id: String
    let name: String
    let detail: String

    static func audio(_ tracks: [AudioTrack]) -> [Self] {
        options(
            tracks.map {
                (
                    $0.id, $0.originalName, "\($0.displayName) · \($0.technicalDescription)", $0.codecDisplayName,
                    $0.streamIndex
                )
            }, appendCodecToDuplicateDetails: false)
    }

    static func subtitles(_ tracks: [SubtitleTrack]) -> [Self] {
        options(
            tracks.map { track in
                let format =
                    switch track.codec.lowercased() {
                    case "hdmv_pgs_subtitle": "PGS"
                    case "dvd_subtitle": "VobSub"
                    case "webvtt": "WebVTT"
                    case "subrip": "SRT"
                    default: track.codec.uppercased()
                    }
                return (
                    track.id, track.originalName, track.displayName, format,
                    track.externalPath == nil ? track.streamIndex : nil
                )
            }, appendCodecToDuplicateDetails: true)
    }

    private typealias Source = (id: String, name: String, display: String, format: String, index: Int?)

    private static func options(_ tracks: [Source], appendCodecToDuplicateDetails: Bool) -> [Self] {
        let names = Dictionary(grouping: tracks, by: \.name)
        let formats = Dictionary(grouping: tracks) { "\($0.name) · \($0.format)" }
        return tracks.enumerated().map { position, track in
            let needsFormat = names[track.name]?.count != 1
            let formatted = "\(track.name) · \(track.format)"
            let name = needsFormat ? formatted : track.name
            let detail =
                appendCodecToDuplicateDetails && needsFormat ? "\(track.display) · \(track.format)" : track.display
            guard needsFormat, formats[formatted]?.count != 1 else {
                return Self(id: track.id, name: name, detail: detail)
            }
            let prefix = track.index.map { "#\($0)" } ?? "\(position + 1)/\(tracks.count)"
            return Self(id: track.id, name: "\(prefix) · \(name)", detail: "\(prefix) · \(detail)")
        }
    }
}

enum SubtitleTrackPreference: String, CaseIterable, Identifiable, Sendable {
    case standard
    case sdh
    case forced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return L10n.text("Normales")
        case .sdh: return "SDH"
        case .forced: return L10n.text("Solo forzados")
        }
    }

    var explanation: String {
        switch self {
        case .standard:
            return L10n.text("Se prefieren los subtítulos normales, después los SDH y por último los forzados.")
        case .sdh:
            return L10n.text(
                "Se prefieren los SDH (diálogo y sonidos), después los normales y por último los forzados.")
        case .forced:
            return L10n.text("Solo se activan subtítulos forzados. Si no los hay, se dejan desactivados.")
        }
    }
}

struct MediaChapter: Identifiable, Hashable, Sendable {
    let id: Int
    let start: Double
    let end: Double
    let title: String
}

enum AudioOutputMode: String, CaseIterable, Identifiable {
    case original
    case losslessFLAC
    case compatible
    case stereo

    var id: String { rawValue }

    func isAvailable(audio: AudioTrack?, isDirectMP4: Bool) -> Bool {
        self != .losslessFLAC || (!isDirectMP4 && audio?.canPrepareLosslessFLAC == true)
    }

    var title: String {
        switch self {
        case .original: return L10n.text("Conservar original")
        case .losslessFLAC: return L10n.text("Convertir a FLAC sin pérdida")
        case .compatible: return L10n.text("Convertir a E-AC-3 (hasta 5.1)")
        case .stereo: return L10n.text("Convertir a AAC (estéreo)")
        }
    }

    var inspectorTitle: String {
        switch self {
        case .original: title
        case .compatible: L10n.text("Convertir a E-AC-3")
        case .stereo: L10n.text("Convertir a AAC")
        case .losslessFLAC: L10n.text("Convertir a FLAC")
        }
    }

    var explanation: String {
        switch self {
        case .losslessFLAC:
            return L10n.text(
                "Convierte una pista PCM o TrueHD compatible a FLAC conservando las muestras, la frecuencia y los canales. No conserva los objetos Atmos. Cambia el códec; no es audio original. Disponible solo en HLS, con el ajuste manual de audio a cero."
            )
        case .original:
            return L10n.text(
                "Opción preferida. AirCiller conserva el códec y todos los canales de la pista elegida. Si Apple TV no la admite, pedirá permiso antes de convertir."
            )
        case .compatible:
            return L10n.text(
                "Convierte solo el audio a E-AC-3 con pérdida (hasta 5.1)."
            )
        case .stereo:
            return L10n.text(
                "Convierte solo el audio a AAC estéreo con pérdida."
            )
        }
    }
}

struct MediaProbe: Sendable {
    let duration: Double
    let fileSize: Int64?
    let bitRate: Int64?
    let videoStreamIndex: Int
    let videoCodec: String
    let videoProfile: String?
    let videoLevel: Int?
    let hevcCodecIdentifier: String?
    let width: Int?
    let height: Int?
    let frameRate: String?
    let colorTransfer: String?
    let isDolbyVision: Bool
    let dolbyVisionProfile: Int?
    let dolbyVisionLevel: Int?
    let dolbyVisionCompatibilityID: Int?
    let audioTracks: [AudioTrack]
    let subtitleTracks: [SubtitleTrack]
    let chapters: [MediaChapter]
    // Packet diagnostics only. Playback and subtitle clocks are independent.
    var packetTimeOrigin: Double = 0
    // ffprobe's demuxer name. Used for display only, not for route selection.
    var formatName: String? = nil

    func containerLabel(for url: URL) -> String? {
        guard let formatName, !formatName.isEmpty else { return nil }
        // A single demuxer covers several related formats. Only use the
        // extension to narrow a family the probe actually recognized.
        let ext = url.pathExtension.lowercased()
        switch formatName.split(separator: ",").first {
        case "matroska": return ext == "webm" ? "WebM" : "MKV"
        case "mov":
            switch ext {
            case "mov": return "MOV"
            case "m4v": return "M4V"
            case "mp4": return "MP4"
            default: return "MOV / MP4"
            }
        case "mpegts": return "MPEG-TS"
        case "avi": return "AVI"
        default: return formatName
        }
    }

    var videoLabel: String { videoCodec.lowercased() == "h264" ? "H.264" : videoCodec.uppercased() }

    var sizeLabel: String? {
        guard let fileSize, fileSize > 0 else { return nil }
        return fileSize.formatted(.byteCount(style: .file).locale(L10n.locale))
    }

    var bitrateLabel: String? {
        guard let bitRate, bitRate > 0 else { return nil }
        return bitRate >= 1_000_000
            ? String(format: "%.1f Mb/s", locale: L10n.locale, Double(bitRate) / 1_000_000)
            : String(format: "%.1f kb/s", locale: L10n.locale, Double(bitRate) / 1_000)
    }

    var isHDR: Bool {
        isDolbyVision || ["smpte2084", "arib-std-b67"].contains(colorTransfer?.lowercased() ?? "")
    }

    var displayDescription: String {
        var parts: [String] = []
        if let width, let height { parts.append("\(width)×\(height)") }
        parts.append(videoCodec.uppercased())
        if isDolbyVision {
            parts.append(dolbyVisionProfile.map { "Dolby Vision P\($0)" } ?? "Dolby Vision")
        } else if isHDR {
            parts.append("HDR")
        } else if let videoProfile {
            parts.append(videoProfile)
        }
        parts.append(TimeFormatting.duration(duration))
        return parts.joined(separator: " · ")
    }
}

struct VideoStreamCandidate: Equatable, Sendable {
    let index: Int
    let width: Int?
    let height: Int?
    let isDefault: Bool
    let isAttachedPicture: Bool
}

enum VideoStreamSelection {
    static func primaryStreamIndex(in candidates: [VideoStreamCandidate]) -> Int? {
        candidates
            .filter { !$0.isAttachedPicture }
            .sorted(by: isPreferred)
            .first?.index
    }

    private static func isPreferred(_ left: VideoStreamCandidate, _ right: VideoStreamCandidate) -> Bool {
        if left.isDefault != right.isDefault {
            return left.isDefault
        }
        let leftPixels = (left.width ?? 0) * (left.height ?? 0)
        let rightPixels = (right.width ?? 0) * (right.height ?? 0)
        if leftPixels != rightPixels {
            return leftPixels > rightPixels
        }
        return left.index < right.index
    }
}

struct MediaBadge: Identifiable, Hashable {
    let id: String
    let label: String
    let value: String
    let detail: String
}

enum MediaPresentation {
    static func resolutionLabel(width: Int?, height: Int?) -> String {
        let width = width ?? 0
        let height = height ?? 0
        if width >= 3_400 || height >= 1_900 { return "4K" }
        if width >= 2_500 || height >= 1_400 { return "1440p" }
        if width >= 1_850 || height >= 1_000 { return "Full HD" }
        if height > 0 { return "\(height)p" }
        return L10n.text("Sin datos")
    }

    static func dolbyVisionProfile(_ profile: Int?, compatibilityID: Int?) -> String {
        if let profile, let compatibilityID {
            return L10n.format("Perfil %lld.%lld", Int64(profile), Int64(compatibilityID))
        }
        if let profile { return L10n.format("Perfil %lld", Int64(profile)) }
        return L10n.text("Perfil no indicado")
    }
}

struct RecentMediaItem: Codable, Identifiable, Hashable {
    var id: String { path }
    let path: String
    var title: String
    var lastOpened: Date
    var lastPosition: Double
    var duration: Double

    var url: URL { URL(filePath: path, directoryHint: .notDirectory) }
    var movieTitle: MovieTitle? {
        guard title == url.deletingPathExtension().lastPathComponent else { return nil }
        return MovieTitle(stem: title)
    }
    var readableTitle: String { movieTitle?.label ?? title }
}

struct SeasonFolder: Codable, Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    var title: String
    var isExpanded: Bool
}

struct QueueMediaItem: Codable, Identifiable, Hashable, Sendable {
    var id: String { path }
    var path: String
    var title: String
    var seasonID: String? = nil
    var lastPosition: Double? = nil
    var duration: Double? = nil
    var watched: Bool? = nil
    var displayTitleOverride: String? = nil
    var url: URL { URL(filePath: path, directoryHint: .notDirectory) }
    var displayTitle: String {
        if let value = displayTitleOverride.flatMap(EpisodePresentation.validCorrection) { return value }
        guard seasonID != nil, title == url.deletingPathExtension().lastPathComponent else { return title }
        return EpisodePresentation.title(from: title) ?? title
    }
    var movieTitle: MovieTitle? {
        guard seasonID == nil, displayTitleOverride == nil, title == url.deletingPathExtension().lastPathComponent
        else { return nil }
        return MovieTitle(stem: title)
    }
    var readableTitle: String { movieTitle?.label ?? displayTitle }
    var progress: Double {
        guard let duration, duration.isFinite, duration > 0,
            let lastPosition, lastPosition.isFinite
        else { return 0 }
        return min(max(lastPosition / duration, 0), 1)
    }
}

/// Display only: release tags never determine playback, format or library identity.
struct MovieTitle {
    let name: String
    let year: String?
    let release: ReleaseLabels
    var label: String { year.map { "\(name) (\($0))" } ?? name }

    func libraryDetail(measured: MediaProbe?) -> String? {
        let resolution = measured.flatMap { info -> String? in
            guard info.height != nil else { return nil }
            return MediaPresentation.resolutionLabel(width: info.width, height: info.height)
        }
        return release.playlistDetail(year: year, measuredResolution: resolution) ?? year
    }

    // Narrow sidebars drop whole fields, never part of a source or a separator.
    static func detailVariants(_ detail: String) -> [String] {
        let fields = detail.components(separatedBy: " · ")
        return (1...fields.count).reversed().map { fields.prefix($0).joined(separator: " · ") }
    }

    private static let resolution = #"(?:(?:480|576|720|1080|2160|4320)[pi]|4K)"#
    private static let tag =
        #"(?:Blu[. -]?Ray|BDRip|(?:[A-Z0-9]{2,5}[. _-])?WEB(?:[- .]?DL|Rip)|HDTV|REMUX|UHD|HEVC|[xh][. ]?26[45]|HDR(?:10)?|DV)"#
    // A bare WEB is only a source hint next to a resolution. Never infer WEB-DL.
    private static let technical = try? NSRegularExpression(
        pattern: #"[. _]+[(\[]?\#(resolution)(?:[. _-]+4K)?[. _-]+(?:\#(tag)|WEB|DCP)(?=[. _)\]-]|$)"#,
        options: .caseInsensitive)
    private static let dated = try? NSRegularExpression(
        pattern: #"[._ ]+(?:\(([0-9]{4})\)|([0-9]{4}))(?:[._ ]+Criterion(?:[. _]Collection)?)?"#
            + #"(?:[._ ]+(?:\#(resolution)|\#(tag)(?:[. _-].*)?))?$"#,
        options: .caseInsensitive)
    private static let edition = try? NSRegularExpression(
        pattern: #"[. _]+(Director['’]?s[. _]Cut|Extended(?:[. _](?:Edition|Cut))?"#
            + #"|Final[. _]Cut|Theatrical[. _]Cut|Unrated|Remastered)(?=[. _-]|$)"#,
        options: .caseInsensitive)
    private static let episode = try? NSRegularExpression(
        pattern: #"(?:^|[. _-])(?:S[0-9]{1,3}E[0-9]+|[0-9]{1,2}x[0-9]+)"#, options: .caseInsensitive)
    private static let nextYear = Calendar(identifier: .gregorian).component(.year, from: Date()) + 1

    init?(stem: String) {
        let range = NSRange(stem.startIndex..., in: stem)
        guard Self.episode?.firstMatch(in: stem, range: range) == nil else { return nil }
        let suffix = Self.technical?.firstMatch(in: stem, range: range)
        let edition = suffix.flatMap { tags in
            Self.edition?.firstMatch(in: stem, range: range).flatMap { match in
                NSMaxRange(match.range) == tags.range.location || match.range.location > tags.range.location
                    ? match : nil
            }
        }
        let prefix = NSRange(
            location: 0, length: min(suffix?.range.location ?? range.length, edition?.range.location ?? range.length))
        var end = prefix.length
        var date: String?
        if let match = Self.dated?.firstMatch(in: stem, range: prefix),
            let digits = Range(match.range(at: 1), in: stem) ?? Range(match.range(at: 2), in: stem),
            let value = Int(stem[digits]), (1888...Self.nextYear).contains(value),
            suffix != nil || digits.upperBound != stem.endIndex || stem[stem.index(before: digits.lowerBound)] != " "
        {
            end = match.range.location
            date = String(stem[digits])
        }
        guard let titleRange = Range(NSRange(location: 0, length: end), in: stem) else { return nil }
        let raw = stem[titleRange]
        guard raw.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        if suffix == nil && date == nil {
            // With no tags require several words, not just an isolated full stop.
            let parts = raw.split(whereSeparator: { $0 == "." || $0 == "_" })
            guard parts.count >= 3, parts.allSatisfy({ $0.allSatisfy(\.isLetter) }) else { return nil }
        }
        year = date
        release = ReleaseLabels(suffix: stem[raw.endIndex...])
        if let edition, let cut = Range(edition.range(at: 1), in: stem) {
            name = "\(Self.readable(raw)) · \(Self.readable(stem[cut]))"
        } else {
            name = Self.readable(raw)
        }
    }

    private static func readable(_ title: Substring) -> String {
        let text = title.replacingOccurrences(of: "_", with: " ")
        guard !title.contains(" ") else { return text }
        // Keep decimal points and the punctuation in initials such as L.A.
        let parts = text.components(separatedBy: ".")
        var result = parts[0]
        var inInitials = false
        for i in parts.indices.dropFirst() {
            let previous = parts[i - 1]
            let next = parts[i]
            if previous.last?.isNumber == true && next.first?.isNumber == true {
                result += "."
                inInitials = false
            } else if previous.count == 1 && previous.first?.isUppercase == true
                && next.count == 1 && next.first?.isUppercase == true
            {
                result += "."
                inInitials = true
            } else {
                result += inInitials ? ". " : " "
                inInitials = false
            }
            result += next
        }
        return result
    }
}

/// Hints from the recognized release suffix only. Never scan the film title
/// for words such as "Web" or interpret the group as a detected codec.
struct ReleaseLabels {
    let source: String?
    let group: String?
    let resolution: String?
    let edition: String?

    private static let groupSuffix = try? NSRegularExpression(pattern: #"-([A-Za-z][A-Za-z0-9]{1,23})$"#)

    init(suffix: Substring) {
        var tags = String(suffix)
        if let match = Self.groupSuffix?.firstMatch(in: tags, range: NSRange(tags.startIndex..., in: tags)),
            let token = Range(match.range(at: 1), in: tags),
            !Self.technicalTokens.contains(tags[token].uppercased())
        {
            group = String(tags[token])
            tags.removeSubrange(tags.index(before: token.lowerBound)...)
        } else {
            group = nil
        }
        let tokens = tags.uppercased().split { ". _-()[]".contains($0) }
        edition = tokens.contains("CRITERION") ? "Criterion" : nil
        let words = tokens.joined(separator: " ")
        let base: String? =
            if tokens.contains("BLURAY") || words.contains("BLU RAY") { "Blu-ray" } else if tokens.contains("BDRIP") {
                "BDRip"
            } else if tokens.contains("WEBDL") || words.contains("WEB DL") {
                "WEB-DL"
            } else if tokens.contains("WEBRIP") { "WEBRip" } else if tokens.contains("WEB") {
                "WEB"
            } else if tokens.contains("HDTV") { "HDTV" } else if tokens.contains("DCP") { "DCP" } else { nil }
        source = tokens.contains("REMUX") ? [base, "REMUX"].compactMap { $0 }.joined(separator: " ") : base
        resolution =
            tokens.compactMap { token -> String? in
                switch token {
                case "2160P", "4K": "4K"
                case "4320P": "8K"
                case "1080P": "Full HD"
                case "480P", "576P", "720P", "1080I": token.lowercased()
                default: nil
                }
            }.first
    }

    private static let technicalTokens: Set<String> = [
        "DL", "RAY", "HD", "MA", "REMUX", "RIP", "HDR", "HDR10", "DV", "HEVC", "AVC", "AAC", "UHD",
        "BLURAY", "BDRIP", "WEBRIP", "WEBDL", "HDTV", "WEB", "H264", "H265", "X264", "X265", "FLAC",
        "DTS", "AC3", "EAC3", "ATMOS", "TRUEHD", "EXTENDED", "UNRATED", "REMASTERED",
    ]

    func playlistDetail(year: String?, measuredResolution: String?) -> String? {
        guard source != nil || resolution != nil || edition != nil else { return nil }
        let shortSource = source?.hasSuffix("REMUX") == true ? "REMUX" : source
        return [year, measuredResolution ?? resolution, edition ?? shortSource].compactMap { $0 }.joined(
            separator: " · ")
    }
}

/// Presentation only. Never derives identity, episode order or metadata from a name.
enum EpisodePresentation {
    struct SessionTitle {
        let series: String
        let episode: String
        let code: String

        var subtitleQuery: String { "\(series) \(code)" }
    }

    private static let episodeToken = try? NSRegularExpression(
        pattern: #"S[0-9]{2}E[0-9]{2}"#, options: [.caseInsensitive])
    private static let sceneName = try? NSRegularExpression(
        pattern:
            #"^.+[. _-](S[0-9]{2}E[0-9]{2})[. _-]+(.+?)[. _-]+(?:720|1080|2160)p[. _-]+(?:BluRay|WEB-DL|WEBRip|HDTV)(?:[. _-].*)?$"#,
        options: [.caseInsensitive])
    private static let additionalEpisode = try? NSRegularExpression(
        pattern: #"(?:^|[^a-z0-9])(?:s[0-9]{2}e[0-9]{2}|e[0-9]{2})(?:$|[^a-z0-9])"#, options: [.caseInsensitive])

    static func title(from filename: String) -> String? {
        parts(from: filename)?.episode
    }

    static func sessionTitle(for url: URL, in queue: [QueueMediaItem]) -> SessionTitle? {
        let name = url.deletingPathExtension().lastPathComponent
        guard let episode = sessionTitle(from: name) else { return nil }
        let path = url.path
        guard queue.contains(where: { $0.seasonID != nil && $0.path == path && $0.title == name }) else { return nil }
        return episode
    }

    static func sessionTitle(from filename: String) -> SessionTitle? {
        guard let parts = parts(from: filename) else { return nil }
        let series = readableName(parts.prefix).trimmingCharacters(in: CharacterSet(charactersIn: "- "))
        guard !series.isEmpty else { return nil }
        return SessionTitle(series: series, episode: parts.episode, code: parts.code)
    }

    private static func parts(from filename: String) -> (prefix: Substring, episode: String, code: String)? {
        // Recognize only the observed scene-style single-episode convention.
        // Compound episodes, numbered movies and unknown suffixes stay unchanged.
        let range = NSRange(filename.startIndex..., in: filename)
        guard let episodeToken, let sceneName, let additionalEpisode,
            episodeToken.numberOfMatches(in: filename, range: range) == 1,
            let match = sceneName.firstMatch(in: filename, range: range),
            let episodeRange = Range(match.range(at: 1), in: filename),
            let titleRange = Range(match.range(at: 2), in: filename)
        else { return nil }
        let name = readableName(filename[titleRange])
        guard !name.isEmpty, additionalEpisode.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) == nil
        else { return nil }
        let code = filename[episodeRange].uppercased()
        return (filename[..<episodeRange.lowerBound], "\(code) · \(name)", code)
    }

    private static func readableName(_ text: Substring) -> String {
        text.replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func validCorrection(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 160,
            value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
        else { return nil }
        return value
    }
}

struct QueueOrdering {
    enum Row: Equatable {
        case item(String)
        case season(String)
    }

    private let items: [QueueMediaItem]
    private let slots: [Int]
    private let source: Int
    private let isEpisode: Bool

    /// The outline and the persisted sequence can differ. Move an episode
    /// between its siblings' existing slots, not through the whole Playlist.
    init?(_ items: [QueueMediaItem], row: Row) {
        let selected: Int?
        switch row {
        case .item(let id): selected = items.firstIndex { $0.id == id }
        case .season(let id): selected = items.firstIndex { $0.seasonID == id }
        }
        guard let selected else { return nil }
        self.items = items
        if case .item = row, let season = items[selected].seasonID {
            isEpisode = true
            slots = items.indices.filter { items[$0].seasonID == season }
        } else {
            isEpisode = false
            var seen = Set<String>()
            slots = items.indices.filter { index in
                guard let season = items[index].seasonID else { return true }
                return seen.insert(season).inserted
            }
        }
        guard let position = slots.firstIndex(of: selected) else { return nil }
        source = position
    }

    var canMoveUp: Bool { source > 0 }
    var canMoveDown: Bool { source + 1 < slots.count }

    /// Delete follows visible siblings, not the flat playback sequence. Removing
    /// the only episode also removes its parent from the outline.
    var neighbourAfterRemoval: Row? {
        guard canMoveDown || canMoveUp else {
            guard isEpisode, let id = items[slots[source]].seasonID else { return nil }
            return QueueOrdering(items, row: .season(id))?.neighbourAfterRemoval
        }
        let next = items[slots[canMoveDown ? source + 1 : source - 1]]
        if !isEpisode, let id = next.seasonID { return .season(id) }
        return .item(next.id)
    }

    func moving(by offset: Int) -> [QueueMediaItem]? {
        let shift = min(max(offset, -source), slots.count - 1 - source)
        return inserting(at: source + shift + (shift > 0 ? 1 : 0))
    }

    func moving(before destination: String?) -> [QueueMediaItem]? {
        guard let destination else { return inserting(at: slots.count) }
        guard let index = slots.firstIndex(where: { items[$0].id == destination }) else { return nil }
        return inserting(at: index)
    }

    private func inserting(at index: Int) -> [QueueMediaItem]? {
        guard index != source, index != source + 1 else { return nil }
        if isEpisode {
            let reordered = Self.moving(slots.map { items[$0] }, fromOffsets: [source], toOffset: index)
            var result = items
            for (slot, item) in zip(slots, reordered) { result[slot] = item }
            return result
        }
        let offsets: IndexSet
        if let season = items[slots[source]].seasonID {
            offsets = IndexSet(items.indices.filter { items[$0].seasonID == season })
        } else {
            offsets = IndexSet(integer: slots[source])
        }
        let destination = index < slots.count ? slots[index] : items.endIndex
        return Self.moving(items, fromOffsets: offsets, toOffset: destination)
    }

    /// Only the incoming items can move. An old playlist can have interleaved
    /// seasons. New episodes join their last sibling without moving old rows.
    static func appending(_ items: [QueueMediaItem], to existing: [QueueMediaItem]) -> [QueueMediaItem] {
        var episodes: [String: [QueueMediaItem]] = [:]
        for item in items {
            if let id = item.seasonID { episodes[id, default: []].append(item) }
        }
        guard !episodes.isEmpty else { return existing + items }
        var last: [String: Int] = [:]
        for (index, item) in existing.enumerated() {
            if let id = item.seasonID { last[id] = index }
        }
        var result: [QueueMediaItem] = []
        result.reserveCapacity(existing.count + items.count)
        for (index, item) in existing.enumerated() {
            result.append(item)
            if let id = item.seasonID, last[id] == index, let siblings = episodes.removeValue(forKey: id) {
                result.append(contentsOf: siblings)
            }
        }
        for item in items {
            if let id = item.seasonID {
                if let siblings = episodes.removeValue(forKey: id) { result.append(contentsOf: siblings) }
            } else {
                result.append(item)
            }
        }
        return result
    }

    static func moving(
        _ items: [QueueMediaItem],
        fromOffsets: IndexSet,
        toOffset: Int
    ) -> [QueueMediaItem] {
        // Move a whole season in one pass instead of shifting the tail for every episode.
        let destination = min(max(0, toOffset), items.count)
        let moving = fromOffsets.compactMap { items.indices.contains($0) ? items[$0] : nil }
        guard !moving.isEmpty else { return items }
        var reordered: [QueueMediaItem] = []
        reordered.reserveCapacity(items.count)
        for index in items.indices {
            if index == destination { reordered.append(contentsOf: moving) }
            if !fromOffsets.contains(index) { reordered.append(items[index]) }
        }
        if destination == items.endIndex { reordered.append(contentsOf: moving) }
        return reordered
    }
}

enum TimeFormatting {
    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0,
            let total = Int(exactly: seconds.rounded(.down))
        else { return "--:--" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let remaining = total % 60
        if hours > 0 {
            return String(format: "%lld:%02lld:%02lld", Int64(hours), Int64(minutes), Int64(remaining))
        }
        return String(format: "%02d:%02d", minutes, remaining)
    }
}

enum LanguageNames {
    private static let languageCodes: [String: String] = [
        "eng": "en", "spa": "es", "es": "es", "fre": "fr", "fra": "fr",
        "ger": "de", "deu": "de", "ita": "it", "por": "pt", "cat": "ca",
        "jpn": "ja", "kor": "ko", "chi": "zh", "zho": "zh", "rus": "ru",
        "dut": "nl", "nld": "nl", "pol": "pl", "tur": "tr",
    ]

    static func name(for code: String) -> String {
        let lower = code.lowercased().replacingOccurrences(of: "_", with: "-")
        let base = lower.split(separator: "-").first.map(String.init) ?? lower
        if lower == "und" || base == "und" { return L10n.text("Sin idioma") }
        let resolved = languageCodes[lower] ?? languageCodes[base] ?? base
        return L10n.locale.localizedString(forLanguageCode: resolved)?.capitalized(with: L10n.locale)
            ?? code.uppercased()
    }

    static func originalName(for code: String) -> String {
        let lower = code.lowercased().replacingOccurrences(of: "_", with: "-")
        let base = lower.split(separator: "-").first.map(String.init) ?? lower
        return Locale(identifier: "en_US").localizedString(forLanguageCode: base)?.capitalized ?? code.uppercased()
    }

    // Both pickers use the same canonical codes. The subtitle service translates
    // them at the request boundary; a saved preference is never a raw API filter.
    static let playbackPreferenceOptions: [LanguageOption] = Set(canonicalCodes.values)
        .map { LanguageOption(code: $0, name: name(for: $0)) }
        .sorted {
            $0.name.compare($1.name, options: [.caseInsensitive, .diacriticInsensitive], locale: L10n.locale)
                == .orderedAscending
        }

    static func matches(preferred: String, language: String?, title: String?) -> Bool {
        guard let preferredCode = canonical(preferred) else { return false }
        // A title can mention the dialogue or the source master in another
        // language. Only infer language for untagged/undetermined tracks.
        if let tag = TrackNames.cleaned(language),
            tag.prefix(while: { $0 != "-" && $0 != "_" }).lowercased() != "und"
        {
            return canonical(tag) == preferredCode
        }
        guard
            let title = TrackNames.cleaned(title)?.folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            ).lowercased()
        else { return false }
        return aliases[preferredCode, default: []].contains { alias in
            title.range(of: "\\b\(NSRegularExpression.escapedPattern(for: alias))\\b", options: .regularExpression)
                != nil
        }
    }

    private static let canonicalCodes: [String: String] = [
        "es": "spa", "spa": "spa", "eng": "eng", "en": "eng",
        "ca": "cat", "cat": "cat", "fr": "fra", "fre": "fra", "fra": "fra",
        "de": "deu", "ger": "deu", "deu": "deu", "it": "ita", "ita": "ita",
        "pt": "por", "por": "por", "ja": "jpn", "jpn": "jpn",
        "ko": "kor", "kor": "kor", "nl": "nld", "dut": "nld", "nld": "nld",
        "pl": "pol", "pol": "pol", "tr": "tur", "tur": "tur",
        "ru": "rus", "rus": "rus", "zh": "zho", "chi": "zho", "zho": "zho",
    ]

    private static let aliases: [String: [String]] = [
        "spa": ["spanish", "espanol", "castellano", "spa"],
        "eng": ["english", "ingles", "eng"],
        "cat": ["catalan", "catala", "cat"],
        "fra": ["french", "francais", "frances", "fra", "fre"],
        "deu": ["german", "deutsch", "aleman", "deu", "ger"],
        "ita": ["italian", "italiano", "ita"],
        "por": ["portuguese", "portugues", "por"],
        "jpn": ["japanese", "japones", "jpn"],
        "kor": ["korean", "coreano", "kor"],
    ]

    // Parse only the suffix after the film name. Separate fields like
    // "es" or "fr-CA" are stronger than prose. In "Español de España"
    // and "en español", de and en are words, not language codes.
    static func sidecarLanguage(from label: String) -> String? {
        let fields = label.split { ".[]()".contains($0) }
        let tags = Set(
            fields.compactMap { field -> String? in
                let parts = field.split { $0 == "-" || $0 == "_" }
                guard parts.count == 1 || (parts.count == 2 && parts[1].count == 2) else { return nil }
                return canonical(String(parts[0]))
            })
        if !tags.isEmpty { return tags.count == 1 ? tags.first : nil }

        let folded = label.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")
        ).lowercased()
        let names = Set(folded.split { !$0.isLetter }.compactMap { writtenLanguages[String($0)] })
        if !names.isEmpty { return names.count == 1 ? names.first : nil }

        // A region in a single tag such as fr-CA is not another language.
        let words = folded.split { !$0.isLetter && $0 != "-" && $0 != "_" }
        let loose = Set(
            words.compactMap { word in
                word.split { $0 == "-" || $0 == "_" }.lazy.compactMap { canonical(String($0)) }.first
            })
        return loose.count == 1 ? loose.first : nil
    }

    private static let writtenLanguages: [String: String] = {
        var names = [
            "dutch": "nld", "neerlandes": "nld", "holandes": "nld", "nederlands": "nld",
            "polish": "pol", "polaco": "pol", "polski": "pol",
            "turkish": "tur", "turco": "tur", "turkce": "tur",
            "russian": "rus", "ruso": "rus", "русский": "rus",
            "chinese": "zho", "chino": "zho", "中文": "zho",
        ]
        for (code, aliases) in aliases {
            for word in aliases where canonicalCodes[word] == nil { names[word] = code }
        }
        return names
    }()

    static func canonical(_ code: String?) -> String? {
        guard let code = TrackNames.cleaned(code) else { return nil }
        let normalized = code.lowercased().replacingOccurrences(of: "_", with: "-")
        let base = normalized.split(separator: "-").first.map(String.init) ?? normalized
        return canonicalCodes[normalized] ?? canonicalCodes[base]
    }
}

struct LanguageOption: Identifiable, Hashable, Sendable {
    let code: String
    let name: String
    var id: String { code }
}

enum SubtitleTrackSelection {
    static func preferredTrack(
        in tracks: [SubtitleTrack],
        language: String,
        preference: SubtitleTrackPreference = .standard,
        fallbackLanguage: String = ""
    ) -> SubtitleTrack? {
        // An alternative never enables subtitles when automatic selection is off.
        guard !language.isEmpty else { return nil }
        return preferredTrackForLanguage(in: tracks, language: language, preference: preference)
            ?? preferredTrackForLanguage(in: tracks, language: fallbackLanguage, preference: preference)
    }

    private static func preferredTrackForLanguage(
        in tracks: [SubtitleTrack], language: String, preference: SubtitleTrackPreference
    ) -> SubtitleTrack? {
        var best: (track: SubtitleTrack, rank: Int)?
        for track in tracks {
            // An untagged sidecar has already been checked as a whole. Don't
            // select an ambiguous filename for either of its two languages.
            guard track.isSelectable, track.language != nil || track.externalPath == nil,
                LanguageNames.matches(preferred: language, language: track.language, title: track.title)
            else { continue }
            let roles = track.describedRoles
            guard preference != .forced || roles.forced else { continue }
            let rank = preferenceRank(for: roles, preference: preference)
            if let best, rank > best.rank || (rank == best.rank && !winsTie(track, over: best.track)) {
                continue
            }
            best = (track, rank)
        }
        return best?.track
    }

    private static func winsTie(_ left: SubtitleTrack, over right: SubtitleTrack) -> Bool {
        if left.isTextBased != right.isTextBased {
            return left.isTextBased
        }
        if left.isDefault != right.isDefault {
            return left.isDefault
        }
        if (left.externalPath == nil) != (right.externalPath == nil) {
            return left.externalPath == nil
        }
        return (left.streamIndex ?? Int.max) < (right.streamIndex ?? Int.max)
    }

    private static func preferenceRank(
        for roles: SubtitleRoles,
        preference: SubtitleTrackPreference
    ) -> Int {
        if roles.forced { return preference == .forced ? 0 : 2 }
        switch preference {
        case .standard, .forced:
            return roles.sdh ? 1 : 0
        case .sdh:
            return roles.sdh ? 0 : 1
        }
    }
}

enum AudioTrackSelection {
    static func preferredTrack(in tracks: [AudioTrack], language: String) -> AudioTrack? {
        tracks
            .filter {
                LanguageNames.matches(
                    preferred: language,
                    language: $0.language,
                    title: $0.title
                )
            }
            .sorted(by: isPreferred)
            .first
    }

    private static func isPreferred(_ left: AudioTrack, _ right: AudioTrack) -> Bool {
        if left.isDefault != right.isDefault {
            return left.isDefault
        }
        return left.streamIndex < right.streamIndex
    }
}

private enum TrackNames {
    static func cleaned(_ value: String?) -> String? {
        guard let value else { return nil }
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func combined(original: String, interpreted: String) -> String {
        let normalizedOriginal = normalized(original)
        let normalizedInterpreted = normalized(interpreted)
        if normalizedOriginal == normalizedInterpreted
            || normalizedOriginal.contains(normalizedInterpreted) && !normalizedInterpreted.isEmpty
        {
            return original
        }
        return "\(original) — \(interpreted)"
    }

    static func original(language: String?, title: String?, fallback: String) -> String {
        let cleanedLanguage = cleaned(language)
        if let title = cleaned(title) {
            guard let cleanedLanguage,
                cleanedLanguage.lowercased() != "und",
                !LanguageNames.matches(
                    preferred: cleanedLanguage,
                    language: nil,
                    title: title
                )
            else { return title }
            return "\(LanguageNames.originalName(for: cleanedLanguage)) \(title)"
        }
        if let cleanedLanguage, cleanedLanguage.lowercased() != "und" {
            return LanguageNames.originalName(for: cleanedLanguage)
        }
        return fallback
    }

    private static func normalized(_ value: String) -> String {
        value.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .lowercased()
        .replacingOccurrences(of: "[^a-z0-9]+", with: "", options: .regularExpression)
    }
}
