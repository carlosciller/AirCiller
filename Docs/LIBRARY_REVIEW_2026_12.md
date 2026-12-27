# Library and playback review, 26 December 2026

This working branch starts at 0.20.1. The full local suite passed at
`6218151`, including Swift 6 with warnings as errors, isolated coordinator
tests, packaging and signature checks on the ad hoc build. The local
app measured 147,416,668 bytes against a 165,000,000-byte limit.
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

## Native playback preparation

A background-only test app used generated 12-second clips, the bundled
FFmpeg tools and a server bound to the Mac's loopback interface. The
test redirected caches and session directories to disposable storage,
supplied a synthetic receiver and stopped at the AirPlay command. It
used no live device, credentials, microphone or camera.

On H.264 SDR, AVPlayer selected the Spanish WebVTT over an English SRT.
The second caption covered the interval from 5.000 to 7.300 seconds
across a six-second segment boundary in the completed HLS package.

The HEVC Main 10 test exposed a different failure. The direct MP4 had
both mastering-display and content-light boxes, but the video samples
lacked the corresponding static messages. The earlier build refused
the file. [Apple's HDR10 file guidance, page 6](https://developer.apple.com/av-foundation/High-Dynamic-Range-Metadata-for-Apple-Devices.pdf#page=6)
describes the boxes as a valid way to carry that information.

The direct path still tries the original HEVC metadata first. For
non-Dolby Vision HDR10 only, it can also recognize a complete `mdcv` and
`clli` pair on the same referenced `hvc1` entry with BT.2020/PQ color.
It does not synthesize missing values or alter a valid boxed file.
Fixtures cover 32- and 64-bit chunk offsets, a file with both representations
and 15 rejection cases. The HLS packager and Dolby Vision policy did not change.

The corrected MP4 had matching input and output hashes for HEVC and
E-AC-3 packets, retained both sets of HDR values and carried both Spanish
cues as one text track. AVPlayer offered two options with the same
track ID: full and forced-only. The full option was selected. An earlier
test had expected one option; checking the asset's tracks separately
explains that result. No second subtitle track was present.

### Audio selection and cache reuse

A second fixture on each route offered Spanish DTS, Spanish stereo and
5.1 E-AC-3, and English E-AC-3. Play waited for a choice. Only the two
Spanish alternatives were offered. The prepared audio matched the
chosen input's compressed packets in all five cases on each route:

1. Select the second alternative (5.1).
2. Start over from Recents.
3. Replace the external VTT with a new one of the same size, then restart.
4. Switch to stereo.
5. Switch back to 5.1.

The updated caption was present on both routes. HLS reused its audio
and video base when only the text changed. A separate direct MP4 check
compared file identities while keeping descriptors open to avoid inode
reuse. Restart reused the prepared file. Replacing the VTT while preserving
its name, size and modification date produced a new MP4 with the new
caption. Restart then reused that version.

A first Off check on a temporary path spelled two different ways stopped
reuse but left entries behind. An eight-byte fixture isolated this to
creating a previously absent cache below a noncanonical temporary root.
The standard cache location on the test Mac had no such alias. Using the
Settings action on a stable disposable root cleared the retained bytes
and the following playback did not repopulate it. No change was made to
cache deletion safeguards.

These are local results with blank video and silent tracks. They do not
establish picture quality, speaker routing or television subtitle rendering.

### One minute with identifiable sound and picture

A separate 60-second Main 10 test clip has six color bars, a moving
marker, a clock and five Spanish WebVTT cues. It carries HDR10 metadata
in the container. The unchanged frame analyzer read the clock and
recognized the bars in seven frames decoded from the source, including
the last frame. An earlier layout had put the bars outside the sampled
area and split the clock label from its digits. Only the fixture changed.

The four source tracks use different tones: Spanish DTS at 330 Hz,
Spanish E-AC-3 stereo at 440 Hz, Spanish E-AC-3 5.1 at 880 Hz and
English E-AC-3 at 1,100 Hz. The unattended fixture probe accepts a
single-track MP4 control and rejects the DTS default in the MKV, as
expected. The coordinator test makes the choice explicitly.

Starting from the MKV, the coordinator offered the two Spanish E-AC-3
tracks. Selecting 5.1 and later starting over from Recents at a simulated
41 seconds both requested position zero. The audio and video packet
hashes matched the chosen source. AVPlayer selected the full Spanish
option. The five extracted cues matched across both attempts and the
last one ended at the prepared duration of 60.005 seconds.

On each attempt the loopback server returned the correct 32 KiB at
the beginning, middle and end of the MP4, with status 206 and the
expected byte ranges. These were scripted reads, not receiver requests.
The source pattern, measured tones and extracted text do not prove
that a television will render them.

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

### Why the Mac reads a paused MP4

The direct route checks the HTTP URL, duration and subtitle group, then
gives that same URL to a paused local AVPlayer. A loopback experiment
counted response bodies at the server's send-completion callbacks,
including overlapping requests. It used the real server with a loopback
restriction and counters, and a standalone player with external playback
and sound disabled. It did not time AirPlay.

Shrinking the 16 MiB MP4 reservation helped a one-minute example, but
the effect did not hold across lengths. On two openings from zero of
the two-hour sample, the server processed 442 to 462 MB with the original
reservation and 450 to 453 MB with an 8 MiB reservation. The audio, video
and subtitle packet hashes matched within the pair. Keep the existing
reservation.

The larger effect came from what the local player opened. A prototype
still validated the receiver URL over HTTP but let the paused player
read the same prepared file directly. Validating the two inputs in
sequence added work before handoff. A second version checked them in
parallel. Both methods below used the same two-hour, 482 MB synthetic
MP4, three starts from zero and two resumes at the midpoint per method.
These are medians, with MB in decimal units.

| Local measurement | HTTP player | File player, parallel checks |
| --- | ---: | ---: |
| HTTP response bodies on the Mac | 465.0 MB | 12.1 MB |
| Test process CPU time | 847 ms | 285 ms |
| Time to the simulated handoff | 38.2 ms | 39.2 ms |

The observation window ended 350 ms after the player was ready at the
requested position. The local file reads are not part of the HTTP count.
The sample repeats one minute of low-bitrate video and uses 5.1 E-AC-3
and text subtitles. This is not a measure of disk reads, Wi-Fi traffic,
system energy or time to first picture. Both methods selected full
Spanish subtitles and paused at the expected position.

This prototype was not part of the reviewed build. The
[follow-up](DIRECT_PLAYER_READS_2026_12.md) covers the higher-bitrate
measurement, lifetime checks and the subsequent implementation. There
is no demonstrated startup gain.

## What remains unverified

**Follow-up, 27 December:** The two receiver cases described below were
subsequently [checked with digital capture for 0.20.2](RELEASE_0.20.2.md).
The items below record the scope at the time of this local review.

- An inactive window showed the action labels and layout in English and
  Spanish. It cannot prove the keyboard focus ring, material contrast or a
  physical trackpad gesture.
- Follow [Testing](../TESTING.md) for the affected controls. For direct
  MP4 use a short HDR10 clip with boxed metadata, identifiable picture
  and sound, an external WebVTT and two same-language audio alternatives.
  Confirm the chosen mix and full subtitles survive Play from Beginning.
  Local metadata checks cannot confirm the display's HDR mode.
- For HLS, check two quick seeks and Stop while a request is pending.
  Resume at the last confirmed position. Use a short episode pair to
  check natural advance with an explicitly approved conversion and
  verify the grant ends at Stop. No full codec sweep is called for.
- The [rollback check](INTERRUPTED_SEEK_AND_LIBRARY_ROLLBACK.md#package-and-library-round-trip)
  separates signature and library evidence from launching an older app.
