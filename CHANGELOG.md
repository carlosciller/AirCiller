# Release notes

Changes you can see or use. The [testing record](TESTING.md) keeps engineering and hardware-validation details.

## 0.20.5 (30 December 2026)

Playlist and Recents now separate more movie titles from the technical
details in their filenames. A name like `Last.Train.2022.2160p.4K.WEB.x265`
appears as **Last Train**, with **2022 · 4K · WEB** underneath.

- The second line keeps the year and format visible alongside the resume
  time. When the filename identifies a Criterion edition, that label takes
  the place of the source in the list.
- Right-click a title and choose **Copy Filename** for the original name,
  including its extension. Your files stay as they are.
- **Audio & Subtitles** stays out of the way until you open a video.
  If you hide the panel, it stays hidden when you switch movies.

## 0.20.4 (30 December 2026)

Playlist now shows the year, resolution and source for recognizable
movie filenames. If you have two copies of a film, you can tell a
WEB-DL from a Blu-ray remux before pressing Play. Open **Playback
Information > File and Tracks** for the video profile, bitrate, size
and original filename. Source and release group come from the name.
Once a movie is open, its measured resolution takes precedence.

- Stop a movie and start the next one while AirCiller clears temporary
  files. **Settings > Storage** now shows the movie and subtitle caches
  alongside temporary files.
- Open a watched movie to check its tracks and switch away without
  pressing Play. Your saved position now stays put.
- If AirPlay drops the connection, the clock stops. AirCiller tells you
  when the receiver rejected a command or accepted a code but didn’t
  confirm access.
- Selecting a DVD or Blu-ray subtitle track checks whether its source
  changed. You can still use the recognized text if the Mac can’t save
  it for next time.
- When you add several folders at once, the file count keeps going
  across folders. An episode sample stays out of the season when
  AirCiller can match it to the full episode.

[Preparation, storage and playback checks](Docs/MAINTENANCE_2026_12.md)

## 0.20.3 (27 December 2026)

- **Settings > Storage** now offers an 8 GB movie cache. New installations
  start there. If you already chose a limit or turned caching off, AirCiller
  keeps your setting.
- **DVD subtitles** can finish sooner on Macs with at least eight active
  processor cores and 16 GB of memory running macOS 15 or later.
- If a saved Blu-ray or DVD subtitle track contains fewer captions than
  expected, AirCiller reads the images again when you select it.

[Local measurements and Apple TV checks](Docs/RELEASE_0.20.3.md)

## 0.20.2 (27 December 2026)

- **Play from Beginning** in Playlist and Recents keeps the soundtrack,
  subtitles and timing you applied to the open file. Cancel a proposed
  conversion during playback and the current tracks keep playing.
- Press **Play** once while opening a file. Another press won’t restart
  preparation. If you stop during a seek, AirCiller saves the last
  confirmed position. Playlist, Recents and **Continue Season** agree
  on where to resume.
- An episode dropped alongside its season folder appears only once,
  inside the season. An approved audio conversion can carry over to
  equivalent episodes. **Stop** ends the approval.
- External WebVTT files are selectable again. The direct MP4 stream
  carries the language in names such as `Movie.es.vtt`.

[Playback checks and limits](Docs/RELEASE_0.20.2.md)

## 0.20.1 (25 December 2026)

- Collapse a season and you can still see which episode is playing or paused.
  Playlist leaves more room for names. Recents shows a progress bar only
  for unfinished titles and identifies the active one.
- Dragging an episode now leaves movies between episodes in their original
  positions, just like Move Up and Move Down. A visible selection stays
  in view as you move it. Saving progress no longer reloads the whole list.
- Removing a movie next to a closed season could select a hidden episode.
  The folder now takes the selection. Undo returns it to the movie.

[Playlist controls](Docs/LIBRARY_SEASONS.md)

## 0.20.0 (21 December 2026)

- Drop a movie folder into Playlist and the movie gets its own row. Names
  like `Season 1` or `S01E01` can start a season with just one episode.
  Existing groups stay as you arranged them. Right-click one and choose
  Ungroup to keep the titles as separate rows.
- Reimporting a folder adds new episodes without rearranging the old ones.
  Import feedback distinguishes duplicates, empty folders and access problems.
