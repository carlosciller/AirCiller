import Foundation

@main
struct TrackSettingsSmokeTest {
    static func main() {
        let disabled = TrackSettings(audioDelay: 0.125, subtitleDelay: -0.75)
        var choices = disabled
        choices.selectAudio("first", original: disabled)
        choices.audioOutputMode = .compatible
        choices.audioDelay = 0.5
        choices.selectAudio("first", original: disabled)
        precondition(choices.audioOutputMode == .compatible, "Re-selecting the same item isn't a format change")
        choices.selectAudio("other", original: disabled)
        precondition(choices.audioOutputMode == .original, "A different track must not inherit conversion")
        choices.selectSubtitle("temporary", original: disabled)
        choices.subtitleDelay = 1
        choices.selectAudio(nil, original: disabled)
        precondition(choices.audioDelay == 0.125 && choices.subtitleDelay == 1)
        choices.selectSubtitle(nil, original: disabled)
        precondition(choices == disabled, "Turning both tracks back off must not dirty the inspector")
        precondition(!choices.canApply(replacing: disabled, current: disabled, sameMedia: true, controlsEnabled: true))
        let original = TrackSettings(audioID: "audio-1", subtitleID: "subtitle-1")
        for mode in AudioOutputMode.allCases {
            var applied = original
            applied.audioOutputMode = mode
            for other in ["audio-2", nil] {
                var edit = applied
                edit.selectAudio(other, original: applied)
                precondition(edit.audioOutputMode == .original)
                edit.selectAudio(applied.audioID, original: applied)
                precondition(edit == applied, "Browsing other tracks must not create a format change")
                edit.selectAudio(other, original: applied)
                edit.selectSubtitle(nil, original: applied)
                edit.selectAudio(applied.audioID, original: applied)
                precondition(edit.subtitleID == nil && edit.audioOutputMode == mode)
            }
        }
        for start in [0.0, -0.15, 0.1, 0.123456, -0.321987] {
            for step in [0.05, 0.1, -0.05, -0.1] {
                var edited = start
                for _ in 0..<3 { edited = TrackSettings.steppedDelay(edited + step, original: start) }
                precondition(edited != start)
                for _ in 0..<3 { edited = TrackSettings.steppedDelay(edited - step, original: start) }
                precondition(edited == start, "returning the stepper must not create a pending edit")
            }
        }
        precondition(TrackSettings.steppedDelay(0.15 - 0.1 - 0.05, original: 0.15) == 0)
        precondition(TrackSettings.steppedDelay(0.123456, original: 0) == 0.123456)
        precondition(!original.canApply(replacing: original, current: original, sameMedia: true, controlsEnabled: true))
        var draft = original
        draft.subtitleID = nil
        precondition(draft.canApply(replacing: original, current: original, sameMedia: true, controlsEnabled: true))
        precondition(!draft.canApply(replacing: original, current: original, sameMedia: false, controlsEnabled: true))
        precondition(!draft.canApply(replacing: original, current: original, sameMedia: true, controlsEnabled: false))
        var current = original
        current.audioID = "audio-2"
        precondition(!draft.canApply(replacing: original, current: current, sameMedia: true, controlsEnabled: true))
        precondition(draft.conflicts(replacing: original, current: current))
        precondition(!original.conflicts(replacing: original, current: current))
        precondition(!draft.conflicts(replacing: original, current: original))
        precondition(draft.editorRefresh(replacing: original, current: current) == nil)
        precondition(draft.editorRefresh(replacing: original, current: original) == nil)
        // The last local edit was undone. Show what is now selected, without applying it again.
        precondition(original.editorRefresh(replacing: original, current: current) == current)
        precondition(current.editorRefresh(replacing: original, current: current) == current)
        precondition(!current.conflicts(replacing: original, current: current))
        precondition(!current.canApply(replacing: original, current: current, sameMedia: true, controlsEnabled: true))
        var next = current
        next.subtitleDelay = 0.1
        precondition(next.canApply(replacing: current, current: current, sameMedia: true, controlsEnabled: true))
        precondition(next.editorRefresh(replacing: original, current: current) == nil)
        let reloaded = current
        precondition(!reloaded.conflicts(replacing: current, current: current))
        precondition(!reloaded.canApply(replacing: current, current: current, sameMedia: true, controlsEnabled: true))
        draft = original
        draft.audioDelay = 0.05
        precondition(draft.canApply(replacing: original, current: original, sameMedia: true, controlsEnabled: true))
        draft.audioDelay = 0
        precondition(!draft.canApply(replacing: original, current: original, sameMedia: true, controlsEnabled: true))
        draft.audioOutputMode = .stereo
        precondition(draft.canApply(replacing: original, current: original, sameMedia: true, controlsEnabled: true))
        precondition(!draft.hasAdjustedAudioTimeline(isHDR: false, hasSelectedAudio: true))
        for delay in [-5.0, -0.05, 0.05, 5.0] {
            draft.audioDelay = delay
            precondition(draft.hasAdjustedAudioTimeline(isHDR: false, hasSelectedAudio: true))
            precondition(!draft.hasAdjustedAudioTimeline(isHDR: true, hasSelectedAudio: true))
            precondition(!draft.hasAdjustedAudioTimeline(isHDR: nil, hasSelectedAudio: true))
            precondition(!draft.hasAdjustedAudioTimeline(isHDR: false, hasSelectedAudio: false))
        }
        draft.audioDelay = .nan
        precondition(!draft.hasAdjustedAudioTimeline(isHDR: false, hasSelectedAudio: true))
        let pcm = AudioTrack(
            streamIndex: 1, codec: "pcm_s24le", profile: nil, channels: 2, channelLayout: "stereo",
            language: nil, title: nil, isDefault: true, sampleRate: 48_000, bitsPerSample: 24)
        draft.audioOutputMode = .losslessFLAC
        draft.audioDelay = 0
        draft.subtitleID = nil
        precondition(draft.hasSupportedAudioOutput(audio: pcm, isHDR: false))
        precondition(draft.hasSupportedAudioOutput(audio: pcm, isHDR: true))
        precondition(!draft.hasSupportedAudioOutput(audio: pcm, isHDR: nil))
        precondition(!draft.hasSupportedAudioOutput(audio: nil, isHDR: false))
        draft.subtitleID = "subtitle-1"
        precondition(!draft.hasSupportedAudioOutput(audio: pcm, isHDR: true))
        for delay in [-0.05, 0.05, Double.nan] {
            draft.audioDelay = delay
            precondition(!draft.hasSupportedAudioOutput(audio: pcm, isHDR: false))
            precondition(!draft.hasAdjustedAudioTimeline(isHDR: false, hasSelectedAudio: true))
        }
        print("Track settings: unchanged, edited, reverted, stale and busy drafts passed")
    }
}
