# Playback checks for 0.20.2

27 December 2026 · Build 83 · [Release notes](../Distribution/ReleaseNotes/0.20.2.md)

Two short cases used synthetic files, an isolated library, the development
test identity and the approved Apple TV digital screen and audio source.
The test harness drove the app coordinator and recorded receiver events.
The production Swift sources, helper, engine inputs and resources were
unchanged between these runs and release versioning. The signed test app
is not the public binary. See [Testing](../TESTING.md) for what each kind
of evidence can establish.

## Start over with the same tracks

The first file had HEVC video with HDR10 metadata, a default Spanish DTS
soundtrack, two Spanish E-AC-3 alternatives and an English track. Each
track had a different tone. We attached a Spanish WebVTT and explicitly
chose the second Spanish alternative (5.1, 880 Hz). We then requested the
DTS track during playback, cancelled the conversion, stopped and chose
**Play from Beginning** in Recents.

- The original mix remained selected and the prepared session stayed the
  same across Cancel. All 25 non-silent audio measurements in the window
  after Cancel matched 880 Hz.
- Apple TV reported a new start at zero. The visible clock started within
  the first second, the first cue was visible and the tone was still 880 Hz.
- After seeking to 51 seconds, the final caption appeared on seven sampled
  frames. The visible clock reached 59.625 seconds before the end event.

## Stop during a seek and continue the season

Two one-minute H.264 episodes used DTS audio. Only the first had an external
WebVTT. Conversion to E-AC-3 was explicitly approved for equivalent episodes.

1. Pause for 5.6 seconds, seek to 15 and resume. After the receiver reported
   21.11 seconds, issue two seeks to 32 and 40, then stop before either is
   confirmed. Both lists retained the confirmed position.
2. Start again. The previous approval had expired. Approve conversion again.
   The completed HLS base was reused, with a matching media fingerprint.
   The receiver started at 21 seconds; the captured clock and 880 Hz tone
   matched the first episode. All nine sampled replay frames showed its cue.
3. Seek near the end and let the episode finish. Exactly one automatic
   advance followed. The second episode started at zero, with the expected
   440 Hz tone, no first-episode cue and no second prompt. The first
   episode was marked watched. Stop and isolated cache cleanup succeeded.

## Scope

The initial capture sessions received no picture. After restarting the
receiver, the same source delivered a frame and an audio sample. A short
MP4 attempt exposed a missing progress observation in the test harness:
the receiver reported its position on resume but sent no periodic updates.
The completed check requests that observation explicitly. HLS fixture
generation and temporary-path normalization were corrected before episode
playback. None of those incomplete attempts count as passes.

These samples do not certify physical HDR switching, speaker layout, gapless
sound, a long pause or a whole movie. The [local MP4 readings](DIRECT_PLAYER_READS_2026_12.md)
and [HLS cache measurements](HLS_REUSE_2026_12.md) are not measurements of
time to first picture on Apple TV. Active-window gestures and an older
app launch in an isolated account remain [separate work](../ROADMAP.md#next).
