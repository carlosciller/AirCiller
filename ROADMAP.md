# Roadmap

AirCiller should stay quick to open and dependable through a whole movie.
These are priorities, not a release schedule. New work needs a useful case and
a way to verify the result. [Compatibility](COMPATIBILITY.md) describes what
works today; [release notes](CHANGELOG.md) describe shipped changes.

## Releases

- **0.20.4:** [Movie details and session cleanup](Docs/MAINTENANCE_2026_12.md)
  distinguish different copies in Playlist, separate file details from
  connection statistics and let a new movie start while cleanup finishes.

- **0.20.3:** [Storage and bitmap subtitles](Docs/RELEASE_0.20.3.md)
  adds an 8 GB prepared movie cache, checks saved bitmap captions before
  reuse and speeds up DVD subtitle recognition on eligible Macs.

- **0.20.2:** [Play from Beginning and episode handoff](Docs/RELEASE_0.20.2.md)
  keep applied tracks with the open movie, preserve confirmed positions
  across interrupted seeks and scope conversion approval to a session.

- **0.20.1:** [Playlist and Recents](Docs/LIBRARY_SEASONS.md) keep the
  current episode visible in collapsed seasons, preserve interleaved
  entries when reordering and avoid rebuilding the list on progress saves.

- **0.20.0:** [movie folders and season controls](Docs/INTERFACE_0.20.0.md),
  import feedback, simpler track options, clearer connection details and
  [recovery after interrupted seeks](Docs/INTERRUPTED_SEEK_AND_LIBRARY_ROLLBACK.md).

- **0.19.6:** faster cold Blu-ray PGS preparation on eligible Macs.
  [Full-track benchmarks](Docs/PGS_COLD_PREPARATION_0.19.6.md) preserved the
  complete WebVTT output. The final cue was observed on the Apple TV digital
  capture in both direct MP4 and HLS.
- **0.19.5:** retry receiver discovery without losing Play or the requested
  position. Discovery, receiver choice and media preparation are separate
  states. [Retry validation](Docs/DISCOVERY_RETRY_0.19.5.md).
- **0.19.4:** one Play during discovery and explicit choice among compatible
  same-language DTS alternatives. [Playback validation](Docs/FIRST_PLAY_AND_AUDIO_CHOICE.md).
- **0.19.3:** offer a compatible original track when available and tolerate
  empty HEVC side-data entries in the media probe.
- **0.19.2:** direct MP4 cache reuse, leaner metadata/bitmap preparation, final
  bitmap cue correction and unchanged remote-setting requests that preserve
  playback. [Historical release checks](Docs/RELEASE_0.19.2.md).

Earlier versions are in the [changelog](CHANGELOG.md). Season folders,
local bitmap OCR, OpenSubtitles, stream formats, cache limits and private
control are already available.

## Next

### Reliability after 0.20.3