- Remove a movie or episode with Delete or its shortcut menu. Clear Playlist
  is now in the Playlist menu. Undo restores library edits.
- Audio and subtitle choices appear together. Click anywhere on an options
  heading to open it. The connection summary stays visible as you scroll
  through Technical Details.
- Preparation shows progress without a fluctuating countdown. Connection
  errors identify the selected receiver and suggest a next step.
- After a lost connection during a seek, AirCiller saves the last accepted
  receiver position, falling back to the session start if none arrived.
- The yellow app icon now has a wider screen and a white beam.

[Interface and import review](Docs/INTERFACE_0.20.0.md) and
[separate seek recovery checks](Docs/INTERRUPTED_SEEK_AND_LIBRARY_ROLLBACK.md).

## 0.19.6 (23 November 2026)

- Prepare Blu-ray PGS subtitles faster on Macs with at least eight active
  CPU cores and 16 GB of memory running macOS 15 or newer. Recognition
  settings, subtitle timing and original media are unchanged.

## 0.19.5 (22 November 2026)

If AirCiller can't find your Apple TV after you press Play, search again
without losing your place. When several receivers are available, choose one
in the playback panel. Searching and preparing the movie are shown separately.

## 0.19.4 (20 November 2026)

Press Play while AirCiller is looking for your Apple TV and playback continues when it finds the receiver. If there is more than one and none is selected, choose a receiver from the toolbar. Stop or open another movie to cancel the pending start.

If a DTS soundtrack needs conversion, the audio prompt lists every compatible original track in the same language. Choose one by its track number, name and format. Opening the prompt does not switch tracks or authorize conversion.

## 0.19.3 (19 November 2026)

When a DTS track needs conversion, AirCiller now offers a compatible track in the same language if the file contains one. Choose it in the audio conversion prompt to play that track unchanged. AirCiller never switches tracks for you. Files with only DTS-HD MA still need audio conversion.

Some HEVC movies could fail before playback when the media probe returned an empty metadata entry. AirCiller now ignores that empty entry and continues reading the file.

## 0.19.2 (10 November 2026)

- Reuse prepared direct MP4 files when the source and selected tracks are
  unchanged. Direct MP4 and HLS share the cache limit and controls in Settings >
  Storage.
- Reduce metadata work for files with large attachments and use faster lossless
  image compression during bitmap subtitle preparation.
- Preserve the final bitmap subtitle when its track has no closing clear event.
- Keep playback running when private control sends track or synchronization
  settings that are already selected.

Formats and bundled engines are unchanged. Warm-cache savings concern local
preparation, not receiver startup. Intermittent discovery remains under
investigation. [Scope and validation](Docs/RELEASE_0.19.2.md).

## 0.19.1 (5 November 2026)

Updates the certificate list bundled for secure connections. Two emSign root
certificates are no longer trusted. No settings changes are needed.

Playback, supported formats and bundled media engines are unchanged.
[Scope and validation](Docs/RELEASE_0.19.1.md).

## 0.19.0 (2 November 2026)

- Select a season and choose **Continue Season** to resume the first unwatched
  episode in your manual Playlist order, at its saved position. The episode and
  position are shown before playback; a completed season does not restart itself.
- Use **Skip Intro** or **Skip Recap** when the file has an explicitly named,
  valid chapter. The action jumps to that chapter's exact end. Generic chapter
  numbers do not produce a skip button.
- Read shorter episode names for recognized single-episode filenames in season
  folders. Choose **Edit Display Name** in the episode's context menu to correct
  or reset a name; Undo is available. Original filenames remain in selection
  details, and files are not renamed.
- Playback Information separates the original file, selected preparation,
  completed local conversion and receiver state. Long details wrap and scroll.
  These records do not certify the Apple TV's HDMI format or physical Atmos/HDR.

Formats and bundled engines are unchanged.
[Scope and validation](Docs/RELEASE_0.19.0.md).

## 0.18.4 (30 October 2026)

- Choose a fallback subtitle language in Settings > Playback. AirCiller tries
  it when the primary language has no selectable track matching the chosen type.
  Automatic subtitles remain off when disabled. The preference takes effect
  when you open a movie; changing it does not switch the current track.
- Wait for the previous AirPlay helper to close before starting its replacement
  after Stop or a playback change. Cancelled starts cannot continue afterward.

