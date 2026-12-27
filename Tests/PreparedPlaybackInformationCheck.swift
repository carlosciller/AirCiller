import Foundation

enum PreparedPlaybackInformationCheck {
    @MainActor static func run() {
        let source = AudioTrack(
            streamIndex: 1, codec: "truehd", profile: "Atmos", channels: 8,
            channelLayout: "7.1", language: "eng", title: "Atmos", isDefault: true)
        let original = PreparedPlaybackInformation(
            route: .directMP4, audio: source, outputMode: .original, subtitle: nil)
        precondition(original.audio.contains("Atmos"))
        precondition(original.convertedAudioLabel(for: source.id, mode: .original) == nil)
        for mode in [AudioOutputMode.compatible, .stereo, .losslessFLAC] {
            let converted = PreparedPlaybackInformation(route: .hls, audio: source, outputMode: mode, subtitle: nil)
            precondition(converted.audio != original.audio)
            precondition(converted.convertedAudioLabel(for: source.id, mode: mode) == converted.audio)
            precondition(converted.convertedAudioLabel(for: "audio-2", mode: mode) == nil)
            precondition(converted.convertedAudioLabel(for: source.id, mode: .original) == nil)
            let otherMode: AudioOutputMode = mode == .stereo ? .compatible : .stereo
            precondition(converted.convertedAudioLabel(for: source.id, mode: otherMode) == nil)
            precondition(!converted.audio.contains("7.1"), "Never inherit source channels into a converted output")
            if mode != .losslessFLAC { precondition(!converted.audio.contains("Atmos")) }
        }
        let silent = PreparedPlaybackInformation(route: .hls, audio: nil, outputMode: .compatible, subtitle: nil)
        precondition(silent.audio == L10n.text("Sin audio"))
        precondition(silent.convertedAudioLabel(for: nil, mode: .compatible) == nil)
        func subtitle(_ index: Int, _ codec: String) -> SubtitleTrack {
            SubtitleTrack(
                streamIndex: index, codec: codec, language: "eng", title: "", isDefault: false, isForced: false,
                isHearingImpaired: false, externalPath: nil)
        }
        let pgs = subtitle(3, "hdmv_pgs_subtitle")
        let dvd = subtitle(4, "dvd_subtitle")
        let ass = subtitle(5, "ass")
        for track in [pgs, dvd, ass] {
            let prepared = PreparedPlaybackInformation(
                route: .directMP4, audio: source, outputMode: .compatible, subtitle: track)
            precondition(track.selectionNotice != nil)
            precondition(!original.hasRecognized(track))
            precondition(prepared.hasRecognized(track) == (track != ass))
            precondition(!prepared.hasRecognized(track == pgs ? dvd : pgs))
            precondition(!prepared.hasRecognized(nil))
        }
        let coordinator = StreamCoordinator(libraryRecovery: nil)
        precondition(coordinator.preparedPlaybackInformation == nil)
        coordinator.beginSyntheticPlaybackSessionForChecks(preparedInformation: original)
        coordinator.audioOutputMode = .stereo
        precondition(
            coordinator.preparedPlaybackInformation == original, "A selected plan is not a new completed preparation")
        coordinator.stop()
        precondition(coordinator.preparedPlaybackInformation == nil)
        print("Prepared information: source/converted labels, no inherited channels/Atmos and empty session: OK")
    }
}
