# Privacy

You can watch a movie without an AirCiller account. AirCiller has no ads,
analytics, telemetry or cloud library. It doesn’t send your library,
diagnostics or credentials to the maintainer.

## What does Apple TV receive?

During playback, Apple TV reads the movie and selected tracks from a
temporary server on your Mac. AirCiller uses a random session path and
closes the server when playback stops. This local HTTP connection is
unencrypted. Use a network you trust. AirCiller doesn’t publish the stream
on the Internet.

## What stays on the Mac?

- **Library:** local preferences remember file paths, Playlist order,
  seasons, expanded folders, watched status, Recents and saved positions.
  AirCiller scans a folder when you add it. There’s no background index.
- **Credentials:** macOS Keychain stores AirPlay credentials and any
  OpenSubtitles API key and account credentials you save.
- **Subtitles:** Apple Vision reads Blu-ray PGS and DVD VobSub images
  locally. AirCiller can keep the resulting WebVTT text and downloaded
  subtitles for reuse. Use **Settings > Storage > Clear Subtitle Cache**
  to remove saved copies.
- **Movies:** completed HLS and direct MP4 preparations share a storage
  limit. A prepared copy may include selected tracks. Session playlists
  and other temporary files are removed at the end of playback or during
  later cleanup.

## Free up space

Stop playback and open **Settings > Storage > Cached Movies**. New
installations start at **8 GB**. If you already chose a limit, AirCiller
keeps it. Older copies make room for newer ones. Temporary playback files
can take extra space beyond this limit.

Choose **Clear Movie Cache** to remove prepared copies or **Off** to stop
keeping them. Clearing a cache leaves your original files and Playlist
alone. You may need to prepare a movie or recognize subtitles again.

## When does AirCiller use the Internet?

**Updates.** AirCiller checks GitHub for signed release information.
You confirm installation. See **Settings > Updates** for automatic checks.

**OpenSubtitles.** Choose **Find on OpenSubtitles…** to search. The
first request includes a file fingerprint, file size and language. If
there’s no exact match, AirCiller sends the text in the search field.
It never uploads the movie. Only the subtitle you select is downloaded.
Account and download limits come from OpenSubtitles.

If you configure an account, AirCiller sends your username and password
directly to OpenSubtitles over HTTPS for a temporary login token. The
token stays in memory and is discarded when you quit.

## Optional private control through ChatGPT

Downloading AirCiller doesn’t enable this connection. Without it, AirCiller
sends no library metadata to OpenAI. If you set it up and enable it, your
private relay and the connected ChatGPT plugin process commands, relevant
titles, track details, progress and errors. That information reaches OpenAI.
Movies, audio, subtitle contents, file paths and AirPlay credentials don’t
pass through the plugin.

The Mac makes authenticated outbound requests to the relay. This opens no
new listening port on the Mac. A separately installed agent can open or
close AirCiller while you’re logged in and the Mac is awake, even with
the screen locked. It can’t unlock or wake the Mac. Turning off private
control disables both playback and app commands.
[Set up or remove private control](Docs/PRIVATE_REMOTE_CONTROL.md)

## Before you share diagnostics

AirCiller exports a local report only when you ask. It doesn’t send it
automatically. The report distinguishes a playback plan from tracks already
prepared on the Mac. Neither tells you what your TV displayed or your
speakers played. HLS timings and cache reuse measurements exclude movie
paths, titles, receiver identities and credentials.

The macOS log marks filenames, receivers, addresses and stream locations
as private. Review any log, report or screenshot yourself before sharing.
[Report a security issue privately](SECURITY.md)
