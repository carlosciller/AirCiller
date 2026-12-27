import Foundation

/// A value copy edited by the track inspector and committed only on Apply.
struct TrackSettings: Equatable {
    var audioID: String?
    var subtitleID: String?
    var audioDelay: Double = 0
    var subtitleDelay: Double = 0
    var audioOutputMode: AudioOutputMode = .original

    // A disabled stepper cannot be reset. Don't commit a draft offset for
    // a track the user has just switched off, or erase the saved offset.
    mutating func selectAudio(_ id: String?, original: Self) {
        guard id != audioID else { return }
        audioID = id
        // Coming back to the applied track undoes the draft selection. Never
        // carry its conversion over to a different stream.
        audioOutputMode = id == original.audioID ? original.audioOutputMode : .original
        if id == nil { audioDelay = original.audioDelay }
    }

    mutating func selectSubtitle(_ id: String?, original: Self) {
        subtitleID = id
        if id == nil { subtitleDelay = original.subtitleDelay }
    }

    /// Adding then subtracting 0.05 or 0.1 can leave a tiny nonzero Double.
    /// Snap only stepper round-off, never round values received from another
    /// control or relax the exact comparison that protects an outdated draft.
    static func steppedDelay(_ proposed: Double, original: Double) -> Double {
        let tolerance = 1e-9
        if abs(proposed - original) < tolerance { return original }
        if abs(proposed) < tolerance { return 0 }
        return proposed
    }

    func hasSupportedAudioOutput(audio: AudioTrack?, isHDR: Bool?) -> Bool {
        guard audioOutputMode == .losslessFLAC else { return true }
        guard let isHDR else { return false }
        return audioOutputMode.isAvailable(audio: audio, isDirectMP4: isHDR && subtitleID != nil)
            && audioDelay.isFinite && abs(audioDelay) < 0.001
    }

    /// Adjusted SDR keeps every sample by extending the presentation interval.
    /// Unknown probe results must not be presented as an adjusted timeline.
    func hasAdjustedAudioTimeline(isHDR: Bool?, hasSelectedAudio: Bool) -> Bool {
        audioOutputMode != .losslessFLAC && isHDR == false && hasSelectedAudio
            && audioDelay.isFinite && abs(audioDelay) >= 0.001
    }

    var adjustedAudioTimelineExplanation: String {
        audioDelay < 0
            ? L10n.text(
                "Al adelantar el audio, el primer fotograma se mantiene brevemente para conservar todo el inicio. La duración del stream aumenta."
            )
            : L10n.text(
                "Al retrasar el audio, la reproducción continúa después del último fotograma hasta completar la pista. La duración del stream aumenta."
            )
    }

    /// There is nothing to merge when another control chose the same values.
    func conflicts(replacing original: Self, current: Self) -> Bool {
        self != original && current != original && self != current
    }

    /// Refresh the editor only, also when the user undoes their last edit
    /// after a change elsewhere. Never overwrite a distinct draft.
    func editorRefresh(replacing original: Self, current: Self) -> Self? {
        guard current != original, !conflicts(replacing: original, current: current) else { return nil }
        return current
    }

    /// An unchanged or stale inspector must never restart playback or overwrite
    /// settings applied elsewhere after the inspector was opened.
    func canApply(
        replacing original: Self,
        current: Self,
        sameMedia: Bool,
        controlsEnabled: Bool
    ) -> Bool {
        sameMedia && controlsEnabled && current == original && self != original
    }
}
