# Privacy

AirCiller has no AirCiller account, telemetry, analytics, advertising, or cloud library. It can check GitHub for signed app updates and can use OpenSubtitles.com when you explicitly ask it to find a subtitle.

## Data processed on the Mac

- Playlist, season membership and expansion, watched status, recent items, playback position, and file paths are stored in the app's local preferences. Folder scans run only when requested; there is no background library index.
- AirPlay credentials are stored in the macOS Keychain.
- PGS and VobSub subtitle OCR runs through Apple Vision. Its WebVTT result may remain in a local cache to avoid repeating recognition.
- OpenSubtitles API and account credentials are stored in the macOS Keychain. Downloaded subtitles remain in the local subtitle cache until you clear it.
- Session-specific VOD playlists and tracks are created in temporary storage and removed when the session ends or during later cleanup.
- Finalized HLS video and audio can remain in the local prepared-media cache for reuse. Settings > Storage shows its size and provides a limit, Off and Clear controls. The default retention limit is 16 GiB. Older entries can be removed when another movie needs disk space. Direct HDR MP4 preparations are not retained by this cache. Cache removal never removes original movies.

## Internet services

- Update checks request signed release metadata from GitHub. AirCiller asks before installing an update.
- OpenSubtitles searches happen only after you choose **Find on OpenSubtitles**. The first request contains the movie file fingerprint, file size, and requested language. If there is no exact match, AirCiller sends the search text shown in the search field. The movie itself is never uploaded.
- If you configure an OpenSubtitles account, AirCiller sends its username and password directly to OpenSubtitles over HTTPS to obtain a temporary login token. The token stays in memory and is discarded when the app closes.
- AirCiller downloads only the subtitle you select. OpenSubtitles applies its own account and download limits.

## Local network

During playback, AirCiller opens a temporary HTTP server on the local network so the Apple TV can read the file or VOD. The URL contains a random session path, and the server closes when playback stops. AirPlay requires this local transport without TLS; it is not exposed to the Internet and does not act as a permanent server.

## Optional private control through ChatGPT

This integration requires separate provisioning and explicit activation. It is
not enabled by downloading AirCiller. When enabled, ChatGPT and a private relay
process requested commands and the necessary library titles, track metadata,
playback position and errors. That information therefore reaches OpenAI through
the connected private plugin. Movies, audio, subtitle contents, local file paths
and AirPlay credentials are not sent through it.

AirCiller makes outbound authenticated requests to the relay; no new listener
opens on the playback Mac. A separately installed lifecycle agent can open or
normally close the fixed AirCiller app while the Mac is awake and the user is
logged in. Disabling Private control disables both playback and lifecycle
commands. It does not require uploading the library or running a background
media index. See [configuration and removal](Docs/PRIVATE_REMOTE_CONTROL.md).

## Logs

The macOS unified log may contain technical state, but filenames, receivers, addresses, and URIs are marked private. Before sharing diagnostics, review and remove any remaining personal data.

An exported local diagnostic distinguishes the planned route from a package already prepared on the Mac. The prepared route and track formats describe that package, not the sound or picture at the receiver. The report can also include HLS preparation timings and cache-hit status. These measurements contain no movie path/title, receiver identity or credentials. They are only exported when requested and are not transmitted automatically.

AirCiller does not send your library, diagnostics or credentials to its maintainer.
Without private control, it sends no library metadata to OpenAI. Data exchanged
with GitHub, OpenSubtitles and an explicitly enabled private plugin is limited to
the actions described above.
