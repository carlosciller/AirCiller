# Release notes

[Download the latest release](https://github.com/carlosciller/AirCiller/releases/latest) · [Check current compatibility](COMPATIBILITY.md) · [How we test playback](TESTING.md)

Each entry describes that version when it shipped. Dates use the publication
day in Madrid. Follow the version link below each entry for its downloads.
On 30 December 2026 we revised the wording and corrected the date listed
for 0.19.5. GitHub publication dates, downloads and signed update notes are unchanged.

## 0.20.5 (30 December 2026)

Playlist and Recents now show **Last Train** above **2022 · 4K · WEB** for a file named `Last.Train.2022.2160p.4K.WEB.x265`. The second line also shows where you stopped. If the name identifies a Criterion edition, you’ll see Criterion in place of the source.

Right-click a title and choose **Copy Filename** to get the full name and extension. AirCiller leaves the file alone.

**Audio & Subtitles** appears when you open a video. Hide it once and it stays hidden as you switch movies.

[Release 0.20.5](https://github.com/carlosciller/AirCiller/releases/tag/v0.20.5)

## 0.20.4 (30 December 2026)

Have two copies of a movie? Playlist now shows the year, resolution and source when it recognizes them in the filename. Open **Playback Information > File and Tracks** for the original name, size, bitrate and video profile. The source and release group come from the name. Once you open the file, the measured resolution takes precedence.

- Start another movie while AirCiller removes temporary files. **Settings > Storage** shows those files alongside cached movies and subtitles.
- Checking a movie’s tracks without playing it leaves your saved position alone.
- If AirPlay disconnects, the clock stops. You’ll see when a receiver rejects a command or accepts a code without confirming access.
- Selecting DVD or Blu-ray subtitles checks for changes to the source. If the Mac can’t save the recognized text, you can still use it now.
- When you add several folders, the count includes all of them. AirCiller skips episode samples it can match to full episodes.

[What changed and how we checked it](https://github.com/carlosciller/AirCiller/blob/v0.20.4/Docs/MAINTENANCE_2026_12.md)

[Release 0.20.4](https://github.com/carlosciller/AirCiller/releases/tag/v0.20.4)

## 0.20.3 (27 December 2026)

On a new Mac, AirCiller keeps up to **8 GB** of prepared movies. Choose a different limit in **Settings > Storage**. Lower it to remove the least recently used copies first. Your original files and any limit you already set, including Off, stay as they were.

DVD subtitles can be ready sooner on macOS 15 or later with at least eight active CPU cores and 16 GB of memory. If a saved DVD or Blu-ray track has fewer captions than expected, select it again to rebuild the text from the images.

[Storage options and subtitle checks](https://github.com/carlosciller/AirCiller/blob/v0.20.3/Docs/RELEASE_0.20.3.md)

[Release 0.20.3](https://github.com/carlosciller/AirCiller/releases/tag/v0.20.3)

## 0.20.2 (27 December 2026)

Choose **Play from Beginning** in Playlist or Recents to restart a movie with the tracks and timing you applied. If you try another soundtrack during playback and cancel conversion, the current one keeps playing.

- Press **Play** once while the file opens. A second press won’t restart preparation.
- Stop before Apple TV confirms a skip and you’ll resume at the last confirmed position in Playlist, Recents or **Continue Season**.
- Drop a season and one of its episodes together. The episode appears just once, inside the season.
- You can select an external WebVTT file again. Direct MP4 playback now identifies `Movie.es.vtt` as Spanish.
- You can approve conversion for equivalent episodes in the same session. **Stop** ends that permission.

[Playback checks and limits](https://github.com/carlosciller/AirCiller/blob/v0.20.2/Docs/RELEASE_0.20.2.md)

[Release 0.20.2](https://github.com/carlosciller/AirCiller/releases/tag/v0.20.2)

## 0.20.1 (25 December 2026)

Collapse a season to see which episode is playing or paused. Playlist gives titles more space. Recents marks the current item and shows a progress bar only for partly watched titles.

- Drag an episode or use **Move Up** and **Move Down** without moving a movie between episodes. The list scrolls with the row and no longer reloads each time AirCiller saves your position.
- Remove a movie beside a collapsed season and the folder stays selected instead of a hidden episode. Press **⌘Z** to restore the movie.

[Using Playlist and Recents](https://github.com/carlosciller/AirCiller/blob/v0.20.1/Docs/LIBRARY_SEASONS.md)

[Release 0.20.1](https://github.com/carlosciller/AirCiller/releases/tag/v0.20.1)

## 0.20.0 (21 December 2026)

Drop a movie folder into Playlist to add the movie on its own. Names like `Season 1` or `S01E01` still start a season with one episode. Drop the folder again to add episodes in your existing order. To split an older group, right-click it and choose **Ungroup**.

- Import messages distinguish empty folders, folders with no new videos and folders AirCiller can’t read.
- Press **Delete** or use the shortcut menu to remove a title. Use **Playlist > Clear Playlist** for the whole list. You can undo either action.
- Find audio and subtitles together at the top of the panel. Click a heading for timing and other options.
- The connection summary stays visible as you scroll through **Technical Details**. Preparation shows progress in place of a changing estimate.
- Connection errors name the receiver and suggest a next step. After an interrupted skip, resume at the last confirmed position or, if none came through, where you started.

The yellow app icon now has a wider screen and a white beam.

[How AirCiller groups episodes](https://github.com/carlosciller/AirCiller/blob/v0.20.0/Docs/LIBRARY_SEASONS.md)

[Release 0.20.0](https://github.com/carlosciller/AirCiller/releases/tag/v0.20.0)

## 0.19.6 (23 November 2026)

The first time you select a Blu-ray subtitle track (PGS), AirCiller prepares it faster on macOS 15 or later with at least eight active CPU cores and 16 GB of memory. There’s nothing to turn on.

Other Macs and DVD subtitles (VobSub) keep the previous behavior. Recognition settings, timing and original files stay the same.

[Release 0.19.6](https://github.com/carlosciller/AirCiller/releases/tag/v0.19.6)

## 0.19.5 (23 November 2026)

If AirCiller can’t find your Apple TV, try the search again without pressing **Play** a second time. Choose a receiver in the playback panel if several appear.

You can now tell when AirCiller is searching and when it’s preparing the movie. Cancel or open another movie to stop the pending start.

[Release 0.19.5](https://github.com/carlosciller/AirCiller/releases/tag/v0.19.5)

## 0.19.4 (20 November 2026)

Press **Play** once while AirCiller looks for your Apple TV. If several receivers appear and none is selected, choose one in the toolbar. Press **Stop** or open another movie to cancel.

When a DTS track needs conversion, the prompt lists every compatible original track in the same language by number, name and format. You choose the track. Opening the prompt neither changes it nor approves conversion.

[Release 0.19.4](https://github.com/carlosciller/AirCiller/releases/tag/v0.19.4)

## 0.19.3 (19 November 2026)

If a DTS soundtrack needs conversion, look for a compatible track in the same language in the prompt. Choose it to hear that track unchanged. AirCiller won’t switch for you. A movie with only DTS-HD MA audio still needs conversion.

Some HEVC movies failed to open because a file information entry was empty. AirCiller now skips that entry and reads the rest.

[Compatibility and checks](https://github.com/carlosciller/AirCiller/blob/v0.19.3/TESTING.md)

[Release 0.19.3](https://github.com/carlosciller/AirCiller/releases/tag/v0.19.3)

## 0.19.2 (10 November 2026)

Reopen a movie with the same file and tracks and AirCiller can reuse its prepared direct MP4. This saves work on the Mac. It doesn’t shorten the time Apple TV itself needs to start.

- **Settings > Storage** now controls both direct MP4 and HLS copies. They share one limit. Clearing or turning off the cache affects both.
- AirCiller does less work to inspect large attachments and compresses subtitle images faster without losing detail before reading the text.
- The final image subtitle now appears even if the track has no signal to clear it.
- Sending the same tracks or timing again through private control no longer interrupts playback.

Formats and media engines are unchanged. AirCiller may still have trouble finding a receiver intermittently.

[Scope and validation](https://github.com/carlosciller/AirCiller/blob/v0.19.2/Docs/RELEASE_0.19.2.md)

[Release 0.19.2](https://github.com/carlosciller/AirCiller/releases/tag/v0.19.2)

## 0.19.1 (5 November 2026)

AirCiller’s list of trusted certificates for secure connections no longer includes two emSign roots. You don’t need to change any settings. Playback, supported formats and media engines are unchanged.

[Scope and validation](https://github.com/carlosciller/AirCiller/blob/v0.19.1/Docs/RELEASE_0.19.1.md)

[Release 0.19.1](https://github.com/carlosciller/AirCiller/releases/tag/v0.19.1)

## 0.19.0 (2 November 2026)

Select a season and choose **Continue Season** to resume the next unwatched episode in your Playlist order. You’ll see its saved position first. A finished season stays complete until you choose an episode to replay.

- **Skip Intro** and **Skip Recap** jump to the end of a valid chapter explicitly named for that purpose. Chapter numbers alone don’t enable these buttons.
- Recognized episode names are shorter. Right-click and choose **Edit Display Name** to correct or reset one. You can undo the edit. The original filename stays visible in the details and unchanged on disk.
- **Playback Information** separates the source format, your choices, what the Mac finished converting and what the receiver reported. You can scroll through long details. They can’t confirm the HDMI signal or what your screen and speakers reproduced.

Formats, engines and media preparation are unchanged.

[Scope and validation](https://github.com/carlosciller/AirCiller/blob/v0.19.0/Docs/RELEASE_0.19.0.md)

[Release 0.19.0](https://github.com/carlosciller/AirCiller/releases/tag/v0.19.0)

## 0.18.4 (30 October 2026)

Choose a second subtitle language in **Settings > Playback**. For example, try Spanish first and use English if no Spanish track matches your preference. This applies the next time you open a movie. It won’t change the current track or turn automatic subtitles back on.

After **Stop** or a playback change, AirCiller now waits for the previous AirPlay helper to close before starting another. A cancelled start stays cancelled. This prevents overlap, but other receiver timeouts may have different causes. Formats, media engines and preparation are unchanged.

[Scope and validation](https://github.com/carlosciller/AirCiller/blob/v0.18.4/Docs/RELEASE_0.18.4.md)

[Release 0.18.4](https://github.com/carlosciller/AirCiller/releases/tag/v0.18.4)

## 0.18.3 (28 October 2026)

If AirCiller can’t read a saved list, it keeps the data. Open the recovery notice and choose a dated copy or start that list empty. Recover Playlist, Recents and seasons separately. Your movies stay on disk.

**Before you restore:** copies are made at startup or when you refresh them. They may lack newer progress. Oversized or unreadable archives need manual inspection because recovery storage is limited.

Adding a duplicate now explains why nothing changed. Import counts include individual files added alongside a season. Formats and playback engines are unchanged.

[Recovery details and checks](https://github.com/carlosciller/AirCiller/blob/v0.18.3/Docs/LIBRARY_RELIABILITY_REVIEW.md)

[Release 0.18.3](https://github.com/carlosciller/AirCiller/releases/tag/v0.18.3)

## 0.18.2 (28 October 2026)

If you press **Play** while AirCiller is still checking bitrate, it now stops that check before preparing a direct MP4. The two tasks no longer compete to read the file. Finished results stay available.

Cancelling closes the analysis process and its readers before you retry or switch movies. Playback information tells you whether a peak bitrate was measured, estimated or unavailable.

Local preparation took less time on a large HDR sample. The saving depends on the file and whether analysis is still running. We didn’t establish a reduction in time to first picture. Quality, formats and engines are unchanged.

[Measurement and validation](https://github.com/carlosciller/AirCiller/blob/v0.18.2/Docs/REVIEW_2026_10_28.md)

[Release 0.18.2](https://github.com/carlosciller/AirCiller/releases/tag/v0.18.2)

## 0.18.1 (23 October 2026)

AirCiller takes up about 7.5 MB less space. We removed unused Python package installers and kept everything needed for playback. You don’t need to download anything else.

The build now verifies the updated installer before using it. Playback formats and requirements are unchanged.

[Maintenance and validation record](https://github.com/carlosciller/AirCiller/blob/v0.18.1/Docs/BUILD_PIP_MAINTENANCE.md)

[Release 0.18.1](https://github.com/carlosciller/AirCiller/releases/tag/v0.18.1)

## 0.18.0 (23 October 2026)

Some HDR movies failed to start or used too much memory when the MP4 audio came before the video. AirCiller now prepares these files without moving or re-encoding the samples.

**Watching a series**

- The Mac stays awake between episodes and while you decide whether to convert audio. You can approve conversion for equivalent episodes in this session. **Stop** ends approval.
- Adding files leaves the current movie waiting for your AirPlay or audio decision. Cancelling authorization releases the request to keep the Mac awake. A cancelled direct MP4 start can’t resume later.
- Move a season from the Playlist menu or keyboard and undo the move. Collapse a season to move selection from its episode to the folder.

**Tracks**

- If you prefer subtitles for deaf and hard-of-hearing viewers (SDH), matching text and image tracks take priority. Image tracks still need local text recognition on first use.
- If tracks change elsewhere during an edit, choose **Load Current Tracks** to see them. Converted audio no longer shows the original Atmos label or channel count.

**Optional private control**

With your own relay and credentials, a ChatGPT connector can control playback and open or close AirCiller while your Mac is awake and logged in, even with the screen locked. It can’t wake or unlock the Mac. No hosted service is included.

**Security**

AirCiller blocks subtitle service redirects that could expose credentials and checks the install destination before replacing an app. This update includes security fixes in certifi 2026.10.19 and multidict 6.9.1.

Compatible original audio stays preferred. Conversion requires your choice. Video, supported formats, FFmpeg, Python and pyatv are unchanged.

_The description was previously reorganized on 28 October 2026. The original release date and signed update notes are unchanged._

[Scope and validation](https://github.com/carlosciller/AirCiller/blob/v0.18.0/Docs/RELEASE_0.18.0.md)

[Release 0.18.0](https://github.com/carlosciller/AirCiller/releases/tag/v0.18.0)

## 0.17.3 (19 October 2026)

Skipping into the middle of a long text subtitle during HLS playback now brings the caption back. Captions with timestamps inside the WebVTT text keep their previous behavior.

- Failed connections close promptly so abandoned requests don’t use up the streaming server’s file handles during a long movie.
- **Edit > Undo** and **Redo** name watched status changes correctly. Undo while typing still edits the text independently of Playlist.
- Apply tracks or hide **Audio & Subtitles** to return keyboard focus to playback controls. Keyboard navigation follows your macOS setting.

Engines and formats are unchanged.

[Scope and validation](https://github.com/carlosciller/AirCiller/blob/v0.17.3/Docs/RELEASE_0.17.3.md)

[Release 0.17.3](https://github.com/carlosciller/AirCiller/releases/tag/v0.17.3)

## 0.17.2 (19 October 2026)

AirCiller now includes security fixes from the aiohttp 3.14.5 networking library. Formats and playback controls are unchanged.

[Release 0.17.2](https://github.com/carlosciller/AirCiller/releases/tag/v0.17.2)

## 0.17.1 (16 October 2026)

Open **AirCiller > About AirCiller** to read the notes for your version or visit the project on GitHub.

This update includes urllib3 2.8.0 security fixes for HTTP and HTTPS proxies. Generated Python caches from local tests no longer add to the download size. FFmpeg, pyatv and media formats are unchanged.

[Release 0.17.1](https://github.com/carlosciller/AirCiller/releases/tag/v0.17.1)

## 0.17.0 (15 October 2026)

Adjust sound by up to five seconds in either direction for standard dynamic range (SDR) movies. Open **Audio & Subtitles > Synchronization**. Advancing sound briefly holds the opening image. Delaying sound lets it finish after the last image. The duration includes that extra time so you don’t lose the beginning or end.

Resume positions and chapter jumps now follow the movie when you change the delay.

**Choosing audio**

When supported PCM or TrueHD audio needs conversion, the prompt explains the choice between FLAC and E-AC-3. **Keep Original** is the default. The open tracks panel reflects the choice and keeps your pending edits.

Choose **Convert to lossless FLAC** for TrueHD with known 24-bit precision, a supported native sample rate and mono, stereo, side-channel 5.1 or 7.1 sound. FLAC keeps the channel samples but loses Atmos objects. Video is copied.

FLAC requires HLS and zero manual audio adjustment. HDR with subtitles uses direct MP4, so this option is unavailable there. Lossless DTS-HD MA conversion remains unavailable. Media engines are unchanged.

[audio scope and validation](https://github.com/carlosciller/AirCiller/blob/v0.17.0/Docs/AUDIO_EXPANSION.md) · [synchronization record](https://github.com/carlosciller/AirCiller/blob/v0.17.0/Docs/HLS_AUDIO_TIMING.md)

[Release 0.17.0](https://github.com/carlosciller/AirCiller/releases/tag/v0.17.0)

## 0.16.0 (14 October 2026)

To keep the samples, rate and channels of a PCM soundtrack, choose **Audio & Subtitles > Audio Options > Convert PCM to lossless FLAC**. The video and original file stay unchanged. **Preserve original** is still the default.

- Supported: 16- or 24-bit integer PCM or Blu-ray LPCM with a known mono, stereo, side-channel 5.1 or 7.1 layout.
- FLAC needs HLS and zero manual audio adjustment. It’s unavailable for HDR or Dolby Vision with subtitles over direct MP4, rear-channel 5.1, unknown layouts and 20-bit LPCM.

**Audio & Subtitles** opens by default and stays open when you apply changes. Use the toolbar to hide or show it. Opening another movie discards unapplied selections.

Manual audio timing for SDR still has limitations. Engines are unchanged. This download has no Developer ID signature or notarization, so macOS may ask for approval on first launch.

[Supported routes, preservation checks and Apple TV validation](https://github.com/carlosciller/AirCiller/blob/v0.16.0/Docs/AUDIO_EXPANSION.md)

[Release 0.16.0](https://github.com/carlosciller/AirCiller/releases/tag/v0.16.0)

## 0.15.0 (13 October 2026)

Drop a season folder into Playlist or choose it with **Add Movie…**. Expand it to see episodes in filename order, with Episode 2 before Episode 10. Subfolders and extras join the same season. Hidden files and symbolic links are skipped.

- Drag episodes within a season or move a whole season. The line shows the new position. Keyboard commands and **Edit > Undo / Redo** also work.
- Right-click an episode or season to mark it watched or unwatched. Finishing an episode marks it watched before the next item starts. Removing a season leaves your files intact. You can undo removal.
- Individual movies join Playlist before analysis and stay there if opening or playback fails. Adding items doesn’t interrupt analysis, preparation or playback.
- Follow import progress or cancel. Drop a folder again to add only new files. AirCiller reports empty or unreadable folders and tells you when nothing is new.

Formats and engines are unchanged. Manual audio timing for SDR over HLS still has a limitation. Subtitle timing is separate.

[Library behavior and validation](https://github.com/carlosciller/AirCiller/blob/v0.15.0/Docs/LIBRARY_SEASONS.md)

[Release 0.15.0](https://github.com/carlosciller/AirCiller/releases/tag/v0.15.0)

## 0.14.1 (23 September 2026)

Use **Edit > Undo** or **Redo** after clearing Playlist or Recents, removing items or changing Playlist order. Restoring an entry keeps newer playback progress. Recents remembers up to 30 movies, including after a restart.

- **Check for Updates** becomes available when the updater is ready, except during preparation or playback.
- **Settings > Storage** explains cleanup failures and lets you retry. Refreshing the size keeps the error visible.
- AirCiller no longer mistakes a complete engine or Apple TV helper response for an incomplete one because of timing.
- **Audio & Subtitles > Synchronization** warns when manual audio timing may have no effect on SDR over HLS. This version adds the warning only.

Design, engines and formats are unchanged. Apple Shortcuts is not included.

[Scope and validation](https://github.com/carlosciller/AirCiller/blob/v0.14.1/Docs/BUGFIXES_0.14.1.md)

[Release 0.14.1](https://github.com/carlosciller/AirCiller/releases/tag/v0.14.1)

## 0.14.0 (20 September 2026)

Browse Playlist and Recents in the sidebar while the current movie keeps playing. The redesigned window shows a larger title, elapsed and total time and a central play/pause button. In smaller windows, long names wrap and chapter controls adapt.

- Open **Audio & Subtitles** for the current movie. Expand **Synchronization** for timing or **Audio Options** for output. Make an edit to enable **Apply Changes**, or choose **Cancel** to discard it.
- Use **⌘←** or **⌘→** to skip 10 seconds. Add **Option** for 30 seconds. Arrow keys alone still work in lists and controls. Playlist shortcuts are unchanged.
- **Stop** works during analysis, preparation and the wait before automatic playback. Duplicate starts are disabled during those steps and authorization.
- Clearing either list asks for confirmation. Your files stay on disk.
- OpenSubtitles now distinguishes a search failure from no matches. If a playback tool is missing, AirCiller tells you to reinstall the app.

Manual audio timing may still have no effect on SDR over HLS. Subtitle timing is separate. The icon, engines and formats are unchanged.

[Interface changes and validation](https://github.com/carlosciller/AirCiller/blob/v0.14.0/Docs/NATIVE_UI_INTEGRATION.md)

[Release 0.14.0](https://github.com/carlosciller/AirCiller/releases/tag/v0.14.0)

## 0.13.0 (13 September 2026)

Replay an HLS movie, switch subtitles or change their delay without preparing the same video and audio again. Changing the file, soundtrack or audio settings requires a new stream. Saving the first copy can take a little longer. This doesn’t affect direct HDR MP4 playback with subtitles.

Stop playback and open **Settings > Storage > Cached Movies** to see space used, change the 16 GiB default, choose **Off** or **Clear Movie Cache**. Older copies make room for new ones or a lower limit. Movies larger than the limit aren’t retained. Originals stay intact. Temporary playback files can use additional space.

- Text and ASS subtitles now prepare alongside HLS media. DVD and Blu-ray recognition is unchanged.
- Choose **Settings > Diagnostics > Export Diagnostics** to check startup stages and cache reuse.

Formats and engines are unchanged. Manual audio timing may still have no effect on SDR over HLS. Subtitle timing is separate.

[Scope, measurements and playback checks](https://github.com/carlosciller/AirCiller/blob/v0.13.0/Docs/STARTUP_OPTIMIZATION.md)

[Release 0.13.0](https://github.com/carlosciller/AirCiller/releases/tag/v0.13.0)

## 0.12.6 (9 September 2026)

Playlist and Recents now keep unavailable movies and your progress. If a drive is disconnected, reconnect it and try again. If you moved a movie, right-click its entry, choose **Locate File…** and select the same movie at its new location. This keeps your place and list order without starting playback.

Stop the movie first if it’s preparing or streaming. Selecting a file already listed won’t overwrite or merge entries.

Opening an unavailable file leaves current playback alone. If the missing movie is next, playback stops with an explanation. The entry stays in the list. Earlier removals can’t be recovered automatically. Recents still holds up to 30 movies.

[Library behavior and validation](https://github.com/carlosciller/AirCiller/blob/v0.12.6/Docs/LIBRARY_RECOVERY.md)

[Release 0.12.6](https://github.com/carlosciller/AirCiller/releases/tag/v0.12.6)

## 0.12.5 (9 September 2026)

Add separate Blu-ray or DVD subtitles from the tracks panel. Previously, the image track had to be inside the movie.

- For Blu-ray PGS, select the `.sup` file.
- For DVD VobSub, keep the `.idx` and `.sub` files together with the same base name. Select either file, then choose a language or populated track. AirCiller lists a matching pair beside the movie only once.

Your Mac reads the images and saves selectable text for reuse. The first pass can take time. Recognition can make mistakes and loses the original styling. The files stay unchanged.

Subtitles came back after the rapid skips tested from the Mac. A short gap can still follow an HLS skip. We haven’t confirmed the same result for rapid commands from Apple TV or iPhone.

[PGS scope and checks](https://github.com/carlosciller/AirCiller/blob/v0.12.5/Docs/EXTERNAL_PGS.md) · [VobSub scope and checks](https://github.com/carlosciller/AirCiller/blob/v0.12.5/Docs/EXTERNAL_VOBSUB.md)

[Release 0.12.5](https://github.com/carlosciller/AirCiller/releases/tag/v0.12.5)

## 0.12.4 (6 September 2026)

Leave audio set to **Original** to play supported FLAC tracks without downloading a codec. You can use subtitles or leave them off, including on supported HDR movies. Compatible video and audio stay unchanged.

If the stream can’t keep a custom speaker layout, AirCiller explains why instead of converting or relabeling channels. Digital Apple TV captures confirmed picture, sound and subtitle samples for stereo and 5.1(side). They didn’t establish what each physical speaker played.

[Supported layouts and validation](https://github.com/carlosciller/AirCiller/blob/v0.12.4/Docs/FLAC_AUDIO.md)

[Release 0.12.4](https://github.com/carlosciller/AirCiller/releases/tag/v0.12.4)

## 0.12.3 (6 September 2026)

Open a complete, unencrypted TS, MTS or M2TS file in Playlist or the file picker. It must contain one program with a readable duration. AirCiller explains when either check fails.

Compatible H.264 and HEVC video, including the HDR cases tested, stays unchanged. Compatible original audio is the default. Conversion needs your approval. This version fixes some AAC playback failures and missing or early Blu-ray PGS subtitles in M2TS files.

The HDR tests don’t establish general Dolby Vision support in these files. Disc menus and playlists, joining split recordings, live TV, MPEG-2 video and some disc audio formats remain unsupported.

[Format boundaries and validation](https://github.com/carlosciller/AirCiller/blob/v0.12.3/Docs/TRANSPORT_STREAMS.md)

[Release 0.12.3](https://github.com/carlosciller/AirCiller/releases/tag/v0.12.3)

## 0.12.2 (6 September 2026)

Blu-ray subtitles no longer disappear or get cut off when their resolution differs from the video. Stopping or switching movies during analysis or subtitle recognition no longer triggers a stray error.

[Release 0.12.2](https://github.com/carlosciller/AirCiller/releases/tag/v0.12.2)

## 0.12.1 (5 September 2026)

Rapid skips now land where you intended even when replies arrive late. If AirPlay disconnects before the end of a movie, AirCiller no longer quits unexpectedly when the movie ends.

- **Stop** cancels authorization. Late replies can’t restart playback. Keychain access errors no longer appear as missing Apple TV codes.
- Select a title in Recents without interrupting playback. Press **Return** or double-click to play it. The controls and empty window use simpler layouts and system colors and materials.
- **Cancel** keeps the current tracks. Invalid subtitle times and analysis timestamps no longer cause crashes or long waits. ASS conversion is faster and older SSA subtitles regain their alignment.
- AirCiller limits OpenSubtitles downloads and handles duplicate or malformed results.

[Release 0.12.1](https://github.com/carlosciller/AirCiller/releases/tag/v0.12.1)

## 0.12.0 (3 September 2026)

Open the tracks panel to search OpenSubtitles.com by title or review file matches. Check the language, format, release, accessibility (SDH) and forced subtitle labels before downloading. Results without an extension now appear as SRT. The service is optional. Credentials stay in Keychain and the movie isn’t uploaded.

Choose the soundtrack separately from its output format. Original audio is the default. The panel identifies E-AC-3 5.1 and AAC stereo as conversions.

- Repeated skips could leave long movies loading. The Mac now releases abandoned requests. If it can’t read the file, playback ends with an error.
- Stopping authorization or preparation no longer waits for helper output to close. Skip and buffering messages clear when playback resumes.

[Release 0.12.0](https://github.com/carlosciller/AirCiller/releases/tag/v0.12.0)

## 0.11.3 (2 September 2026)

Click or use the keyboard to select and reorder the same row in Playlist. Selecting another movie leaves the current one playing. Press **Return**, double-click or choose **Play** to switch.

[Release 0.11.3](https://github.com/carlosciller/AirCiller/releases/tag/v0.11.3)

## 0.11.2 (2 September 2026)

Select a Playlist item with the keyboard. Press **⌥⌘↑** or **⌥⌘↓** to move it, or choose **Move Up** or **Move Down** from the menu.

[Release 0.11.2](https://github.com/carlosciller/AirCiller/releases/tag/v0.11.2)

## 0.11.1 (1 September 2026)

AirCiller now waits for the previous pairing helper to close before trying again. This fixes repeated authorization prompts from overlapping attempts. It also recognizes Apple TV traffic more reliably on Macs using IPv4, IPv6 or a VPN.

[Release 0.11.1](https://github.com/carlosciller/AirCiller/releases/tag/v0.11.1)

## 0.11.0 (1 September 2026)

FFmpeg and the AirPlay engine now come with AirCiller. There’s nothing else to set up. You can check their versions in **Diagnostics**. Tested engine updates arrive with the app.

[Release 0.11.0](https://github.com/carlosciller/AirCiller/releases/tag/v0.11.0)

## 0.10.5 (31 August 2026)

Cancelling Apple TV authorization now stops the pending work more reliably. AirCiller also prevents overlapping changes to saved credentials and checks that the AirPlay engine can load.

Reinstall a damaged component to repair the current version. Oversized downloads stop automatically. Damaged Playlist or Recents data no longer causes the same failure every time you open AirCiller.

[Release 0.10.5](https://github.com/carlosciller/AirCiller/releases/tag/v0.10.5)

## 0.10.4 (31 August 2026)

Choose standard, forced or SDH subtitles in your preferred language. SDH includes details such as who’s speaking and what sounds you hear.

- Export a local diagnostic report or reset authorization for one Apple TV.
- Manage playback components in **Settings**. Follow download progress, cancel a download or return to an earlier version.
- Long names no longer change row height in Playlist and Recents. Embedded artwork is no longer mistaken for video.
- Stopping or switching movies cancels both file checks. Ending playback on Apple TV stops the Mac timer without showing a false connection error.

[Release 0.10.4](https://github.com/carlosciller/AirCiller/releases/tag/v0.10.4)

## 0.10.3 (26 August 2026)

AirCiller now checks updates more thoroughly. We verified installation through the signed update feed in the app. Playback and track selection are unchanged.

[Release 0.10.3](https://github.com/carlosciller/AirCiller/releases/tag/v0.10.3)

## 0.10.2 (25 August 2026)

Check for signed updates in the AirCiller menu or **Settings > Updates**. Checks wait until playback and preparation stop. You confirm each installation.

Choose preferred audio and subtitle languages in **Playback** settings. You can also manage components and storage in **Settings**.

System media controls now follow play, pause, skips and the timeline more closely. The AirPlay component uses Python 3.13.15 and updated dependencies.

[Release 0.10.2](https://github.com/carlosciller/AirCiller/releases/tag/v0.10.2)

## 0.10.1 (24 August 2026)

Select DVD VobSub subtitles to have your Mac read the images as text. Recognition now handles music notes around lyrics that previously appeared as letters.

- Limit saved subtitle data or clear temporary media. AirCiller removes abandoned preparation files without changing originals.
- Stopping or switching movies cancels preparation and subtitle recognition sooner.
- AirCiller chooses the network more reliably when a VPN or several adapters are active.

[Release 0.10.1](https://github.com/carlosciller/AirCiller/releases/tag/v0.10.1)

## 0.9.8 (24 August 2026)

The first public version lets you play compatible H.264, HEVC, HDR and Dolby Vision movies from your Mac on Apple TV over AirPlay 2.

Choose audio and subtitles, including Blu-ray PGS subtitles read on your Mac. Arrange Playlist, revisit recent movies and resume where you stopped. Use the Apple TV remote to pause, resume or skip. The app is available in English and Spanish.

[Release 0.9.8](https://github.com/carlosciller/AirCiller/releases/tag/v0.9.8)
