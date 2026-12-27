import AVFoundation

/// A direct MP4 must open at the receiver's HTTP URL. The Mac can avoid a
/// second HTTP transfer by keeping its paused player on the same local file.
@MainActor
enum DirectPlayerPreflight {
    struct Selection: Equatable {
        let duration: Double
        var language: String?
        var forced: Bool?
    }

    static func item(
        file: URL, servedAt url: URL, duration: Double, tolerance: Double,
        hasSubtitle: Bool, checkSession: @MainActor () throws -> Void
    ) async throws -> AVPlayerItem {
        let local = AVPlayerItem(url: file)
        let served = AVPlayerItem(url: url)
        return try await choose(local: local, served: served) { item in
            item.preferredForwardBufferDuration = 12
            let isPlayable = try await item.asset.load(.isPlayable)
            try checkSession()
            guard isPlayable else {
                throw AirCillerError.invalidVODPackage("AVPlayer no reconoce el MP4 HDR como reproducible.")
            }
            let playerDuration = try await item.asset.load(.duration).seconds
            try checkSession()
            guard playerDuration.isFinite, abs(playerDuration - duration) <= tolerance else {
                throw AirCillerError.invalidVODPackage("AVPlayer no recibe la duración completa del MP4.")
            }
            var selection = Selection(duration: playerDuration)
            if hasSubtitle {
                guard let group = try await item.asset.loadMediaSelectionGroup(for: .legible),
                    let option = group.options.first
                else {
                    throw AirCillerError.invalidVODPackage("AVPlayer no encuentra el subtítulo dentro del MP4.")
                }
                try checkSession()
                item.select(option, in: group)
                selection.language = option.extendedLanguageTag ?? option.locale?.identifier
                selection.forced = option.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
            }
            return selection
        }
    }

    static func choose(
        local: AVPlayerItem, served: AVPlayerItem,
        validate: @MainActor (AVPlayerItem) async throws -> Selection
    ) async throws -> AVPlayerItem {
        async let localCheck = try? validate(local)
        let required = try await validate(served)
        let optional = await localCheck
        try Task.checkCancellation()
        return optional == required ? local : served
    }
}
