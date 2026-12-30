<div align="center">
  <img src="Resources/AirCiller-1024.png" width="128" alt="AirCiller">
  <h1>AirCiller</h1>
  <p>Watch your movie collection on Apple TV, from your Mac.</p>
  <p><a href="https://github.com/carlosciller/AirCiller/releases/latest"><strong>Download AirCiller</strong></a> · <a href="CHANGELOG.md">What's new</a> · <a href="COMPATIBILITY.md">Compatibility</a> · <a href="https://github.com/carlosciller/AirCiller/issues/new/choose">Get help</a></p>
</div>

AirCiller is a free, open source Mac app. Drop in a movie, choose your Apple TV
and press **Play**. It streams over AirPlay 2. You don’t need to install
anything on Apple TV or set up a media library.

**Apple silicon · macOS 14 or later · English and Spanish**

## Play your first movie

1. Connect your Mac and an AirPlay 2 compatible Apple TV to a local network
   where they can reach each other.
2. [Download the app](https://github.com/carlosciller/AirCiller/releases/latest).
   Under **Assets**, choose the AirCiller ZIP. The source code ZIP is for
   developers. Unzip the app and move it to **Applications**.
3. Open AirCiller. **The app isn’t notarized by Apple.** If macOS blocks
   it, follow [Apple’s instructions](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac)
   only if you trust the download.
4. Open a movie, select your Apple TV and press **Play**. If prompted,
   enter the code on the TV. Pause, skip or resume from your Mac, the
   Apple TV remote or your iPhone.

The playback tools come with the app. You confirm updates before installation.

## Will my movie play?

AirCiller opens MKV, MP4, M4V, MOV, TS, MTS and M2TS files. Check the
tracks inside the file if you’re unsure. [Find your format](COMPATIBILITY.md).

- **Video:** AirCiller copies compatible H.264 and HEVC without re-encoding.
  It can’t convert unsupported video. HDR and Dolby Vision depend on the
  profile, receiver and display.
- **Audio:** keep a compatible original track. If the selected track needs
  conversion, you can choose another available track or review the trade-off
  before approving conversion.
- **Subtitles:** choose a track in **Audio & Subtitles** or add a file.
  You can adjust timing and set language preferences. Complex ASS styling
  may look simpler. Your Mac turns Blu-ray and DVD subtitle images into
  selectable text. This takes time on first use and can introduce errors.

## Pick up where you left off

Drop a season folder into **Playlist**. Names like `Season 1` or `S01E01`
help AirCiller recognize episodes. Select the season and choose **Continue
Season** to resume the next unwatched episode in your order. **Skip Intro**
and **Skip Recap** appear only for explicitly marked chapters.

Add a movie without interrupting playback. Drag or use the keyboard to
change the order. Right-click a group and choose **Ungroup** for separate
titles. You can undo list edits. Removing a title never deletes the file.
[How folders and episodes work](Docs/LIBRARY_SEASONS.md)

If a drive is disconnected, reconnect it and choose **Retry**. If you moved
the file, right-click the entry and choose **Locate File…** to keep your place.

## What stays on your Mac?

Movies stay on your local network. AirCiller keeps your originals intact,
closes its playback server when you stop and has no ads or analytics.
[Storage and privacy](PRIVACY.md)

- Update checks contact GitHub. Optional OpenSubtitles searches require
  your own API key. Check matches before you download. Service limits apply.
- The optional [ChatGPT connector](Docs/PRIVATE_REMOTE_CONTROL.md) needs your
  own relay and credentials. It shares commands, relevant titles, tracks,
  progress and errors, never movies or subtitle contents. It can control
  playback and open or close AirCiller while you’re logged in and the Mac
  is awake, even with the screen locked. It can’t wake or unlock the Mac.

## About

I started AirCiller to watch my own movie collection on Apple TV. Dolby Vision, subtitles and remote controls took quite a few evenings to get right. I shared the project so others could use it, inspect it and help improve it.

I use **OpenAI Codex** to write, review and debug the code. I make the product decisions and test playback on my Mac and Apple TV. OpenAI does not sponsor or endorse the project.

## Help and plans

Found a problem? [Report it](https://github.com/carlosciller/AirCiller/issues/new/choose)
with the app version, file format and what happened. Please remove personal
filenames, device names, addresses and credentials. Report security problems
[privately](SECURITY.md).

The [roadmap](ROADMAP.md) explains the next priorities, what is already available
and what needs more evidence. It is not a release schedule.

## Build and contribute

The app uses Swift 6, SwiftUI and AppKit. A bundled Python bridge provides AirPlay 2 through pyatv. FFmpeg prepares compatible media and Apple Vision recognizes bitmap subtitles.

Development requires an Apple silicon Mac and the Swift 6 Command Line Tools.
Follow [checkout preparation and checks](CONTRIBUTING.md#prepare-a-checkout).
The checks build `.build/AirCiller.app` without replacing or launching an installed
copy. Use `./build.sh` for subsequent development builds.

[Contributing](CONTRIBUTING.md) · [Architecture](ARCHITECTURE.md) · [Testing](TESTING.md) · [Distribution](DISTRIBUTION.md)

## License

AirCiller's source and original artwork are licensed under [GPL-3.0](LICENSE). Dependencies keep their own licenses; see [third-party notices](THIRD_PARTY_NOTICES.md).

AirCiller is an independent project. Apple, macOS, tvOS, Apple TV and AirPlay are trademarks of Apple Inc.