## 0.18.3 (28 October 2026)

- Keep unreadable Playlist, Recents and season data instead of clearing it.
  Review recovery from the library notice, then explicitly restore a dated copy
  or start the affected list empty. Original movies are never changed.
- Explain when an added file is already in Playlist, and include standalone
  files in the count when importing them alongside a season folder.

[Scope and checks](Docs/LIBRARY_RELIABILITY_REVIEW.md).

Recovery copies are saved at startup or explicit refresh, not continuously;
restoring an older copy can lose more recent progress. Formats and engines are unchanged.

## 0.18.2 (28 October 2026)

- Stop unfinished bitrate analysis before direct MP4 preparation, so the two
  tasks do not compete for the same file. Completed analysis is retained.
  Large HDR files can take less time to prepare when analysis is still running
  at Play; this is not a promise of faster first picture for every movie.
- Close analysis processes and readers on cancellation, and wait for their
  cleanup before an immediate retry or change of movie.
- Distinguish estimated bitrate peaks from measured ones in playback information,
  and show when a peak is unavailable.

Formats, engines and audio/video quality are unchanged.
[Measurements and validation](Docs/REVIEW_2026_10_28.md).

## 0.18.1 (23 October 2026)

- Remove unused Python package installers from the app. Playback dependencies
  remain bundled; no additional setup or downloads are needed.

## 0.18.0 (23 October 2026)

This release fixes HDR startup failures and improves Playlist controls and
episode continuity. A separately configured private connector can control
AirCiller from ChatGPT; no hosted service or automatic setup is included.

- Keep the current movie and its pending authorization when adding files to
  Playlist. New items join the queue without replacing that decision.
- Move a selected season with the Playlist menu or keyboard commands and undo
  the move. Collapsing a season with a selected episode selects its parent.
- Keep the Mac awake across automatic episode transitions and pending audio
  approval. Conversion consent can cover equivalent following episodes in the
  same session; Stop ends that consent.
- Honor the chosen subtitle preference when matching text and bitmap tracks.
  An available SDH track now wins over a normal text track when SDH is preferred.
- Explain when an edited tracks panel has become stale and offer **Load Current
  Tracks**. Converted audio no longer displays the original track's Atmos label.
- Prevent a cancelled direct-MP4 startup from resuming after a later asset load
  or seek completes. Cancelling AirPlay authorization releases its wake assertion.
- Fix direct HDR preparation failing or consuming excessive memory when audio
  precedes video in the MP4. Video, audio and their sample positions are preserved.
- For the separately configured private-control integration, reject mismatched
  deliveries before acting and keep status queries independent of the command
  limit. Status distinguishes receiver observations from the Mac's estimated clock.
- Block OpenSubtitles redirects that could forward credentials to another host.
  Reject incorrect local-installation destinations before replacing any bundle.
- Update certifi to 2026.10.19 and multidict to 6.9.1 for upstream security fixes.
  FFmpeg, Python and pyatv remain unchanged.

Bundled dependency changes and validation limits are recorded in the
[October review](Docs/REVIEW_2026_10.md). Private control is opt-in and requires
separate provisioning; its code being included does not connect an account.
[Release scope and verification](Docs/RELEASE_0.18.0.md)

## 0.17.3 (19 October 2026)

- Fix missing HLS text subtitles after seeking within a long caption. Captions
  containing internal WebVTT timestamps keep their existing behavior.
- Release failed streaming connections promptly, preventing abandoned requests
  from exhausting the server's file handles during extended playback.
- Edit > Undo and Redo name watched-status changes correctly. Undo in a text
  field continues to edit that field independently of Playlist changes.
- Applying tracks or hiding Audio & Subtitles returns keyboard focus to the
  session controls. Keyboard navigation follows the macOS setting.

Bundled engines and supported formats are unchanged.
[Scope and validation](Docs/RELEASE_0.17.3.md)

## 0.17.2 (19 October 2026)

- Update the bundled aiohttp networking library to 3.14.5, including upstream
  security fixes. Supported formats and playback controls are unchanged.

## 0.17.1 (16 October 2026)

- Open **AirCiller > About AirCiller** for links to this version's release notes
  and the GitHub repository.
- Update the bundled urllib3 dependency to 2.8.0 for upstream HTTP and HTTPS
  proxy security fixes. FFmpeg, pyatv and the supported media formats are unchanged.
