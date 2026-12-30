# Reliability review after 0.20.3

The [0.20.4 outcome](#outcome-for-0204) records the later Apple TV checks
and installation. The local review below is from 29 December 2026, source
`bb6d8d3` against `81b5252`, on Apple silicon with macOS 27.3 and Swift 6.4.4.

Shared session ownership and AirPlay event handling changed, so both
routes needed a new receiver check. Cache validation, HLS subtitle output
and bitmap reuse have focused cases. The library, settings and build
changes can be assessed locally. The strict check completed with warnings
as errors, the signed local bundle passed deep signature verification and
the application measured 147,640,079 logical bytes (limit: 165,000,000).
This was an ad hoc build, without Developer ID or notarization.

## What went wrong

- **Stop and replay.** One process could delete another's temporary movie.
  Stop could also delete a session before the cancelled producer returned.
  A directory lease now protects live sessions; cleanup waits for that
  producer off the main thread. A two-process test kept the active fixture,
  retired an unrelated one and recovered the first after its owner exited.
  The mixed-version check covered the older, unleased directory format too.
- **AirPlay.** A malformed event could leave the helper reading the same
  bytes indefinitely. A batch of conflicting final events could trigger
  multiple callbacks or leave the clock running. Tests now check parser recovery,
  acknowledgements, a single terminal callback and a stopped clock. Failed
  commands and unconfirmed pairing have distinct recovery messages.
- **Library.** Inspecting a watched item could lose its saved position.
  After an external repair, a subsequent incident could be blocked by the
  earlier archive. The coordinator retained 04:03 across inspection, and
  the recovery test now restores the latest valid, nonempty checkpoint
  after a second failure. A failed write keeps the original evidence.
- **Storage and captions.** Linked cache entries, replaced OCR inputs and
  empty final HLS segments no longer pass as reusable data. The local
  Vision check recognized a synthetic PGS cue even when the cache could
  not be written. The original bitmap and the obstructing file survived.

## Using the Mac

A synthetic multi-folder import reported 287, 359 and 490 scanned entries,
then three added files. Cancelling and starting a new scan counted 72
entries, with no duplicates. Previously the second folder reset the
counter to 72. A sample with an unambiguous full-episode sibling stays
out of the season. Ambiguous titles stay in.

The storage pane fit all three groups at 640 by 444 points. In English
and Spanish, each tested clear button removed its own fixture. At 720 by
520, retrying after replacing a damaged MKV re-probed the same row without
starting playback or showing a file path in the error. These were isolated
AppKit windows and in-process mouse events. They do not prove physical
trackpad behavior or the appearance of an active presenting window.

## Local media and timing

The [optional round trip](../TESTING.md#local-media-round-trip) passed for
HLS H.264/AAC and direct HEVC PQ/E-AC-3 5.1. For each clip the cold and
warm inventories matched. The comparison found the same 1,152 coded picture
units and encoded audio payload as the source, with relative start differences
of 0 and 5 ms respectively. The MP4 had one text track; AVFoundation offered
both English and forced-only options. A missing final cue, unexpected file
and disabled cache each failed in a separate negative control.

The following times are medians from paired, optimized local runs. They
cover different workloads and must not be added up or quoted as a saving
from pressing Play to seeing a picture.

| Work on the Mac | Samples per variant | Before | Candidate |
| --- | ---: | ---: | ---: |
| Write 1,200 WebVTT segments, 2,479 cues | 3 | 792 ms | 165 ms |
| Write 1,200 WebVTT segments, 14,866 cues | 3 | 1,052 ms | 394 ms |
| Validate playlists and calculate demand, 3,600 segments | 7 | 101 ms | 51 ms |
| Analyze 864,000 packet records | 5 | 250 ms | 101 ms |
| Admit 2,404 files to the cache | 6 | 956 ms | 846 ms |
| Reuse those files | 6 | 923 ms | 881 ms |

The WebVTT comparison used interleaved implementations in the same binary.
Separate runs of the selected source took 177 and 420 ms respectively and
produced identical inventories. Existing segments still get atomic replacement.
An additional cue index saved only a few milliseconds and was dropped.
The smaller cache gains came from marking file URLs as non-directories.
The file-link API stayed the same.

Rewrapping the same transport stream at 0, 1.379 and 3,601.379 seconds
previously gave three different peak estimates. All three now report
568,593 bits/s with the same packet digest. This changes the estimate only.

## Build and update boundaries

Interrupted downloads and failed archive creation now leave a previously
verified package in place. The bootstrap tests also replace an executable
with one that prints the correct version and check it never runs. The
vendor check compares installed distributions with the lock and resolves
the critical imports inside that directory.

A disposable Sparkle extraction (2,770 paths) was retained while its
executable was open. After it closed and the contents matched the ZIP,
the test retired only that extraction. See the [release procedure](../DISTRIBUTION.md#release-procedure)
for the opt-in check and the order for retiring published packages.

The app still pins Python 3.13.15. An isolated [3.13.18](https://www.python.org/downloads/release/python-31318/)
trial passed helper and packaging checks, including removal of the package
installer. The [upstream archive](https://github.com/astral-sh/python-build-standalone/releases/tag/20261215)
has not been promoted to a release asset. Review it separately with the
packaged interpreter and both AirPlay paths before changing the pin.

## Film names and file details

30 December 2026, build 85. Two synthetic files with the same film title
and year appeared identical in Playlist. The updated rows distinguish
WEB-DL and REMUX tags without changing the saved path or editing the file.
Unopened rows use filename hints. The open file uses the dimensions from
the current probe. The file panel reads the existing probe response,
including its container field; no extra probe or online lookup runs.

The isolated app showed both rows, the player summary and the original
filename. Switching from File and Tracks to Technical Details worked in
Spanish and English. Test fixtures cover initials, alternate cuts, custom
names, missing sizes and a transport stream with a misleading extension.
The strict local check passed on the updated sources. The public-policy
build measured 147,754,350 logical bytes. These display changes do not
alter the packagers, stream selection, helper or locked runtimes.

## What remains before release

The following list was the plan for 0.20.4. See the [outcome](#outcome-for-0204) below.

1. Use [the control cases](PLAYBACK_CHECKS.md#current-coverage) for
   `directHDR` and `hlsSubtitles`. Observe pause, resume, the seek burst,
   Stop, replay and cleanup. Use one known bitmap track and verify reuse
   separately from caption visibility. Keep the existing authorization.
2. Use [the optional scenarios](PLAYBACK_CHECKS.md#optional-scenarios)
   for exactly one `playlistTransition`. Check the final HLS cue with
   a separate `terminalBitmap` plan and compare the expected text in the
   digital tail window. This case disables the prepared-media cache. A
   seek acknowledgement or end event alone cannot establish visibility.
3. Check CI for the exact revision and follow the distribution procedure
   for the actual signed package. No local result here certifies an
   installed update, a physical audio setup or a full movie.

## Outcome for 0.20.4

The 30 December checks covered HLS with DVD subtitles and direct HDR with
Blu-ray subtitles. Digital capture showed motion, non-silent audio and
captions. Stop, replay and cleanup passed. Cold and cached recognition gave
the same text. The playlist advanced once to the second item.

An external pause interrupted the first end-of-track check. The next run
ended naturally. Its initial pattern check was inconclusive. Comparing the
same ten captured frames against the synthetic reference showed the expected
final caption in all four frames from 58.333 to 59.917 seconds and in none
of the six earlier frames. This was a second reading of the same capture,
not another playback run.

[Main CI](https://github.com/carlosciller/AirCiller/actions/runs/52812054354)
and [tag CI](https://github.com/carlosciller/AirCiller/actions/runs/52812242530)
passed. The signed update from 0.20.3 to 0.20.4 installed and relaunched.
These samples don’t establish full movie playback or physical speaker output.