The [local review](Docs/MAINTENANCE_2026_12.md) covers interrupted sessions,
recovery, caption preparation and cache reuse. Before shipping, check Stop
and replay on both routes, the last HLS cue, one cached bitmap track and
one episode transition. Reuse those sessions to check remote control.
The [synthetic media check](TESTING.md#local-media-round-trip) can catch
packaging regressions before reserving the Apple TV.

Review the Python 3.13.18 security update separately. An isolated package
passed local helper checks. The shipped engine still uses 3.13.15.

### Formats

| Priority | What matters at home | Next decision |
| --- | --- | --- |
| 1. DTS-HD MA | Keep a compatible original track when one exists. Let the viewer choose it. | [The damaged-packet experiment](Docs/RELEASE_0.20.3.md#dts-hd-ma) rules out a header-only check. Require per-frame evidence against core substitution and independently verified decoded samples before offering FLAC. |
| 2. Blu-ray PGS and DVD VobSub | Make a selected bitmap track usable sooner and avoid replaying an incomplete cached track. | Local output matched the previous text, layout and timing. Both digital checks passed. Investigate further only with a specific slow or misread track. |
| 3. Other audio | Resolve an actual incompatible track before expanding the matrix. | Start with full-length TrueHD 7.1 or 16-bit material and a reference. Check precision, layout, end and seek before any new claim. |
| 4. Other subtitles | Cover a real missing track, including its position and timing. | TTML/IMSC1, DVB or XSUB need an example first. Check specialized WebVTT timestamps after seeking. |

Keep compatible H.264 and HEVC video unchanged. AV1, VP9, MPEG-2 and DCP
remain [conditional](#parked-or-blocked). A filename extension alone cannot
establish what the receiver will play.

### Checks outside the lab

The [library review](Docs/LIBRARY_REVIEW_2026_12.md) and [track review](Docs/TRACK_REVIEW_2026_12.md)
cover the local changes. The two [targeted receiver checks](Docs/RELEASE_0.20.2.md)
passed on the digital capture. Two separate checks still need a different environment:

1. **At the keyboard and trackpad:** verify inspector and popover focus
   with Keyboard Navigation on. Reveal and cancel a row action, then drag
   and scroll. The native outline tests do not establish physical gestures.
2. **In an isolated account:** launch the older app and return to the
   newer one without losing library edits or preferences. The [package
   swap and data round trip](Docs/INTERRUPTED_SEEK_AND_LIBRARY_ROLLBACK.md#package-and-library-round-trip)
   passed separately. They do not prove a running downgrade.

## Closed or conditional

The [quality review](Docs/QUALITY_COMPLETION_2026_11.md) and subsequent startup,
audio choice, discovery retry and PGS work are shipped. Native Sparkle
download, install and relaunch were verified from 0.19.3 to 0.19.4; the old
0.19.2 updater attempt is historical, not an active task.

The [test-identity repair](Docs/LOCAL_NETWORK_TEST_IDENTITY.md) also consolidates
live test launches into one signed app and fixed location. The native permission
list, discovery and credential access were checked again after recompilation.
Those earlier releases have their own CI and signed update records. Existing
receiver evidence remains reusable only while its relevant inputs are unchanged.

On recurrence, prioritize evidence of the intermittent multicast-discovery failure:
Bonjour and unicast found the receiver while two multicast methods briefly did
not; later normal discovery and playback passed without settings changes. Capture
bounded discovery evidence before changing the network or engine. The explicit
retry preserves the playback request; it does not fix multicast itself.

Aether's FFmpeg bridge does not by itself establish lossless DTS-HD MA output.
The previously measured bitmap track had only 1.98% reusable image groups.
Keep the existing OCR queue unless a different workload justifies another one.

Multidict 7 and setup-node 7 remain deferred for the concrete compatibility and
benefit reasons in the [maintenance review](Docs/MAINTENANCE_2026_11.md).
Their PRs are not automatically accepted. No playback engine was changed.

The actual 17-item library's in-process remote searches measured 0.029 to 0.045 ms
after initialization. No new index or cache is justified. The [private
client](Docs/PRIVATE_REMOTE_CONTROL.md#controls-and-operation-identity) now
asks for a narrower query when a complete reply exceeds the relay's byte
limit. Consider paging only if a real, specific query still cannot fit.

Retain the original manual HDR Stop/replay timeout as an unexplained historical
failure. The independently reproduced helper-overlap defect is corrected, and
the directed digital replay checks pass. Do not claim that this proves the cause
of the earlier timeout. Investigate further if it recurs with new evidence;
there is no reason to repeat an unchanged passing batch now.

The [high-bitrate MP4 check](Docs/DIRECT_PLAYER_READS_2026_12.md) confirmed
less work for the paused player on the Mac. The candidate uses the local
file when it matches the validated HTTP asset. Keep the existing MP4 header
reservation. Verify playback in the next focused direct check; no faster
start has been demonstrated.

Further work needs a concrete case from actual use: a repeated playback failure,
a slow library query or a useful unsupported file. External artwork/metadata
still needs a separate privacy, provider and cache decision.

## After that, when there is a concrete need

| Work | Reason to start | Scope and limits |
| --- | --- | --- |
| Dependency maintenance | A security fix, compatibility fix or useful upstream change | Review callers and lock together; keep engines pinned and bundled |
| Paged remote search | A specific title still returns too many matches | Preserve all candidates across pages without indexing in the background |
| Further startup work | A repeatable bottleneck and a specific alternative | Measure before changing code; preserve complete VOD and original media |

Keep protobuf 6.33.6 until a major update has a concrete benefit and
serialization/control evidence. Dependency work stays separate.

## Faster playback startup

The baseline and first targeted correction are complete. A large HDR sample
saved 6.729-10.206 seconds of local preparation when unfinished bitrate analysis
was stopped first. A smaller episode showed a variable benefit. Output bytes
were identical. These are preparation measurements, not time to first picture.
[Candidate evidence](Docs/REVIEW_2026_10_28.md).

Warm HLS preparation measured 0.566-2.279 seconds in three private-library
samples. One exceeded the ordinary 16 GiB cache and needed an isolated larger
limit for that experiment. A link-API alternative had no reliable worthwhile
saving, so it was not adopted. [Cache record](Docs/LIBRARY_STARTUP_MEASUREMENT.md)
and [direct-analysis baseline](Docs/DIRECT_DEMAND_MEASUREMENT.md).

The [December warm HLS comparison](Docs/HLS_REUSE_2026_12.md) eliminated the
extra move for each immutable segment. On two long synthetic movies all
eight paired preparations were faster and yielded identical files. Use a
warm hit for the HLS receiver check above. The older real-library samples
have different inputs and do not establish the size of the gain.

The recorded 3.31-second receiver interval is not an established removable
delay. Capture added about 1.28 seconds in one comparison, not a universal
correction. Continuous audiovisual onset remains unverified where capture had
gaps. The receiver uses Wi-Fi 6 according to the maintainer; another network tour
or unchanged measurement run is not needed.
[Transport record](Docs/STARTUP_MEASUREMENT_2026_10.md).

A deeper engine or packager redesign needs a separate scope. Notify the
maintainer first so they can choose model and effort. Keep implementation
separate from testing/publication, and change at most one packager per delivery.
Preserve final duration, seeking, HDR/Dolby Vision, selectable subtitles and
original quality. External storage and bitrate peaks need their own hypothesis.
The [0.13.0 optimization record](Docs/STARTUP_OPTIMIZATION.md) is historical.

<a id="deferred-apple-shortcuts"></a>

## Parked or blocked

| Work | What would justify returning to it |
| --- | --- |
| DTS-HD MA lossless | Decoder guarantees or full qualification against an independent reference; damaged extensions can change samples without a hard failure. No silent core fallback or DTS:X promise |
| AV1/VP9, MPEG-2 and DCP | A demonstrated need for the maintainer's third-generation Apple TV 4K workflow; no video transcoder is planned |
| Apple Shortcuts | A signing/distribution decision: public ad hoc registration failed on the tested Mac. [Evidence](Docs/SHORTCUTS.md) |
| iPhone title and artwork | A reliable way to populate the Apple TV-owned Lock Screen card. Playback controls already work |
| Optional SIMKL integration | Future watched/progress synchronization, subject to API capability, media matching, privacy and permission review. Explicit opt-in; no account connection or background sync in the current work |
| Developer ID and notarization | Apple Developer Program membership. Sparkle signatures do not replace notarization |
| Aether spatial-audio components | Physical output and comparative resource/latency evidence through the existing AirPlay route; [component review](Docs/AETHER_COMPONENT_REVIEW.md). No tvOS client or whole-engine replacement |
| Whole Aether engine replacement (parked) | [Isolated investigation closed](Docs/AETHER_PROTOTYPE_2026_11.md#decision-and-scope): no demonstrated startup or receiver-capability advantage; E-AC-3 presentation fidelity remains unaccepted. No pending TV batch. Reopen only for a specific user-visible benefit with comparative evidence. The 160-sample investigation is closed. |

Private control already opens and closes the app with the Mac awake, logged in
and screen locked. Remote wake/unlock and generic system-control tools are not
planned. [Scope](Docs/PRIVATE_REMOTE_CONTROL.md).

## Working limits

- Preserve original files and ask before audio conversion. No telemetry, cloud
  library or background indexing. The separately configured private-control
  relay/lifecycle agent is the only permanent-service exception.
- Keep the 165 MB logical bundle budget. Remove runtime files only with measured
  savings and applicable checks.
- Use [risk-based testing](TESTING.md#choose-checks-from-the-change). Reuse valid
  evidence, and reserve Apple TV sessions for affected behavior. Publication and
  installation have separate [distribution gates](DISTRIBUTION.md).