- Exclude generated Python caches from the app bundle to keep local test runs
  from increasing the download size.

## 0.17.0 (15 October 2026)

This release fixes manual audio synchronization for SDR movies and adds a
lossless conversion option for supported TrueHD soundtracks.

- In **Audio & Subtitles > Synchronization**, advance or delay SDR audio by up
  to five seconds. AirCiller retains the complete beginning and end: advancing
  audio briefly holds the opening image, while delaying it lets the audio finish
  after the last image. The displayed stream duration includes that extra time.
- Saved movie positions and chapter jumps account for the adjustment. Stopping,
  resuming or changing the delay keeps the corresponding point in the movie.
- Choose **Convert to lossless FLAC** for TrueHD with known 24-bit precision,
  a supported native sample rate and mono, stereo, side-channel 5.1 or 7.1 audio.
  The conversion retains the channel-based samples and does not encode video.
- When a supported PCM or TrueHD track needs conversion, the playback alert now
  offers FLAC alongside E-AC-3 and explains the difference. **Keep Original**
  remains the default; conversion never starts without your choice.
- The open tracks panel follows an audio choice made in that alert, while
  keeping any edits you already have in progress.

Lossless FLAC conversion requires HLS and zero manual audio adjustment. It is
unavailable with HDR and selected subtitles, which use direct MP4. Atmos objects
are not retained. DTS-HD MA lossless conversion remains unavailable.

The bundled engines are unchanged. See the [audio scope and validation](Docs/AUDIO_EXPANSION.md)
and [synchronization record](Docs/HLS_AUDIO_TIMING.md) for tested cases and remaining limits.

## 0.16.0 (14 October 2026)

- Audio and subtitles open in the sidebar inspector by default. Hide or show
  the panel with its toolbar button. Applying track changes leaves it open;
  loading another movie refreshes its draft without applying stale selections.

- Choose **Convert PCM to lossless FLAC** in the tracks panel's audio options
  for integer PCM or Blu-ray LPCM at 16 or 24 bits, with known mono, stereo,
  side-channel 5.1 or 7.1 layouts.
  This changes the audio codec while retaining its samples, sample rate and
  channels; it does not change the original movie or encode its video.
- **Preserve original** remains the default. The new option is limited to HLS
  and zero manual audio adjustment. It is unavailable for the direct HDR route
  with subtitles, unknown layouts, rear-channel 5.1 and 20-bit LPCM.

The bundled engines are unchanged. Selected Apple TV controls and digital-output
checks passed; speaker layout and full-movie reliability have separate limits.
[Audio preparation and validation](Docs/AUDIO_EXPANSION.md)

## 0.15.0 (13 October 2026)

- Drop a season folder into Playlist or select it with **Add Movie…**. Expand its
  episodes, naturally sorted by filename, and mark them watched or unwatched.
  Subfolders and extras join the same season; hidden files and symbolic links are skipped.
- Reorder episodes within a season or move the whole season. The insertion line,
  keyboard commands and **Edit > Undo / Redo** help keep the order you want.
- Season expansion, watched status, order and progress are saved between launches.
  Finishing an episode marks it watched before moving to the next Playlist item.
  Removing a season leaves its original files alone and can be undone.
- Individually opened movies now enter Playlist before analysis, and failed
  analysis or playback leaves their entries available. Adding files preserves
  an existing analysis, preparation or playback session.
- Folder imports show progress and can be cancelled. Reimporting adds new files
  without duplicates. Empty or unreadable folders are reported; a folder that
  disappears before its scan is no longer silently skipped.

The bundled engines and media formats are unchanged. The existing SDR HLS manual
audio-timing limitation remains; subtitle timing is separate.

