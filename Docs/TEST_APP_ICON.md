# Internal app identity

The approved 0.20 artwork is **02 · Panorámica**. Its 704 × 396 screen and
open beam share one axis. Production uses a white mark on yellow. Test keeps
the upper left and changes the lower right to a yellow mark on purple.
One diagonal cuts across both layers and the background. All GUI test
apps use this same design, without a badge or version number.

## Artwork and generation

`Resources/IconLayers/Yellow.icon` and `Purple.icon` are the editable
Icon Composer documents. In each one, `Assets/Pantalla.svg` is the frame
and `Assets/Haz.svg` is the beam. Keep the SVG paths identical across
palettes. The gradient, material and shadow settings live in `icon.json`.
Purple is the lower-right source, not the complete Test icon.

`Yellow.png` and `Purple.png` in the same directory are the full-bleed
1024 px exports from Icon Composer 27.3. They keep the rendering of the
approved glass layers stable without requiring Icon Composer at build time.
To review a future design edit with the same renderer, export both palettes
into a separate directory from the repository root:

```sh
tool="/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"
for palette in Yellow Purple; do
  "$tool" "$PWD/Resources/IconLayers/$palette.icon" --export-image \
    --output-file "/explicit/output/$palette.png" --platform macOS \
    --rendition Default --width 1024 --height 1024 --scale 1 --design-generation 27
done
```

After approval, update the two exports together. `Scripts/make_icon.swift`
renders in sRGB with a 100 px margin and one outside shadow. For Test, it
averages both colors on the seam and keeps the production alpha everywhere.
Each size is sampled directly from the 1024 px canvas. The two production
references are `Resources/AirCiller-1024.png` and `Resources/AirCiller.icns`.
Only the generated `AirCillerArtwork.png` and `AirCiller.icns` go into
the app. The editable documents and full-bleed exports stay in the project.

## Build modes

| Command | Bundle in `.build` | Icon |
| --- | --- | --- |
| `./build.sh` | `AirCiller.app` | Production |
| `./build.sh --candidate` | `AirCiller Test.app` | Test |
| `./build.sh --playback-checks` | `AirCiller Playback Checks.app` | Test |

The candidate is the normal interface with the `AIRCILLER_UI_CHECKS` compilation
flag, without the playback-check runner. Both internal modes use the already
allowlisted `local.carlosciller.AirCiller.PlaybackChecks` credential-client
identity. Do not run them concurrently. This avoids widening credential-service
trust to another application identifier.

UI candidates do not perform automatic device discovery or command-line
playback on launch. A local interface review must not contact a receiver
implicitly. Receiver checks use the separately authorized playback runner.

Internal bundles do not advertise movie-file or URL associations and have no
Sparkle feed/public key; their automatic update settings are disabled. The icon
is a visual distinction, **not a data sandbox**. Internal builds still need the
existing test launch/storage overrides when isolation is required. Neither mode
installs over the daily app, and neither changes its version or icon.

`Scripts/build_playback_capture.sh` builds command-line tools, not a Finder/Dock
app, so it needs no icon. The synthetic credential-integration and startup
benchmark bundles are also command-line fixtures. They are not user-facing
auxiliary applications.

## Other prototypes and old builds

For a newly built GUI prototype or future helper, generate this same icon before
signing, set `CFBundleIconFile` to the ICNS resource, then sign the resulting
bundle. Do not modify an existing signed bundle in place: that invalidates its
signature. Build a fresh replacement instead. Historical release archives,
Sparkle full/delta test copies and rollback apps retain their original artwork
and signatures.

To generate the two resources with the renderer compiled by the normal build:

```sh
.build/make-icon --test /explicit/output/Test.png /explicit/output/Test.icns
```

The output parent must already exist. Use the PNG for artwork/previews and the
ICNS for the app's icon. Production generation omits `--test`.

## Validation

`Tests/IconSmokeTest.swift` checks the shared SVG paths, deterministic
output for both modes, the approved production reference, transparent
edges and identical alpha. It checks the screen, beam and diagonal at
all eight PNG-backed ICNS entries, including the embedded 1024 px masters. It
writes private previews at 32, 64, 128, 256, 512 and 1024 pixels under
`.build/tests/icon-output`. Inspect the small previews and the running internal
app's Dock icon in addition to the automated checks. An icon change does not
establish playback acceptance.
