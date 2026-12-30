# Playback compatibility

If you can choose between files, start with **H.264 or HEVC video** and
**AAC, AC-3 or E-AC-3 audio**. A filename can suggest a format, but the
tracks inside the file determine how AirCiller prepares it. The receiver,
display, speakers and network also affect what you see and hear.

[Check a format](#check-a-format) · [Choose audio](#choosing-the-soundtrack) ·
[Add subtitles](#subtitle-appearance) · [Find a missing movie](#if-a-drive-goes-offline)

## Check a format

If AirCiller reports **Unsupported Video Format**, check the video track.
An MKV can contain HEVC or AV1. AirCiller can send HEVC, but it can’t
convert AV1. Changing the audio or the AirPlay destination won’t help.
Choose **Open Another Video…** to pick a compatible copy.

This page describes the source on this branch. Check the [release notes](CHANGELOG.md)
for changes in a particular build.

| Source | AirCiller behavior |
| --- | --- |
| MKV, MP4, M4V and MOV with H.264 or HEVC | Prepares a stream without encoding the video |
| Complete, unencrypted TS, MTS and M2TS with one program | Copies compatible H.264/HEVC and original audio; no disc menus, split-recording joining or live URLs |
| HDR and Dolby Vision | Preserves compatible video and metadata. Dolby Vision Profile 8.1 has been physically tested; other profiles are not universally guaranteed |
| AAC, AC-3, E-AC-3 and ALAC | Offered as original audio; the receiver must accept the channel layout and profile |
| FLAC soundtracks with a preserved channel layout | Original audio in HLS/fMP4 and direct HDR MP4; stereo and 5.1 have captured Apple TV evidence |
| Atmos carried by compatible E-AC-3 | Preserves the original stream; the playback chain determines Atmos output |
| PCM/LPCM with a supported integer precision and channel layout | Explicit lossless conversion to FLAC on HLS, with manual audio timing at zero; not original-audio passthrough |
| TrueHD with supported 24-bit precision, rate and channel layout | Explicit lossless conversion to FLAC on HLS, with manual audio timing at zero; Atmos objects are not retained |
| DTS, including DTS-HD MA | Pick a compatible original track in the same language if offered. Playing the DTS track requires explicit conversion; lossless DTS-HD MA is unavailable |
| SRT, WebVTT, ASS/SSA and embedded MP4 text | Selectable text with adjustable timing |
| Embedded Blu-ray PGS and DVD VobSub, external `.sup` and `.idx`/`.sub` pairs | Your Mac reads the images as selectable text. First use takes longer and may introduce errors |

FLAC is supported as a movie soundtrack, not as a standalone music-file player. The current packager cannot retain some channel-mask overrides, such as a rear-channel `5.1` layout that becomes `5.1(side)` in fMP4. AirCiller explains the limitation and requires another track or explicit conversion approval. The [FLAC validation record](Docs/FLAC_AUDIO.md) lists tested cases and remaining limits.

## Choosing the soundtrack

**Use Without Converting** selects an existing track. A film can have more
than one in the same language, including a commentary. Check the track
number, title and channel layout before choosing. AirCiller does not pick
an alternative for you. **In Use** means the current original already
matches all the proposed settings. Use Cancel to keep playing it. If you also
change subtitles or timing, you can still apply that edit with the same audio.

**Convert to E-AC-3** changes the selected audio for playback. It is lossy,
supports up to 5.1 channels and leaves the original file alone. Approval
can carry over to equivalent episodes in the same session. Stop ends that
permission. A track change during playback stays pending while you decide;
Cancel keeps the current audio, subtitles and timing.

**Play from Beginning** reuses the tracks and timing you applied to the
same open file. If a track needs conversion, starting over requires
a new decision. Replacing the source file requires fresh analysis.
See the [restart and episode checks](Docs/RELEASE_0.20.2.md).

## If a drive goes offline

For an unavailable movie in Playlist, reconnect the drive and choose
**Retry**, or use **Locate File…** to point to a moved copy. If the file
has changed, choose **Analyze Again** to see its current tracks before
playing. Playing the item from the list also runs a fresh analysis when
needed.

Changing tracks requires the source video. If AirCiller already has a
prepared copy playing and it can’t find the source, it leaves that session
alone. Reconnect the drive and apply the change again. If you replaced the
video, stop playback and reopen it.

## Subtitle appearance

Add an external subtitle in **Audio & Subtitles**, or put it next to the movie.
For `Film.mkv`, try `Film.es.vtt`, `Film.en.sdh.srt` or `Film.ja.ass`. When
`Film 2.mp4` is in the same folder, `Film 2.es.srt` belongs to the sequel.
For a different name, use **Subtitle Options > Add File…**

If a subtitle goes missing before you play the movie or apply changes, restore the subtitle or
select another track. For a download removed from the cache, download it
again. You can also choose Off. AirCiller won’t silently switch to a
different language or remove the subtitles to get past a missing file.

**What you’ll see.** HLS streaming retains basic ASS/SSA formatting, alignment and positioning in WebVTT. Karaoke, animation, drawings and elaborate effects are simplified. The direct HDR MP4 route uses simpler styling. Apple TV controls the final presentation.

Local text recognition (OCR) keeps timing and approximate position, but does not reproduce the original bitmap or guarantee perfect text. Nothing is burned into the video.

Missing bitmap-subtitle language labels can be identified locally from the recognized text. Declared languages are preserved. Short or uncertain text stays undetermined and may not enable automatically on Apple TV.

VobSub needs a matching `.idx` and `.sub` in the same folder. Pick either
file to add all populated tracks. If you replace the index, add it again.
If the selected track has changed, choose another track or turn subtitles
off before adding the new pair.

The supported index is VobSub v7 with a valid canvas and palette, up to
4 MiB for the index and 256 MiB for its bitmap companion. A text-format
`.sub` file is not a VobSub bitmap. See the
[external VobSub validation](Docs/EXTERNAL_VOBSUB.md).

## HDR10 with subtitles

For HDR10 in a direct MP4, AirCiller also recognizes mastering-display
and content-light metadata in the video track's header. Some files
carry both values there instead of repeating them in the video. The
[local check](Docs/LIBRARY_REVIEW_2026_12.md#native-playback-preparation)
covers preparation and track selection. Apple TV output for this case is
still unverified. Dolby Vision and HLS use their existing checks.

## Audio conversion and synchronization

**Keep Original** is the default. Converting to FLAC keeps supported audio
samples but changes the format. You need HLS streaming and a manual audio
adjustment of zero. HDR with subtitles uses direct MP4, so you can’t choose
FLAC conversion in that case.

- **PCM to FLAC:** choose a 16- or 24-bit integer PCM or Blu-ray LPCM
  track with a known mono, stereo, `5.1(side)` or `7.1` layout. Rear-channel
  5.1, unknown layouts and 20-bit LPCM aren’t supported.

- **TrueHD to FLAC:** the track must
  declare 24-bit precision, a matching mono, stereo, `5.1(side)` or `7.1` layout,
  and a native sample rate of 44.1, 48, 88.2, 96, 176.4 or 192 kHz. Unknown
  precision or speaker labels and other rates are rejected; 16-bit TrueHD is
  unverified. Conversion preserves the decoded channel samples, rate and layout,
  but does not retain Atmos objects. Direct HDR MP4 with subtitles is outside
  this route. Local conservation, cache and damaged-input checks passed; sampled
  Apple TV output covers stereo and 5.1(side) SDR, and stereo HDR-source playback.
  Those captures do not certify physical speaker routing or HDR rendering.
  See the [audio validation record](Docs/AUDIO_EXPANSION.md).
- **SDR HLS audio timing:** the repair retains the complete opening and audio
  tail. A positive adjustment delays audio; a negative adjustment holds the
  first video frame while the leading audio plays. The presentation includes
  that extra time. Local conservation, receiver-control and bounded digital-output
  checks passed, including Stop/replay and adjustment changes. Subtitle timing stays
  independent. See the [timing investigation](Docs/HLS_AUDIO_TIMING.md).

DTS-HD MA lossless preparation remains blocked: damaged extensions can decode
without an error while returning different samples. DTS-core output is not
accepted as a lossless substitute.

## Other limits

Skip Intro and Skip Recap require explicit, valid chapter labels in the file.
Generic Chapter N labels, ambiguous/overlapping intervals and missing markers
do not qualify. The actions are manual and use the exact marked end; no online
markers or assumed intro lengths are used. [Supported labels and checks](Docs/CHAPTER_SKIPS.md).

- Manual SDR audio adjustments are limited to five seconds in either direction. Lossless FLAC conversion requires zero manual adjustment.
- No video transcoder: unsupported codecs such as AV1, VP9 and MPEG-2 are not converted.
- No DCP packages, DVD/Blu-ray menus, disc navigation or encrypted media.
- Preparation can require substantial temporary disk space. Storage controls are in Settings.
- iPhone Remote control works, but title and artwork on the Apple TV-owned Lock Screen card are not reliable.
- OpenSubtitles has its own API key, account requirements and download limits.

See [recorded playback checks](TESTING.md) and [planned compatibility work](ROADMAP.md).

The [TS/MTS/M2TS validation record](Docs/TRANSPORT_STREAMS.md) covers copy-only preparation, four Apple TV output cases and the separate embedded PGS corrections. General Dolby Vision signaling from transport streams is not established by these tests.
