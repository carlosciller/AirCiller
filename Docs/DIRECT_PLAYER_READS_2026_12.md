# Direct MP4: local player reads, December 2026

**Decision.** Keep validating the actual HTTP URL. Once that succeeds,
use the same prepared file for the Mac's paused player if its duration
and selected subtitle agree. The Apple TV still gets the HTTP URL. This
saves local work; it has not been shown to start playback faster.

## Why this changed

The [initial experiment](LIBRARY_REVIEW_2026_12.md#why-the-mac-reads-a-paused-mp4)
found surprisingly large HTTP responses even with the receiver absent.
It used a low-bitrate two-hour MP4. Before shipping a file-backed local
player we needed to check the effect on larger inputs, cancellation and
the lifetime of the prepared file.

A separate local defect mattered here. After a simulated receiver stop,
error or end, the paused player could still hold an item from the old
session. A manual Stop already detached it. Terminal cleanup now detaches
the player, cancels remaining preparation and releases the session. A
later callback from a discarded session must not tear down its replacement.

## Measurements

We compared the HTTP player with the file-backed player using the same
prepared 4,343,653,350-byte MP4. It was generated locally by repeating
a 15-second synthetic sequence: 3840 × 2160 HEVC Main 10, PQ, BT.2020,
35.65 Mb/s video, E-AC-3 5.1 at 384 kb/s and one Spanish text track.
The file ran for 960.512 seconds. The 955-second resume exercised a
sample beyond the 32-bit file offset limit. The MP4 header reservation
was unchanged at 16 MiB.

The optimized Swift harness included the production preflight from
`c406c80`, the local server restricted to loopback with byte counters,
and a muted AVPlayer with external playback disabled. Each method
had three starts at zero and three resumes at 955 seconds. Order was
reversed between pairs. The assertions required an HTTP response,
a ready, paused item within 0.2 seconds of the target and a selected,
non-forced Spanish subtitle.

| Median of six observations per method | HTTP player | File player |
| --- | ---: | ---: |
| Local HTTP body bytes, decimal MB | 449.4 | 5.2 |
| Process CPU time | 700 ms | 244 ms |
| Simulated handoff | 24.6 ms | 27.2 ms |
| Local player ready | 304.5 ms | 291.7 ms |

The counters include overlapping responses through 350 ms after the
player was ready. They exclude local file reads, OS services and receiver
traffic. Process time does not measure total energy or CPU time in other
processes. These are small paired samples, not startup targets or a
measurement of first picture or sound. A separate shorter test found
no reliable reason to reduce the preferred forward buffer.

## Failure and lifetime checks

- The HTTP asset must load and pass the normal duration and subtitle
  checks. A valid local file cannot rescue a rejected HTTP URL.
- The file check runs alongside the HTTP check. A missing file, an
  unreadable asset or disagreement on duration, subtitle language or
  forced status keeps the validated HTTP player. Cancellation must
  discard both results.
- With a synthetic selected secondary audio stream and external WebVTT,
  range checks returned the expected MP4 bytes even after evicting the
  cache entry during the session. Packet comparisons and cues at the
  end of the track matched the expected output. The session owns its
  prepared path independently of cache retention.
- Stop, receiver stop, playback error and end detached the item on both
  local routes. The HLS player does not use this new file choice.

The selection and terminal regressions run in the
[coordinator fixture](../Tests/DirectStartupCancellationCheck.swift).
Do not repeat the large-file experiment on every build. A change to this
decision, the HTTP server or file lifetime is a reason to revisit it.

## Receiver boundary

These measurements did not use an Apple TV. Combine the pending direct
MP4 check with the [existing HDR10 and track cases](LIBRARY_REVIEW_2026_12.md#what-remains-unverified):
choose the alternate audio, start from the beginning with captions,
stop and resume. Confirm the selected sound, subtitle, video and position
on the receiver. No new HLS packaging case follows from this optimization.

