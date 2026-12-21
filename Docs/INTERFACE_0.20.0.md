# 0.20.0 interface and import review

Build 81, compared with 0.19.6 (80). The interface test copy
used synthetic media names, preferences and receiver state. Screens show
native windows, not evidence of TV output. The earlier [interrupted seek
work](INTERRUPTED_SEEK_AND_LIBRARY_ROLLBACK.md) is independent.

## Decisions

Apple's guidance on [Mac interactions](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos),
[sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars)
and [materials](https://developer.apple.com/design/human-interface-guidelines/materials)
informed the two-level outline, system selection, inspector and toolbar.
Keep the file and the current action visible. Use the system's glass where
it is available. Do not add tinted backgrounds to playback controls.

The interaction references are conventions, not requirements:

- [Finder](https://support.apple.com/guide/mac-help/organize-your-files-in-the-finder-mchle9f0a1b2/mac)
  and [Music](https://support.apple.com/en-mt/guide/music/musd5d051981/mac):
  show hierarchy and distinguish editing a list from deleting a file.
- [Mail](https://support.apple.com/en-ie/guide/mail/mlhlp1052/16.0/mac/27)
  and [Mimestream](https://mimestream.com/help/user-guide/swipe-actions):
  reveal a row action. AirCiller exposes Remove only for individual titles
  using [AppKit](https://developer.apple.com/documentation/appkit/nstableviewdelegate/tableview%28_%3Arowactionsforrow%3Aedge%3A%29).
  Keep Delete, the context menu and an accessibility action. There is no
  custom pan recognizer or swipe on a whole season.
- [QuickTime Player](https://support.apple.com/en-mt/guide/quicktime-player/qtped9fbc349/mac)
  and [IINA](https://iina.io/blog/150-release/): give frequent actions
  priority. Here the picture lives on another screen, so track selection
  stays visible by default. Respect the saved inspector preference.

AirCiller choices: use [local naming rules](LIBRARY_SEASONS.md) only for
new additions. Do not introduce a library migration, a manual classification
wizard or a background index. Ungroup handles false positives. It cannot
infer a missing series name or join arbitrary loose titles. Clear Playlist
is a menu action with confirmation and Undo. Individual removals need no
extra dialog. The system owns [gestures](https://developer.apple.com/design/human-interface-guidelines/gestures)
and [keyboard focus](https://developer.apple.com/videos/play/wwdc2023/10162/).

## Evidence by change

**A. Presentation.** Tested isolated AppKit and SwiftUI windows with English
and Spanish content, light and dark appearances, long names and narrow and
wide layouts. An empty view no longer needs an inactive transport strip.
Selection stays separate from the playing or paused row. Open accepts
folders; Add to Playlist does not start playback.

- Previously, clicking the text in Synchronization and Technical Details
  did nothing. Each section now has one labeled button, a 28-point minimum
  hit area and expanded/collapsed value. Title clicks toggled the inspector
  options and the information section. Draft checks included changed values,
  restoring a previous value, selection movement, Cancel and reopen.
- The old information view grew and changed position by the screen edge.
  The exact reported unreachable last line was not reproduced consistently.
  The summary and disclosure now sit outside one 280-point details scroller.
  Checked expansion, last content and collapse near the lower edge and at
  normal size. Source format, local preparation and reported receiver state
  are separate. Network estimates cannot certify playback.
- Settings keep track preferences, conversion consent and cache controls.
  Reviewed the original panes and rendered the changed playback, storage
  and update views at 640 by 460 points in Spanish (dark) and English
  (light), with and without subtitle preferences. The final renders used
  detached views with activation prohibited. The updater never started.
  This covers layout, not operation of the installed app.

**B. Library.** The old importer assigned the dropped directory to every
video. The same single-film fixture now appears as one title. Reimporting
does not regroup existing paths. The outline indexes members by folder and
does not rebuild its tree for a selection-only change.

- `SeasonFolderSmokeTest`: one movie with sidecars, unrelated titles,
  single episodes, season directories, conflicting series or seasons,
  decomposed accents, trailers, inaccessible entries and cancellation.
  Short movie titles like `T2` are not enough to infer a season.
- `LibraryCoordinatorSmokeTest`: duplicate and partial receipts, unavailable
  paths and rescan, playback isolation, saved order, progress, Undo/Redo,
  ungroup, drag boundaries and stale row actions. An early Undo rebuilt
  older interleaved lists in a different order, both live and on disk. It
  now edits membership in place.
- In the test window, Delete reduced three entries to two and Undo restored
  three. Confirming Clear Playlist removed all three; Undo restored them.
  Return on a season collapsed and expanded its children. Injected scroll
  events reached the row action delegate but did not demonstrate a complete
  physical swipe. Verify reveal, cancel, vertical scroll and drag together
  before advertising it. Tab traversal from the outline was inconclusive.

**C. Presentation of receiver and preparation state.** Discovery identifies
a receiver. Its advertised pairing policy is not a playback capability test.
Existing mandatory checks still run before preparation. Optional pairing
does not predict a later refusal. Do not trigger a new handshake to guess.

The simulated receiver cases distinguish pre-code authentication failure,
rejection, timeout, connection failure and loss of control. Formatting a
message does not authorize pairing. The reported Mac failure and the original
unavailable file have no established cause. No credential or retry policy
changed. Packaging progress ignores late and invalid samples and reserves
completion for later stages. Instantaneous speed cannot predict remaining
wall time. No performance improvement is claimed.

**D. Outside this review.** No new encoders, helper protocol, packaging
or private control changes. Reuse unaffected [subtitle evidence](PGS_COLD_PREPARATION_0.19.6.md)
only within its original scope. The UI exercise did not test receiver
output, updates or rollback. See the [testing rules](../TESTING.md).

## Initial interface build, 21 December 2026

Working tree based on `23f83d3`, macOS 27.3 on Apple silicon, Command Line
Tools 27.3, Apple Swift 6.4.4. The first preflight stopped at Swift formatting
before the application build. Applied the repository formatter to the
reported files. The unchanged full check then passed with strict concurrency,
warnings as errors, localization, isolated coordinator checks, repository
content checks and deep signature verification. The optimized ad hoc build
measured 146,507,831 logical bytes against a 165,000,000-byte limit. The
0.19.6 comparison measured 146,261,417 bytes. The measured engine, AirPlay
dependencies and updater sizes did not change. These are local measurements,
not the size of a signed download.

## Receiver checks, 21 December 2026

The separate playback build includes the [new icon](TEST_APP_ICON.md) and
runs without a foreground window. Its executable SHA-256 was
`ed1a413bd5cc60551907a9cd892b6e9aaa78e0f9802fff266525ab147f4b9061`.
The first synthetic HEVC input lacked transfer metadata and was rejected
before playback. Regenerating the pattern with explicit BT.2020 and PQ
metadata passed the original validator. No packaging or decoder change.

The Apple TV reported the expected position after pause, resume and a
burst of seeks on both routes. The approved digital capture independently
showed moving video, non-silent audio and the expected subtitle.

| Synthetic input | Frames with expected cue | Non-silent audio samples |
| --- | ---: | ---: |
| Direct MP4, HEVC HDR and E-AC-3 | 24/29 | 67/75 |
| HLS, H.264 and E-AC-3 | 28/29 | 65/73 |

Reimporting a folder added a numbered episode without interrupting playback.
After seeking near the end, the first item ended, the watched state and
progress were saved and the next item started exactly once. The second
window had the expected tone in 20/20 measurements and no cues in seven
frames. Each case reported stop and cleanup, and the next run started
from a fresh process. These are sampled observations, not a full movie,
a physical trackpad check, a forced disconnect or a display HDR measurement.
