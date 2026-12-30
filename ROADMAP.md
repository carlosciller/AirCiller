# Roadmap

AirCiller should open quickly and keep playing through a whole movie.
Here’s what’s worth checking next and what would justify a change.
These priorities have no release dates.

[Current formats](COMPATIBILITY.md) · [What shipped](CHANGELOG.md) ·
[How we test](TESTING.md) · [Startup measurements](#faster-playback-startup)

## Next

1. **Check recovery on a real library copy.** In an isolated account,
   run an older version and return to the newer one. Compare list order,
   progress and preferences. We checked the [package swap and data round
   trip](Docs/INTERRUPTED_SEEK_AND_LIBRARY_ROLLBACK.md#package-and-library-round-trip)
   separately. That doesn't prove a running downgrade.
2. **Check keyboard and trackpad controls.** With Keyboard Navigation on,
   follow focus through the inspector and popovers. Reveal a row action,
   cancel it, then drag and scroll. The [library](Docs/LIBRARY_REVIEW_2026_12.md)
   and [track](Docs/TRACK_REVIEW_2026_12.md) tests don’t prove physical gestures.
3. **Review the Python security update separately.** The app still ships
   Python 3.13.15. An isolated 3.13.18 package passed local helper checks.
   Review the locked dependencies and callers before changing the bundle.
   [Maintenance review](Docs/MAINTENANCE_2026_12.md#build-and-update-boundaries)

The [0.20.4 checks](Docs/MAINTENANCE_2026_12.md#outcome-for-0204) covered
replay, cached image subtitles, the final HLS caption and an episode change.
Reuse that evidence while the relevant inputs match. Start with a
[local media check](TESTING.md#local-media-round-trip) when preparation changes.

### Formats

| If you encounter this | What we need before adding support |
| --- | --- |
| DTS-HD MA as the only soundtrack | A damaged extension can change the decoded samples without reporting an error. Verify every frame against an independent reference before offering lossless FLAC. [Why a header check failed](Docs/RELEASE_0.20.3.md#dts-hd-ma) |
| A slow or misread Blu-ray or DVD subtitle | A specific track and the expected text, placement and timing. [Earlier checks](Docs/RELEASE_0.20.3.md) matched the previous output. Only 1.98% of image groups on one measured track could be reused. |
| Unsupported TrueHD | A full 7.1 movie or a 16-bit example with a reference. Check precision, layout, seeking and the end of the track. |
| Missing subtitles or timing after a skip | A real TTML/IMSC1, DVB or XSUB example, or a WebVTT caption with internal timestamps and a reproducible skip. |

You can already choose an available compatible original track in the same
language. AirCiller won’t replace DTS audio automatically. It copies
compatible H.264 and HEVC video. See [other formats](#parked-or-blocked).

## Closed or conditional

- **Can’t find Apple TV?** Retry keeps your playback request. It doesn’t
  fix intermittent multicast discovery. If this happens again, compare
  Bonjour, unicast and multicast results before changing network settings.
  [What the retry covers](Docs/DISCOVERY_RETRY_0.19.5.md)
- **Timeout after Stop:** the fix prevents two helpers running at once.
  Replay passed the targeted digital checks. The original HDR timeout
  still has no confirmed cause. Investigate only if it recurs.
- **Large direct MP4 movies:** [the paused player read less data](Docs/DIRECT_PLAYER_READS_2026_12.md)
  when it could use a matching local file. Keep the existing header space.
  We haven’t shown faster startup.
- **Remote search:** after setup, searches across 17 titles took 0.029 to
  0.045 ms. No background index is justified. The [private client](Docs/PRIVATE_REMOTE_CONTROL.md#controls-and-operation-identity)
  asks for a narrower query if the reply is too large. Consider pages only
  if a specific search still doesn’t fit.
- **Other dependencies:** keep protobuf 6.33.6 until a new version offers a
  measurable benefit and passes serialization and control checks. Multidict
  7 and setup-node 7 remain [deferred](Docs/MAINTENANCE_2026_11.md).
- **Updates and permissions:** the [quality review](Docs/QUALITY_COMPLETION_2026_11.md)
  and [test app identity fix](Docs/LOCAL_NETWORK_TEST_IDENTITY.md) shipped.
  Recompilation preserved discovery and credential access in the check.
  The native update from 0.19.3 to 0.19.4 passed. The earlier 0.19.2 attempt
  is historical.

## Faster playback startup

The baseline and first targeted correction are complete. A large HDR sample
saved 6.729-10.206 seconds of local preparation when unfinished bitrate analysis
was stopped first. A smaller episode showed a variable benefit. Output bytes
were identical. These are preparation measurements, not time to first picture.
[Candidate evidence](Docs/REVIEW_2026_10_28.md).

Warm HLS preparation measured 0.566-2.279 seconds in three private-library
samples. One exceeded the then-default 16 GiB cache and needed an isolated larger
limit for that experiment. A link-API alternative had no reliable worthwhile
saving, so it was not adopted. [Cache record](Docs/LIBRARY_STARTUP_MEASUREMENT.md)
and [direct-analysis baseline](Docs/DIRECT_DEMAND_MEASUREMENT.md).

The [December warm HLS comparison](Docs/HLS_REUSE_2026_12.md) eliminated the
extra move for each immutable segment. On two long synthetic movies all
eight paired preparations were faster and yielded identical files. The older real-library samples used different inputs, so these results
don’t tell us how much time a given movie will save.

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
| External artwork and metadata | Decide what to share, which provider to use and how to limit storage first |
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
