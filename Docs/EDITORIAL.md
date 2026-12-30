# Writing for AirCiller

Use this guide for the app, GitHub, support and release notes. It applies the
[principles of ISO 24495-1:2023](https://www.iso.org/standard/78907.html)
to this project. These are our editorial decisions, not a certification.

## Review a task

Pick a reader and one thing they want to do. For example, someone about to
clear the cache wants to know whether the original movie is safe.

1. **Relevant:** answer the question first. Include any cost, loss of quality,
   permission or irreversible effect before the decision.
2. **Findable:** put the answer where the decision happens. Use the actual
   menu and button names. Link to the exact section for exceptions.
3. **Understandable:** say who does what. Explain a technical term when it
   changes the choice. Keep codes, measurements and logs in details.
4. **Usable:** follow the instructions in order. Can the reader act, recognize
   success and recover if the action fails?

For a new or risky choice, ask someone unfamiliar with the change to find
the control and explain what will happen before using it. Don't coach them.
Record any misunderstanding in the PR and check the revised wording. If
you only reviewed the text yourself, say so. No readability score can
answer these questions.

## Match the context

- **App:** name the problem and offer an action that can help. For example,
  “The drive is unavailable. Reconnect it and choose **Retry**, or choose
  **Locate File…** if you moved the movie.” Don't offer a retry for an
  unsupported format. Check English and Spanish in the actual control,
  including narrow windows, counts and long names.
- **Public pages:** write in English. Task headings help people scan.
  On first use, spell out unfamiliar terms such as subtitles for deaf and
  hard-of-hearing viewers (SDH). Use the same labels as the app.
- **Technical records:** keep exact identifiers, versions and reproducible
  steps. Distinguish a local result, receiver state, sampled digital output
  and a person's observation. State what the test could not establish.

Use **original audio** only for an unchanged track. Lossless conversion
still changes the codec. State whether channels or Atmos information are
lost. Distinguish removing a list entry, clearing a prepared copy and
deleting a file. Check defaults against current code and saved preferences.

## Release history

Use the [release template](../Distribution/ReleaseNotes/TEMPLATE.md).
Explain what changed for the reader, when it applies and what to do. Keep
the version, date, limits and evidence consistent across the changelog,
GitHub and the packaged notes. A short fix can take one sentence.

After publication, distinguish an editorial revision from a software update.
Correct the changelog and, with permission, the GitHub description. Mark the
revision as editorial. Preserve historical requirements, the original tagged
notes, release dates, tags, archives and signed feeds. Never regenerate
downloads for a wording change.

## Checks

Run `./Scripts/check_publication.sh` from the repository root. It checks
local Markdown targets and release inventory alongside the existing publication
safeguards. The localization test checks matching keys and format arguments.
Review the meaning, navigation, translations and actual controls separately.
