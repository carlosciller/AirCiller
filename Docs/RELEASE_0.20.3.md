# Storage and bitmap subtitles in 0.20.3

Build 84. [User-facing changes](../Distribution/ReleaseNotes/0.20.3.md)

## Local storage

The initial retained movie budget is 8 GiB. Storage displays this as 8 GB
using the macOS binary byte formatter. Off, 4, 8, 16, 32 and 64 GiB are valid.
A previously saved 16 GiB limit stays at 16 GiB. An oversized preparation
can play without being retained. The limit excludes active playback.

Focused tests cover missing and malformed settings, explicit Off and saved
limits. The actual Storage view in an isolated, offscreen host showed the
8 GB default in English and Spanish. This was a rendering check, not a
physical menu interaction. The release archive policy is separate: see
[distribution](../DISTRIBUTION.md#release-procedure).

## Local bitmap recognition

One complete VobSub track, 1,029 visible groups and 1,024 written cues.
Runs used the same movie, engine and Vision settings. Only the worker limit
changed during the paired trials. Every run started with an empty subtitle
cache. macOS disk and Vision caches were not reset.

| Run order | Extraction and grouping | Recognition and writing | Whole track |
| --- | ---: | ---: | ---: |
| 4 workers | 4.70 s | 41.33 s | 46.03 s |
| 8 workers | 4.41 s | 35.03 s | 39.44 s |
| 8 workers | 4.85 s | 8.06 s | 12.92 s |
| 4 workers | 4.89 s | 45.93 s | 50.82 s |

Eight workers finished first in both pairs, but the spread is too wide
for a general speed estimate. The same eligibility rule as PGS applies:
macOS 15 or newer, eight active cores and 16 GB of RAM. Otherwise the
limit stays at four. No recognition language, layout or timing change.

The final code prepared this VobSub track in 16.48 s and a 1,067-cue PGS
track in 24.27 s. The previous PGS baseline was 20.06 s; no PGS speedup is
claimed. The cold path for PGS is unchanged. For each track the full WebVTT
matched the prior version byte for byte, including positions and timing.
The cache hit took 13 ms and 18 ms respectively, previously about 1 ms.
The additional work checks the playable cue count, payload and end times
using the playback parser. A valid older OCR note is still accepted.
These checks catch incomplete entries, not every possible text error.

## DTS-HD MA

[The fixture tool](../Scripts/research_dts_lossless_guard.py) accepts only
the pinned [FFmpeg FATE vector](https://fate-suite.ffmpeg.org/dts/dcadec-suite/).
It checks the six presentation and padding packets from the demuxer rather
than counting sync patterns outside those packets. The comparison uses the
[four reference PCM blocks](https://github.com/FFmpeg/FFmpeg/blob/n9.0.1/tests/ref/fate/dca-xll_51_24_48_768)
after FLAC decoding. Each has 512 sample frames of 24-bit, 48 kHz, six-channel
audio. The two leading padding blocks are excluded.

| Isolated input | Packet header finding | PCM blocks differing from reference |
| --- | --- | --- |
| Untouched | None | None |
| Broken XLL sync | Packet 4 | 2 |
| Broken extension sync | Packet 4 | 2 and 3 |
| Changed XLL payload | None | 2 |

All four preparations exited successfully and produced 36,864 decoded bytes.
The last case is a counterexample to header-only validation. A changed
payload is not proof of core substitution. FATE is a regression reference
for this vector, not an independent decoder for a user's movie. No DTS
lossless option is exposed. See [audio qualification](AUDIO_EXPANSION.md#dts-hd-ma-and-truehd-investigation-15-october-2026).

## Apple TV check

27 December 2026. A separate signed test app used the candidate source,
the bundled playback engine and two 60-second synthetic clips. The local
OCR check recognized a distinct six-digit marker in all six cues of each
clip. The app selected the embedded bitmap stream. No text sidecar was
supplied. The digital screen and audio source matched its approved identity.

| Video and embedded track | Frames showing the expected text | Frames with central motion | Non-silent audio samples |
| --- | ---: | ---: | ---: |
| HLS, H.264, E-AC-3 and DVD VobSub | 28/30 | 28/30 | 66/75 |
| Direct MP4, HEVC HDR10, E-AC-3 and Blu-ray PGS | 27/29 | 29/29 | 66/74 |

The receiver confirmed start, pause, progress, resume and the seek destination
on each route. Each run stopped, released the session and closed. The second
clip started after the first runner exited. Neither test reported an output
gap under the existing capture criteria. These are sampled observations, not
a physical TV or speaker check, a test of every cue, or a full-length movie.

The strict local gate passed. The release build is 147,569,164 bytes and
passed local code-signature verification. Publication, public signatures
and a native update remain separate steps.