[Library behavior and validation](https://github.com/carlosciller/AirCiller/blob/v0.15.0/Docs/LIBRARY_SEASONS.md)

## 0.14.1 (23 September 2026)

This update makes library edits easier to undo and fixes misleading update and storage controls.

- Use **Edit > Undo** or **Redo** after removing entries from Playlist or Recents, clearing either list, or reordering Playlist. Restoring entries keeps their newer saved playback progress.
- Recents keeps up to 30 movies, both while AirCiller is open and after a restart.
- **Check for Updates** no longer stays disabled in the app menu after the updater becomes ready. It remains unavailable during playback or preparation.
- **Settings > Storage** explains failed cache cleanup and lets you retry. Refreshing the displayed size no longer hides a cleanup failure.
- Fixed a timing issue that could make a complete engine or Apple TV helper response appear incomplete.
- **Audio & Subtitles > Synchronization** warns when a manual audio adjustment may not apply to SDR HLS playback. The underlying timing problem still needs a separate fix.

The app design, bundled engines and supported formats are unchanged. Apple Shortcuts is not included in this release.

[Scope and validation](https://github.com/carlosciller/AirCiller/blob/v0.14.1/Docs/BUGFIXES_0.14.1.md)

## 0.14.0 (20 September 2026)

AirCiller's main window has been redesigned around the movie playing on your Apple TV.

- Playlist and Recents stay in the sidebar. The current movie has a larger title, a timeline with elapsed and total time, and a central play/pause button. Select another movie to see its details without interrupting playback.
- **Audio & Subtitles** opens a side inspector named for the current movie. Expand **Synchronization** for timing adjustments or **Audio Options** for output choices. Cancel discards your edits; Apply is available only when settings have changed.
- The window can be made smaller. Long filenames wrap in the session and selection details, and chapter controls adapt to the available space.
- Arrow keys stay available for list navigation and controls. Use **Command-Left/Right** to skip ten seconds, or **Option-Command-Left/Right** for thirty seconds. Playlist reordering shortcuts are unchanged.
- Playback actions stay unavailable while the movie is being analyzed or prepared, or while authorization needs attention. Stop remains available to cancel the operation.
- Clearing Playlist or Recents asks for confirmation and explains what will be removed. Original files are never deleted.
- Failed subtitle searches are distinguished from searches with no matches. An incomplete playback-engine installation now directs you to reinstall AirCiller.

The app icon, bundled engines and supported formats are unchanged. Known limitation: manual audio synchronization in SDR HLS can still leave the requested offset unapplied. Subtitle synchronization is separate.

[Interface changes and validation](https://github.com/carlosciller/AirCiller/blob/v0.14.0/Docs/NATIVE_UI_INTEGRATION.md)

## 0.13.0 (13 September 2026)

AirCiller can now keep prepared movies for reuse when you play them again or change subtitles.

- In **Settings > Storage > Cached Movies**, see how much space is used, change the limit or choose **Clear Movie Cache**. Caching is enabled by default with a 16 GiB limit. Choose **Off** to disable it. Stop playback before changing these controls.
- Replaying a cached HLS movie, changing subtitles or adjusting their delay can reuse its prepared video and audio. Changing the movie file, audio track or audio settings prepares a new stream.
- Prepared movies larger than the limit are not kept. Older cached preparations are removed when you lower the limit or another movie needs the space. Clearing the cache leaves your original movies alone.
- Text and ASS subtitles are prepared alongside HLS video and audio. Blu-ray and DVD subtitle recognition keeps its existing process.
- Exported diagnostics now include HLS startup stages and whether cached media was reused. Find **Export Diagnostics** in **Settings > Diagnostics**.

Saving a first preparation can add a small delay. Later matching plays can reuse that work. This applies to HLS playback; direct HDR MP4 playback with subtitles is unchanged. The cache limit covers retained movies, not all temporary space used during playback. No playback engine or supported format changes in this release.

Known limitation: manual audio synchronization in SDR HLS can leave the requested offset unapplied. This predates the optimization and is not fixed in this release. Subtitle synchronization is separate.

[Scope, measurements and playback checks](https://github.com/carlosciller/AirCiller/blob/v0.13.0/Docs/STARTUP_OPTIMIZATION.md)

## 0.12.6 (9 September 2026)

Keep your place when a movie moves or its drive is disconnected. Playlist and Recents now retain unavailable movies and their saved progress.

- If a movie cannot be opened, reconnect its drive and try again. Its entry stays in the library with an unavailable indicator.
- To find a moved file, right-click its entry in Playlist or Recents and choose **Locate File…**. Select the same movie at its new location; its Playlist position and saved progress are kept. Locating a file does not start playback.
- Trying to open an unavailable movie leaves the current playback alone. If the next Playlist movie is unavailable when playback ends, AirCiller stops with an explanation instead of removing it or skipping ahead.
- Choosing a file already listed in the library will not merge or overwrite either entry. Stop a movie before relocating it if it is currently preparing or streaming.

Entries removed by earlier versions cannot be recovered automatically. The existing 30-item Recents limit still applies.

[Library behavior and validation](https://github.com/carlosciller/AirCiller/blob/v0.12.6/Docs/LIBRARY_RECOVERY.md)

## 0.12.5 (9 September 2026)

Add subtitle files from Blu-ray and DVD alongside your movie. Previously, PGS and VobSub support covered tracks embedded in the movie; this release also accepts separate files.

### New

- Attach a Blu-ray PGS `.sup` file from the tracks panel.
- Attach a DVD VobSub `.idx`/`.sub` pair by choosing either file. Keep both files together with the same base name.
- Choose among the languages and populated tracks in a VobSub pair.
- Discover matching subtitle files beside the movie without adding the VobSub companion twice.

The selected image-based subtitle is read locally and turned into selectable text. Its first preparation can take time; recognition is cached for reuse. Original files are unchanged. Recognition may make mistakes and does not preserve the original bitmap's styling.

### Fixed

- Subtitles no longer stay hidden after the tested rapid forward/backward skip sequences from the Mac.

### Still limited

A brief subtitle gap can remain immediately after seeking over HLS. This release does not establish the same fix for rapid commands sent directly from the Apple TV or iPhone remote.

[PGS scope and checks](https://github.com/carlosciller/AirCiller/blob/v0.12.5/Docs/EXTERNAL_PGS.md) · [VobSub scope and checks](https://github.com/carlosciller/AirCiller/blob/v0.12.5/Docs/EXTERNAL_VOBSUB.md)

## 0.12.4 (6 September 2026)

Movies with supported FLAC soundtracks can now keep their original audio when sent to Apple TV. Leave audio output set to Original; no separate codec download is needed.

### New

- Play FLAC soundtracks whose channel count and speaker layout can be preserved during preparation.
- Use these soundtracks with or without selectable subtitles, including the existing HDR playback routes.

### Compatibility

Stereo and 5.1(side) were checked with captured Apple TV output. That verifies picture, digital audio and subtitle samples, not the routing of every physical speaker.

Some FLAC files carry a custom channel layout that the streaming container cannot retain. AirCiller explains the limitation and does not silently convert the audio or relabel its channels. Original video and audio remain unchanged in supported cases.

[Supported layouts and validation](https://github.com/carlosciller/AirCiller/blob/v0.12.4/Docs/FLAC_AUDIO.md)

## 0.12.3 (6 September 2026)

Open individual TS, MTS and M2TS video files from the file picker or Playlist. Compatible H.264 and HEVC video, including the tested HDR cases, is sent without re-encoding; original compatible audio remains the default.

### Fixed

- AAC audio could prevent some transport-stream files from playing.
- Blu-ray PGS subtitles could fail to load or appear too early in M2TS files.

### Compatibility

Use complete, unencrypted files containing one program. Files with several programs or an unreadable duration now produce a clearer explanation.

This does not add Blu-ray disc menus or playlists, joining split recordings, live TV streams, MPEG-2 video, or support for every audio codec found on a disc. Unsupported audio still requires explicit approval for conversion. General Dolby Vision support in transport-stream files is not established by the HDR tests.

[Format boundaries and validation](https://github.com/carlosciller/AirCiller/blob/v0.12.3/Docs/TRANSPORT_STREAMS.md)

## 0.12.2 (6 September 2026)

- Fixed missing or cropped Blu-ray subtitles when their resolution differs from the video.
- Fixed errors appearing after stopping or switching movies during analysis or subtitle recognition.

## 0.12.1 (5 September 2026)

### Fixed

- Rapid forward and backward skips keep the intended destination when replies arrive late.
- Fixed an unexpected quit at the end of a movie when the AirPlay connection had already closed.
- Stop cancels pending authorization and prevents delayed replies from starting a movie again.
- A Keychain access error is no longer treated as a missing Apple TV code.
- Cancel in the tracks panel leaves the active audio and subtitle choices unchanged.
- Invalid subtitle times and media-analysis timestamps no longer cause crashes or long stalls.
- OpenSubtitles responses are limited during download; duplicate and malformed results are handled safely.
- Restored legacy SSA subtitle alignment.

### Improved

- Simpler playback controls, system colors and materials, and a clearer empty window.
- Select an item in Recents without interrupting the current movie; use Return or double-click to play it.
- Faster ASS subtitle conversion.

## 0.12.0 (3 September 2026)

### New

- Find subtitles on OpenSubtitles.com from the tracks panel. Review file matches or search by title before downloading.
- See the subtitle language, format, release, SDH and forced-track details in the results.

### Improved

- Audio track and output format are separate choices. Original audio is the default; E-AC-3 5.1 and AAC stereo are clearly labeled as conversions.

### Fixed

- Long movies could become stuck loading after repeated seeking. The local server now releases abandoned requests correctly.
- A local file read failure now ends the session with an error instead of leaving the television loading.
- Stopping authorization or preparation no longer waits for helper output pipes to close.
- Seeking and buffering messages clear when playback resumes.
- Subtitle results without a filename extension are correctly identified as SRT.

OpenSubtitles is optional, uses credentials stored in Keychain and never receives the movie.

## 0.11.3 (2 September 2026)

- Playlist uses a single native selection for the mouse, keyboard and reordering.
- Selecting another row leaves the current movie playing.
- Press Return, double-click or use Play to start the selected movie.

## 0.11.2 (2 September 2026)

- Select Playlist items with the keyboard.
- Reorder the selected item with Option-Command-Up or Option-Command-Down, or use Move Up and Move Down in the menu.

## 0.11.1 (1 September 2026)

- Fixed repeated authorization prompts when a new pairing attempt began before the previous helper had closed.
- Improved recognition of Apple TV traffic on Macs using IPv4, IPv6 or a VPN.

## 0.11.0 (1 September 2026)

- FFmpeg and the AirPlay engine are now included in AirCiller. No separate component setup is needed.
- Engine versions have moved to Diagnostics.
- Playback engines update together with the app, after testing.

## 0.10.5 (31 August 2026)

- Improved cancellation during Apple TV authorization.
- Fixed overlapping changes to saved Apple TV credentials.
- Runtime checks now verify that the AirPlay engine can load.
- Reinstalling a damaged component can repair the current version; oversized downloads are stopped.
- Damaged Playlist and Recents data no longer causes the same failure on every launch.

## 0.10.4 (31 August 2026)

### New

- Choose standard, SDH or forced subtitles in your preferred language.
- Export a local diagnostic report or reset authorization for one Apple TV.
- Download and manage playback components from Settings, with progress, cancellation and rollback.

### Fixed

- Playlist and Recents rows keep a consistent height with long filenames.
- Embedded cover art is no longer mistaken for the movie's video track.
- Stop and changing movies cancel both media analyses.
- Closing playback on Apple TV no longer leaves a running timer or a false connection error on the Mac.

## 0.10.3 (26 August 2026)

- Improved update validation and verified installation through the signed in-app update feed.

Playback and track handling are unchanged.

## 0.10.2 (25 August 2026)

### New

- Check for signed app updates from the AirCiller menu or the new Updates settings.
- Set preferred audio and subtitle languages in Playback settings.
- Manage components and storage in Settings.

### Improved

- Better synchronization of play, pause, skip and the timeline with system media controls.
- Updated the AirPlay runtime to Python 3.13.15 and refreshed its dependencies.

Update checks wait until preparation and playback have stopped. Installation requires your confirmation.

## 0.10.1 (24 August 2026)

- Added selectable DVD VobSub subtitles using local text recognition.
- Added subtitle-cache limits and controls for clearing temporary media.
- Stop and changing movies cancel preparation and subtitle recognition more promptly.
- Improved network selection with VPNs and multiple adapters.
- Abandoned preparation files are cleaned up without changing original media.
- Fixed music-note symbols being recognized as letters around song lyrics.

## 0.9.8 (24 August 2026)

The first public release of AirCiller.

- Play compatible H.264, HEVC, HDR and Dolby Vision movies on Apple TV over AirPlay 2.
- Choose audio and subtitle tracks, including Blu-ray PGS subtitles recognized locally.
- Keep an ordered Playlist, recent movies and saved progress.
- Control pause, resume and seeking from the Apple TV remote.
- Use the app in English or Spanish.
