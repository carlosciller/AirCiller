# Library and playback review, 26 December 2026

This working branch starts at 0.20.1. The full local suite passed at
`123a46e`, including Swift 6 with warnings as errors, isolated coordinator
tests, packaging and signature checks on the ad hoc build.
There was no connection to an Apple TV, no change to the installed app,
and no test against the daily library.

## What changed when we tried it

| Action | Before | Local check |
| --- | --- | --- |
| Drop a season and one of its episodes together | The episode could remain separate from its siblings | One season in episode order. A previous manual removal still wins over an unfinished folder read. |
| Remove an episode in a playlist with movies between its siblings | Focus moved to a movie, or Undo pointed inside a folded season | Focus stays on a visible neighbour or the folded parent. Native outline, menu and Undo tests use isolated preferences. |
| Apply tracks, then choose Play from the list | The second analysis discarded both tracks and offsets | Playlist and Recents keep the applied choices. A real probe of a synthetic 95-second file also kept the 43-second start and audio switched off from Continue Season. Replacing the file at the same path and size started a fresh probe. |
| Replay after natural completion | The central Play command requested the end of the movie | Play requests zero. Seeking into the credits by hand still requests that position. |
| Play from Beginning after applying tracks | Audio switched back on, manual subtitles disappeared and both offsets reset | A 95-second file kept audio off, an attached VTT and both offsets. Playlist and Recents requested zero before and during simulated playback. A replacement at the same path was analyzed again. |
| Stop after approving an audio conversion | The selected output could outlive the session's permission | Intercepted preparation requests show a new prompt on replay. The approval still carries across equivalent episodes. An explicit output selection is separate. |
| Switch receivers during authorization or preparation | Work started for one destination could continue on another | With two simulated receivers, late replies cannot retarget the original Play. Check the real handoff before shipping. |

The [interrupted seek record](INTERRUPTED_SEEK_AND_LIBRARY_ROLLBACK.md)
covers the bookmark on Stop and the limits of receiver observations.
[Recovery](LIBRARY_RECOVERY.md) covers invalid saved lists and external repairs.

## External subtitles

An external `.vtt` was listed with the wrong codec identifier and could
not be selected. A language suffix on a Spanish sidecar was also missing
from the direct output. A 12-second synthetic file with silent E-AC-3
exercised both packagers locally:

- Direct MP4: VTT and SRT produced Spanish `mov_text`, with the same two
  cues and the same timing as one another.
- Completed HLS: the second cue crossed the six-second boundary with
  both segments present and the VOD closed.

The audio and video packet hashes matched their sources. The synthetic
video was MPEG-4 Part 2. FFmpeg warned about frame size and the codec tag.
This result covers packaging only; it is not evidence that the video is
supported on a receiver or that HDR output is correct.

## Where the Mac spent less time

These medians compare the implementation immediately before each change
with that change on the same Mac. Each measurement used an optimized Swift
build, a warm-up and synthetic inputs. They measure separate operations and
cannot be added together to predict time to first frame.

| Operation | Measured runs | Before | After |
| --- | ---: | ---: | ---: |
| Mark 24 episodes watched in a 240-entry library | 7 | 23.74 ms | 1.08 ms |
| Undo the same edit | 7 | 23.43 ms | 1.09 ms |
| Format 2,400 mixed library titles | 9 | 38.77 ms | 12.43 ms |
| Match subtitles among 3,008 files with overlapping title prefixes | 9 | 131.77 ms | 58.19 ms |
| Match subtitles among 3,008 files with unrelated names | 9 | 10.49 ms | 10.64 ms |
| Parse 648,000 packet records in 16 KiB chunks | 5 | 513.19 ms | 183.61 ms |

Marking the season produced one preferences notification instead of 24.
That does not measure disk writes. The title outputs were byte-identical.
The same six subtitle records matched in both implementations. The packet
test excludes reading the movie and running `ffprobe`. A separate comparison
matched the old parser across 122,880 clean, malformed and partial rows.

## What remains unverified

- An inactive window showed the action labels and layout in English and
  Spanish. It cannot prove the keyboard focus ring, material contrast or a
  physical trackpad gesture.
- Use one short case per route as described in [Testing](../TESTING.md).
  Include an external WebVTT with a known language, a pending seek followed
  by Stop, and a replay. Use an equivalent next episode for the audio
  decision and a natural end. No full codec sweep is called for.
- The [rollback check](INTERRUPTED_SEEK_AND_LIBRARY_ROLLBACK.md#package-and-library-round-trip)
  separates signature and library evidence from launching an older app.
