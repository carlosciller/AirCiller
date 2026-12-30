# Architecture

AirCiller consists of a native macOS application, bundled media tools and an
on-demand Python helper for AirPlay 2. The playback server and media helper live
only for the app's active work. The optional private-control service below has a
separate lifecycle; it never serves media.

Local certificate-signed builds also embed an on-demand, read-only
[credential service](Docs/CREDENTIAL_SERVICE.md). It authenticates XPC callers
and keeps its executable unchanged across app rebuilds. It shares the existing
AirPlay Keychain store and has no network listener or permanent background
registration. Public ad hoc builds retain the original direct Keychain implementation.

## Main flow

Movie admission stores compatible inputs in Playlist before analysis. Folder
imports use a cancellable, on-demand scanner and persist season membership,
order, expansion, watched status and progress. Adding inputs preserves an active
analysis, preparation or playback session. See
[library behavior](Docs/LIBRARY_SEASONS.md).

1. `MediaProbeService` uses `ffprobe` to inspect the container, video, audio,
   subtitles and chapters. Each selected JSON response is limited to 16 MiB,
   independently of movie size. An oversized response stops the probe; the
   parser never decodes a truncated tail. For transport streams, bandwidth
   diagnostics subtract the container start time before grouping packets
   into six-second windows. This leaves playback and subtitle timing alone.
2. `StreamCoordinator` selects a preparation path and enforces the chosen audio
   policy without modifying the original file. Required audio conversion is an
   explicit user choice.
3. `LocalHTTPServer` exposes the complete prepared result temporarily on the
   local network, using HTTP ranges and a random session path.
4. `AirPlayController` starts `airplay_helper.py`, which authenticates with the
   Apple TV and controls the AirPlay 2 queue through pyatv.
5. Receiver events update playback state, position, completion and the Mac's
   Now Playing information. Receiver status is distinct from observed output;
   it does not guarantee title/artwork on the iPhone's Apple TV-owned card.

## Media paths

| Path | Use | Invariant |
| --- | --- | --- |
| Direct MP4 | HDR/Dolby Vision with selected subtitles | Encoded video is copied; subtitles remain selectable |
| HLS/fMP4 VOD | SDR, with or without WebVTT; HDR without selected subtitles | Every playlist is finalized before playback starts; encoded video is copied |

SDR HLS has separate video and audio renditions. HDR HLS remains multiplexed.
The paths share discovery, controls and the HTTP server, but retain independent
packagers and path-specific validation. A single delivery must not change both
packagers; shared control/server changes require assessing effects on both.

`HLSPreparationService` owns HLS preparation. It joins concurrent base packaging
and text extraction before segmenting subtitles against the finalized timeline.
Bitmap OCR runs after packaging. `StreamCoordinator` owns cancellation, temporary
serving, receiver startup and the local per-attempt timing trace.

### What a request means

The startup check requires the AirPlay start handshake and an opened HTTP GET.
The Mac's own preflight can cause the GET. The historical HLS trace names
`receiverRequest` and `receiverMediaRequest` refer to that joint condition.

Technical Details and exported diagnostics separately distinguish requests
from the selected destination address. Each reported time is the first
successful open and seek for that file class, in milliseconds since the first
GET opened a file for **any** client. This precedes sending the response.
Playlists, initialization files, audio, subtitles, numbered video segments and
the direct MP4 are distinct. A range of the MP4 may cover metadata only.
No address, URL or media name is stored in this summary. Missing or shared
addresses do not identify a destination request. Stop retains the last
attempt until a different file loads or another preparation begins.

An HTTP message ends independently of the connection lifetime. In particular,
a keep-alive response must finish even when the file is empty. Otherwise a
following HEAD or error reply that closes the connection can stall behind it.

## Audio and presentation clocks

Keep Original is the default. Compatible audio is copied; an unsupported track
requires a choice before audio conversion. E-AC-3 and stereo AAC outputs are
lossy. The explicit lossless FLAC option accepts eligible PCM/LPCM and TrueHD
tracks on HLS with manual audio adjustment at zero. It preserves channel-based
samples, not Atmos objects. DTS-HD MA lossless preparation is not enabled.
Exact precision, rate and layout limits belong in
[Compatibility](COMPATIBILITY.md), with evidence in the
[audio record](Docs/AUDIO_EXPANSION.md).

TrueHD-to-FLAC preparation uses standard FLAC block sizes and strict decoder
diagnostic handling. It rejects decoder warnings/errors outside the precisely
qualified muxer exception; process exit success alone does not establish clean
decoding. Cached TrueHD output uses its own preparation-policy version.

Adjusted SDR HLS uses a shared presentation clock and complete leading/trailing
intervals. Delaying audio retains the opening video and its delayed audio tail.
Advancing audio holds the first encoded video frame while retaining the leading
audio. Video is not encoded or discarded. `HLSAudioTimeline` finalizes rendition
intervals, GAP entries and `HLSAudioTimelineInfo` before cache admission and
subtitle segmentation. Ordinary zero-adjustment HLS and the direct MP4 clock
policy remain separate. See the [timing record](Docs/HLS_AUDIO_TIMING.md).

