# Track changes and interruptions, 27 December 2026

These are local results on the development branch. They include native Mac
controls, real prepared files, a loopback HTTP client and simulated receiver
events. No Apple TV, production library, remote relay, subtitle service or
personal account was needed.

## Changing your mind

A simulated session was playing its first audio track. Requesting a second track
that needed conversion used to change the active settings before the
decision. A refusal could leave the controls describing audio that was
never sent. In the revised flow the first mix keeps playing. Confirming
uses the movie position **at confirmation**, not when the panel opened.
Choosing the original already in use is a no-op unless another setting
has changed.

- Of 14 simulated track transitions, 12 failed before the change. All 14
  passed after it, including Cancel, Stop and a terminal event with a
  decision open. See [the coordinator checks](../Tests/SeasonContinuationCoordinatorCheck.swift).
- Switching from a converted track to another, then back, used to leave
  Apply enabled for FLAC, E-AC-3 and AAC. All four initial output choices
  now round-trip. No conversion carries over to another audio track.
  [Native menu actions](../Tests/TrackMenuUICheck.swift) verified selection
  and checkmarks without presenting a foreground window.
- At 245 × 510 points, the paused example with long track names and an
  already recognized bitmap fits the 368-point scroll area in both
  languages. Spanish content height fell from 432 to 357 points and
  English from 445 to 344. A new bitmap still shows the OCR explanation.
  ASS styling limits remain visible. This does not test keyboard focus.

A separate 12-case check covered edits that cannot start. A lost connection,
a missing destination or a stale track choice must leave the **playing**
selection alone. With a conversion sheet open, losing the connection before
confirmation must also leave the next episode without a conversion grant.
Changing tracks while idle still works offline. In both languages and both
appearances, at 245 × 456 points, the network warning kept the draft
editable. After reconnecting, Apply submitted the original audio and the
chosen subtitles once at 08:50. These were real inspector actions with an
injected network state and a simulated start.

## Video eligibility

With no destination selected, AV1, VP9 and MPEG-2 video in MKV went
through demand analysis and waited for discovery. The UI offered Play
even though the app has no way to send those codecs. Probing generated
files with the bundled ffprobe now rejects all six combinations (manual
Play and autoplay for each codec) before those steps. Both H.264 controls
still reached discovery. Reopening an H.264 replacement at the same path
cleared the error. This says what AirCiller accepts, not what a particular
receiver can decode.

## Missing or changed inputs

Replace the movie after analysis with a different video using the same
stream numbers. The old selection must not be used. The file-identity
check rejected changed inputs before preparation, including a same-size
replacement and a retargeted symlink in the local fixtures. Reanalysis
with the bundled probe reported the new audio tracks. The guard checks
file identity and metadata, not a byte-for-byte digest.

Removing a selected external subtitle at **Play** stops that start before
device discovery. Losing a subtitle during an **edit** is different:
the original track can keep playing. In eight cases (ready or playing,
inspector or remote command, a different track or a timing edit), the
rejected edit originally left a session warning or a spurious error.
All eight kept the prior state after the change and accepted a retry
once the file was restored. The remote command still fails explicitly.
See [subtitle checks](../Tests/SubtitlePreferenceCoordinatorCheck.swift).

Adding subtitles is an edit too. In 14 local import cases, 12 exposed
a session-level error, an unreadable entry or the wrong VobSub label.
All 14 now keep the original playback state and return the expected
selection or rejection. Hidden inspector views in both languages also
showed a failed add followed by a valid file without applying it.
The test supplied the file URLs; it did not drive Finder.

Choosing either half of a VobSub pair refreshes its populated tracks.
A changed index can't silently reassign an active choice. Even when the
demuxer position stays the same, a different DVD ID or language fails
the [pre-OCR check](../Tests/BitmapTimelineSmokeTest.swift). The early
index check uses modification time, not a content hash.

## Reading track metadata

An exact subtitle match is not proof of quality. Local download fixtures
kept the chosen title, language and roles through both packaging plans.
A superseded search could no longer run its fallback. Searches with
literal plus signs preserved the query text. No live search was made.

- A filename ending in `Español de España` made the parser choose German
  (`de`); `en español` chose English. A written language without a code
  could also select the correct subtitle but leave it untagged. After
  the fix, all 21 filename checks passed. In six packaging cases (one
  correct before the change), ffprobe and AVFoundation read the intended
  language in the MP4, matching the generated HLS master. Files with
  conflicting labels remain available for manual selection.
- Negative tags such as `unforced` and `non-SDH` no longer select the
  corresponding role. A movie title containing `Forced` is not a role on
  its companion file. A separate comparison of the ranking implementation
  kept all 3,600 selection results for the same role inputs.
- The Atmos label is a hint, not a bitstream measurement. The manifest
  fixtures reject misleading titles, including incompatible codecs and
  negated labels. No claim about speaker output follows from this.
- On the tested Mac, an explicitly selected forced subtitle rendered in
  both plans. Reading the MP4 disposition with ffprobe and reading
  AVFoundation’s forced characteristic gave different answers. Changing
  only the sample-description flags in a disposable copy changed that
  characteristic. This does not show a failure on the receiver; the
  shipping muxer was not changed for this experiment.

## Pauses and resume points

The [interruption test](../Tests/InterruptedSeekCoordinatorCheck.swift)
distinguishes a requested position from one the receiver has reported.
In local simulations, pausing and seeking while paused updated Playlist
and Recents without waiting for the periodic save. A new seek command
alone could not overwrite the last confirmed point.

- During 5.3 seconds of silence while paused, local timer updates fell
  from ten to zero. A separate run still processed all twelve incoming
  reports. These are counts of local updates, not energy measurements.
- Simulating a one-hour wall-clock correction once moved the progress
  display from 08:50 to 1:08:50. The reverse change could stall history
  writes. Interpolation and save intervals now use elapsed time. The
  same simulation kept the five-second checkpoint and both resume
  points on the movie timeline. The test did not change the Mac clock.

## Interrupted requests

A real local client stopped reading one response early. That alone did not
stop playback. Truncating a temporary backing file during a later range
request did trigger a local read failure. With an unconfirmed seek, the
player, Play action and history returned to the last confirmed movie time
(08:51), including an adjusted timeline. See [interruption checks](../Tests/InterruptedSeekCoordinatorCheck.swift).

A persistent HTTP connection could time out on its second response,
including a HEAD followed by a missing file. The loopback matrix reproduced
six failures in twelve combinations. Completing each message separately
from closing the connection fixed all twelve. The [HTTP suite](../Tests/HTTPServerSmokeTest.swift)
also covers ranges, empty files and abandoned connections. This does not
identify the cause of an earlier stall on a home network.

## Receiver checks still needed

**Follow-up, 27 December:** The two receiver cases described below were
subsequently [checked with digital capture for 0.20.2](RELEASE_0.20.2.md).
The items below record the scope at the time of this local review.

Use the [two planned playback checks](LIBRARY_REVIEW_2026_12.md#what-remains-unverified).
In one of these sessions, dismiss a conversion offer while a compatible
original plays and listen for continuity. On the HLS episode pair, reuse a
prepared entry and compare the resumed movie clock with the visible marker. A
[destination GET](../ARCHITECTURE.md#what-a-request-means) does not show
which track was heard. Keep local measurements of [MP4 reads](DIRECT_PLAYER_READS_2026_12.md)
and [HLS cache reuse](HLS_REUSE_2026_12.md) separate from time to first
picture and sound.
