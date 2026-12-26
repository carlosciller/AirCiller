# Interrupted seek and library downgrade (local evidence)

Baseline: 0.19.6. The reproduction starts at 3,600 seconds, seeks to 4,800,
receives a position observation, and loses control before the next periodic
history write. Play in the same window kept the new position, but Recents had
not saved it. This was a simulated coordinator failure, not a tvOS observation.

The [coordinator regression](../Tests/InterruptedSeekCoordinatorCheck.swift) distinguishes an observed
receiver position from a seek requested only on the Mac. It uses synthetic
discovery and intercepts preparation before any media or receiver connection.
It does not establish how frequently a real receiver reports positions.

## Recovery after two quick seeks

The coordinator-only reproduction skipped the helper's JSON boundary. On the
previous candidate, after two quick seeks, a delayed status could be rejected
for the slider yet still sent to the recovery callback. A synthetic helper
sequence accepting position 55 and then reporting the superseded target 45
failed the controller regression. The timeline and recovery callback now use
one seek-reconciliation decision. A rejected position is absent from the
observation; the receiver can still provide a play/pause state without a time.
Command echoes and the Mac timer do not establish a recovery position.

A separate coordinator case, with **no initial timing report**, previously
requested 4,800 on retry even though the session started at 3,600. Until the
receiver supplies an accepted position, the candidate falls back to the
requested session start, in movie time. It does not claim the TV reached that
point. The ordinary HLS preparation request is intercepted with original audio
and the selected subtitle; this is not an output test.

Limits: statuses have no seek generation. The settled policy intentionally
accepts receiver positions again after two seconds following an acknowledgement
(ten seconds from an unanswered request); it cannot distinguish a very late
status from a new physical-remote seek indefinitely. A lost control connection
also does not establish whether the TV stopped showing pictures. History
written before a crash or force-quit is not covered by the handled-error path.

Stop and episode replacement already reject output from retired helper sessions
by session ID. The seek repair did not change conversion eligibility. The
[later playback review](LIBRARY_REVIEW_2026_12.md) covers the separate issue
of an approved output surviving Stop on the same loaded title.

## Stop with an unconfirmed seek

The local bar moved to 12:15 after two requests, but the last accepted receiver
report was 08:51. A simulated connection failure saved 08:51; local and remote
Stop both saved 12:15 even before the helper acknowledged the request.

The bar still moves immediately. During an outstanding seek, periodic history
writes wait for an accepted observation. Stop uses the recovery point, including
the requested session start if no observation has arrived. An acknowledgement
alone does not advance it. Natural completion still marks the episode watched.

A local fixture recorded the outgoing request IDs, fed helper events back
through the production decoder and read both lists from isolated preferences.
All 24 combinations passed: local Stop, remote Stop, link failure and natural
end, each with normal playback, a pending seek, an acknowledgement, a stale
report, confirmation or confirmation followed by a stale report. This does
not establish what a particular tvOS version reports during a disconnect.

## What survived downgrading the data reader

Separate executables compiled from the library store and models at the 0.19.5
and 0.19.6 release tags shared a fresh UUID-scoped preferences domain:

| Step | Verified contents |
| --- | --- |
| 0.19.5 writes and reads | Expanded season, E2 before E1, E1 watched, E2 at 120/900, standalone movie after the episodes, English audio and Spanish subtitles. |
| 0.19.6 reads and writes | Same contents before the edit. Advanced E2 in both the queue and Recents to 240/900. |
| 0.19.5 reads again | Same order, watched flag and preferences; both records now at 240/900. No snapshot restoration. |

Only the PGS converter differs under Sources between these two releases.
This checks data compatibility, not the signed app's UI or an end-to-end
Sparkle downgrade. Both production bundles use the same preferences domain.
Launching a second copy in the daily account is not isolation. The isolated
test build is not the official binary. No official app was opened for this
exercise.

## Package and library round trip

Two separate exercises on 26 December tested parts of the rollback path:

- **Package only.** Verified local archives and feed signatures for
  0.20.0 (81) and 0.20.1 (82). Staged 81 → 82 → 81 → 82 in scratch.
  Each step passed strict, deep code signature verification and the
  executable hash matched the previous copy of that build. No app launched.
- **Library only.** Isolated readers and writers from those releases and
  the recovery revision `64c9b0e` passed two rounds through all three
  versions in a fresh preferences domain. The later edit at 389.5 seconds
  won over the earlier 245-second bookmark. The episode order, watched
  state, folded group, corrected title, languages, SDH and cache preference
  survived. The shell cleanup hook failed after all six stages;
  the disposable domain was then removed and checked separately.

Neither exercise verifies a launched, signed app or the Sparkle downgrade.
A real downgrade still requires a separate account or equivalent isolation,
with no access to the daily library.

## Full-movie continuity

For full-movie continuity, record just the version, route, whether credits were
reached and whether playback required intervention during ordinary viewing.
Short captured windows and a seek to the credits are not equivalent evidence.