`MoviePlaybackTimeline` maps between two clocks:

- The original movie clock is used for saved progress, history and chapter positions.
- The prepared presentation clock is used for the receiver, active duration and slider.

`StreamCoordinator` translates resume/chapter requests into presentation time
and restores source time during cleanup. A local Stop acknowledgement must not
republish the retired presentation position. A receiver-initiated Stop publishes
its final position before cleanup. Subtitle adjustment remains independent and
is mapped onto the finalized video timeline.

## Preparation cache and ownership

`PreparedMediaCache` retains immutable base video/audio and the adjusted timeline
metadata needed to interpret them. Each session receives independent playlist
and timeline-metadata copies; shared media fragments stay immutable. Selected
subtitles are finalized for the session, not stored as part of the base package.

Cache identity includes the source, selected audio/output, adjustment and pinned
engine/preparation policy. Invalid or obsolete packages are not reused.
Stop detaches the player and server immediately. A replacement gets a new
directory while cancelled preparation joins its children. Only then can a
serial utility queue remove the old session, off the main thread. Exit gives
queued removals up to two seconds, without waiting on the main actor for a
producer that could itself need that actor to finish.
The session owner locks its temporary directory before making it visible to
cleanup. The regular and test apps share a temporary root. Both skip locked
sessions without waiting; a process exit releases the lock, so the next
cleanup can reclaim abandoned files. Older versions do not take locks. While
another copy of either app is running, cleanup skips legacy session names.
The directories below the system cache location must be real directories,
including their app-owned parent. Bitmap OCR reuses only complete captions
from a regular file with a single link, at least as recent as its source data,
including both parts of a DVD subtitle pair. If storage is unavailable, the
current session keeps the recognized text in memory. An explicit subtitle
download still has to save a real file before it can be selected.
See the [startup record](Docs/STARTUP_OPTIMIZATION.md) for the original cache
design and the audio/timing records for subsequent policy changes.

The direct MP4 route can retain its finalized file in the same cache and budget.
Its identity includes exact mux settings, external subtitle dependencies and
recognized bitmap text. A hit skips muxing and HDR injection, but still passes
the usual probe and HTTP/AVPlayer checks. Admission follows those player checks.
[DirectPlayerPreflight](Sources/DirectPlayerPreflight.swift) validates the
HTTP asset and checks the local file in parallel. The paused Mac player
uses the file only if duration and selected subtitle metadata agree.
A failed HTTP check is fatal even if the file is readable. The receiver
always uses the HTTP URL. Terminal cleanup detaches the player before
the session files are released.
Changing direct subtitles requires a different entry; HLS still reuses its base
independently of subtitles. Settings Off, size reporting, eviction and Clear
cover both routes. The historical `PreparedHLS` directory and preference key
are retained to preserve existing data and limits.

## Boundaries

- Swift/AppKit/SwiftUI: interface, state, preparation coordination and local server.
- FFmpeg/ffprobe: inspection, remuxing and explicitly selected audio conversion.
  A pinned build is bundled with each release; video is not transcoded.
- CPython and locked Python packages: the AirPlay 2 bridge. The build fetches
  verified runtime archives and bundles the tested result.
- Apple Vision: local, on-demand OCR for PGS and VobSub; no remote OCR service.
- Sparkle and optional OpenSubtitles requests: application updates and explicitly
  requested subtitle searches/downloads, not a cloud library or telemetry service.

## State and data

Playlist, season metadata, watched state, saved positions and history are stored
in `UserDefaults`. AirPlay and OpenSubtitles credentials have their established
Keychain stores. Legacy movie entries remain readable without optional season
fields. Prepared-media, downloaded-subtitle and OCR caches remain on the Mac.
Original media is not modified. See [Privacy](PRIVACY.md) for data and network
boundaries and [Distribution](DISTRIBUTION.md) for packaging and update ownership.

## Optional private control

An explicitly provisioned relay receives bounded commands through a private
ChatGPT tunnel. AirCiller polls it over pinned HTTPS and authenticates encrypted
commands before dispatch to its existing coordinator. Transport identity must
match the authenticated operation before any mutation. Retries reuse an operation
ID; changed arguments or a retired session are rejected. Receiver observations
retain their own timestamp and optional position, separate from the UI clock and
command acknowledgements.

A separate opt-in lifecycle agent can launch and normally quit the fixed installed
AirCiller bundle. It cannot execute arbitrary commands, wake the computer or unlock
the user session. Its status queries remain live without consuming the bounded
mutation ledger. These agents are not installed by building the app. Their
configuration, removal procedure and candidate-specific evidence are in
[Private control](Docs/PRIVATE_REMOTE_CONTROL.md).

During automatic playlist transitions, a short-lived power assertion spans the
gap between playback sessions, analysis and a pending audio decision. Equivalent
audio conversion consent belongs to that playlist session; Stop or an unrelated
explicit playback choice clears it. A cancelled authorization releases its own
transition assertion, never one belonging to a newer session.
