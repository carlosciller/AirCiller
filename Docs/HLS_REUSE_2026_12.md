# Reusing a complete HLS movie

A warm start used to create each immutable audio and video link in a staging
folder, validate it, then move it into the playback session. A feature-length
movie can have several thousand such links. The session is private and the
HTTP server starts only after preparation, so the move does not buy visibility
or isolation.

## What changed

Create immutable HLS links at their final session paths. Register each link
for rollback immediately. Copy the playlists and any timeline metadata into
staging as before, and promote those copies only after validating the links
and checking the original file identities again. The direct MP4 still stages
its single file. Subtitle extraction can proceed in the same folder and owns
its own files. Neither packager changed in this experiment.

The cache still checks the manifest, allowed file set, timeline, sizes,
modification times, playlist digests and source identities. HLS preparation
still validates the complete VOD before use. Cancellation or a collision
rolls back files created by the checkout. The tests interrupt a multi-segment
checkout, add conflicting files during staging and check the subtitle and
conflicting bytes. Both a playlist and a late video segment are covered.

## Where the time went

Measured on one Mac using an optimized Swift 6 build, isolated directories,
unique small payloads and synthetic six-second entries. The old path opened
the two playlists six times in a checkout with 2,646 files. Reading the
294,132 bytes took about 1 ms total. Creating the copies and links took
around 1.5 s, and moving the staged files took about as long. We kept the
independent metadata checks. Changing the link API alone had [already proved
inconclusive](LIBRARY_STARTUP_MEASUREMENT.md#link-operation-experiment-and-decision).

Four comparisons for each layout alternated old and new ordering. Each used the
same admitted base. The test compared inventories and bytes, checked separate
playlist inodes and shared immutable inodes, and checked a concurrent subtitle.

| Cached files | Old median | New median | Difference |
| --- | ---: | ---: | ---: |
| 2,646, separate audio | 3.095 s | 1.545 s | 1.549 s |
| 725, multiplexed | 0.833 s | 0.441 s | 0.392 s |

The table measures checkout alone. Differences use unrounded samples.

## Complete preparation

The second experiment compared the candidate with the cache at `a32c37f`
in one optimized executable with the same HLS service, pinned FFmpeg and
ffprobe, source and warm cache. Two clips were generated locally from small
constant-color frames and silent audio; they reproduce long segment lists
without representing a real film's bitrate or quality.

* SDR: 7,926 seconds, H.264 and AAC, separate audio, three embedded subtitle
  cues including a boundary crossing and a final cue. All 1,321 video
  segments and 1,321 WebVTT fragments are in the comparison.
* HDR: 4,338 seconds, HEVC Main 10, PQ, BT.2020 and HDR10 static metadata,
  E-AC-3 multiplexed into HLS. No subtitles.

The previous implementation filled each cache once, outside the warm samples.
For each subsequent start, time runs from the call to prepare through local VOD
validation. Probing and post-run inventory comparisons are outside that interval.
The order below is chronological, in seconds. A is the previous version and B
is the candidate.

| Sample | A | B | B | A | B | A | A | B |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| SDR | 5.446 | 3.863 | 4.114 | 5.388 | 4.079 | 9.817 | 7.051 | 4.007 |
| HDR | 3.885 | 0.953 | 0.508 | 1.065 | 0.777 | 1.004 | 1.049 | 0.463 |

| Median | Preparation A / B | CPU in app A / B | Checkout A / B | Validation A / B |
| --- | ---: | ---: | ---: | ---: |
| SDR | 6.249 / 4.043 | 5.407 / 3.361 | 3.496 / 1.567 | 1.157 / 1.002 |
| HDR | 1.057 / 0.643 | 1.029 / 0.558 | 0.986 / 0.567 | 0.048 / 0.047 |

All eight adjacent pairs favored the candidate. The difference between
preparation medians was 2.206 s for SDR and 0.414 s for HDR. The 9.817 s SDR
and 3.885 s HDR samples illustrate substantial noise. Use the paired results
as evidence of direction; do not apply the differences to another Mac or
predict them for a given movie. CPU covers the application process. Timed
stages such as subtitle preparation overlap and must not be added together.

The file set, file bytes and duration matched across each source's initial
preparation and eight warm runs. A digest over the ordered file names and
per-file SHA-256 values covered every served file:

- SDR (3,970 files): `486e25b989c5a364093f4f74164c8e1728737483d2eb5c1f85d5bc4f69ec0602`.
- HDR (725 files): `2c94c3c61835bac763a0a2e8245de738aba77c916542e3363855414e2a0bef5a`.

The first trial stopped on an invalid HDR fixture. The second logged every
completed SDR sample before rejecting HDR without mastering data. Small
controls confirmed the need to set PQ in the encoder and include the static
metadata in the media stream. Only HDR was run again, with those properties.
No rejected HDR sample contributed to the results.

## Recovery

Rebuilding a deliberately damaged entry first failed on both versions.
Foundation kept the `/private/var` spelling for a temporary cache before its
creation and later standardized the same directory to `/var`. A parent guard
compared these strings at different times. Both sides are now standardized
at the same point, and the root is checked again as a real directory.
The test covers the absolute temporary path and retains the rejection of a
symbolic link as a cache root. This was reproduced in a temporary directory;
there was no confirmed user-library failure.

## Limits

These timings exclude AirPlay, the network, the display and sound. No
receiver was used. Reuse an existing prepared episode for the next focused
HLS control check. A new measurement of every codec is unnecessary. The
[previous real-library timings](LIBRARY_STARTUP_MEASUREMENT.md#results) have
different sources and system conditions, so they cannot serve as the control
for this change.
