#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
node_path="${AIRCILLER_NODE:-$(command -v node || true)}"
expected_node_version="$(< "$project_dir/.node-version")"
if [[ ! -x "$node_path" || "$("$node_path" --version)" != "v$expected_node_version" ]]; then
  echo "Node $expected_node_version is required for the private-control checks. Set AIRCILLER_NODE to that executable." >&2
  exit 2
fi
PYTHONDONTWRITEBYTECODE=1 python3 "$project_dir/Tests/TestStorageTest.py"
python3 -B "$project_dir/Tests/ReleaseStorageTest.py"
python3 "$project_dir/Scripts/test_storage.py" clean
python3 "$project_dir/Tests/CIValidationTest.py"
build_dir="$project_dir/.build"
test_dir="$build_dir/tests"
module_cache="$build_dir/test-module-cache"
swiftc_path="$(xcrun --find swiftc)"
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"

if [[ ! -f "$project_dir/VendorPython/.airciller-python-executable" ]]; then
  echo "VendorPython is missing. Run ./Scripts/bootstrap_dependencies.sh." >&2
  exit 2
fi

if [[ ! -d "$project_dir/.build/dependencies/Sparkle-2.9.6/Sparkle.framework" ]]; then
  echo "Sparkle is missing. Run ./Scripts/bootstrap_sparkle.sh." >&2
  exit 2
fi

engine_path="$project_dir/.build/dependencies/AirCillerEngine-ffmpeg-9.0.1-python-3.13.15"
if [[ ! -x "$engine_path/ffmpeg/bin/ffmpeg" \
  || ! -x "$engine_path/ffmpeg/bin/ffprobe" \
  || ! -x "$engine_path/airplay/python/bin/python3" ]]; then
  echo "The bundled playback engine is missing. Run ./Scripts/bootstrap_engine.sh." >&2
  exit 2
fi

mkdir -p "$test_dir" "$module_cache" "$build_dir/python-cache"

"$project_dir/Scripts/requirements_lock.sh" check
"$engine_path/airplay/python/bin/python3" -I -B "$project_dir/Tests/BuildPipTest.py"
"$engine_path/airplay/python/bin/python3" -I -B "$project_dir/Tests/PythonInstallerPruningTest.py"

common_swift_arguments=(
  -sdk "$sdk_path"
  -target arm64-apple-macosx14.0
  -module-cache-path "$module_cache"
  -parse-as-library
  -swift-version 6
  -warn-concurrency
  -strict-concurrency=complete
  -warnings-as-errors
)

compile_and_run() {
  local name="$1"
  shift
  "$swiftc_path" "${common_swift_arguments[@]}" "$@" -o "$test_dir/$name"
  "$test_dir/$name"
}

plutil -lint "$project_dir/Info.plist"
plutil -lint \
  "$project_dir/Resources/en.lproj/Localizable.strings" \
  "$project_dir/Resources/es.lproj/Localizable.strings" \
  "$project_dir/Resources/en.lproj/InfoPlist.strings" \
  "$project_dir/Resources/es.lproj/InfoPlist.strings"
xcrun swift-format lint --strict --recursive \
  "$project_dir/Sources" \
  "$project_dir/Tests" \
  "$project_dir/Scripts/make_icon.swift"

compile_and_run authorization \
  "$project_dir/Sources/AirPlayAuthorizationRetryPolicy.swift" \
  "$project_dir/Tests/AirPlayAuthorizationRetryPolicySmokeTest.swift"
compile_and_run pairing-intent \
  "$project_dir/Sources/AirPlayPairingIntent.swift" \
  "$project_dir/Tests/AirPlayPairingIntentSmokeTest.swift"
compile_and_run pairing-lifecycle \
  "$project_dir/Sources/AirPlayPairingLifecycle.swift" \
  "$project_dir/Tests/AirPlayPairingLifecycleSmokeTest.swift"
compile_and_run authorization-preflight \
  "$project_dir/Sources/PlaybackAuthorizationPreflight.swift" \
  "$project_dir/Tests/PlaybackAuthorizationPreflightSmokeTest.swift"
compile_and_run seek-reconciliation \
  "$project_dir/Sources/AirPlaySeekReconciliation.swift" \
  "$project_dir/Tests/AirPlaySeekReconciliationSmokeTest.swift"
compile_and_run seek-coalescer \
  "$project_dir/Sources/AirPlaySeekCoalescer.swift" \
  "$project_dir/Tests/AirPlaySeekCoalescerSmokeTest.swift"
compile_and_run airplay-controller-stop \
  -D AIRCILLER_CONTROLLER_TESTS -framework Security \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/BundledEngine.swift" \
  "$project_dir/Sources/ProcessDataBuffer.swift" \
  "$project_dir/Sources/CancellableProcess.swift" \
  "$project_dir/Sources/CapturedProcess.swift" \
  "$project_dir/Sources/CredentialServiceClient.swift" \
  "$project_dir/Sources/AirPlayCredentialStore.swift" \
  "$project_dir/Sources/AirPlayPairingIntent.swift" \
  "$project_dir/Sources/AirPlayPairingLifecycle.swift" \
  "$project_dir/Sources/AirPlaySeekReconciliation.swift" \
  "$project_dir/Sources/AirPlaySeekCoalescer.swift" \
  "$project_dir/Sources/HelperCommandWriter.swift" \
  "$project_dir/Sources/AirPlayController.swift" \
  "$project_dir/Tests/AirPlayControllerStopSmokeTest.swift"
compile_and_run helper-command-writer \
  "$project_dir/Sources/HelperCommandWriter.swift" \
  "$project_dir/Tests/HelperCommandWriterSmokeTest.swift"
compile_and_run launch-options \
  "$project_dir/Sources/AirCillerLaunchOptions.swift" \
  "$project_dir/Tests/LaunchOptionsSmokeTest.swift"
compile_and_run playback-command-availability \
  "$project_dir/Sources/PlaybackCommandAvailability.swift" \
  "$project_dir/Tests/PlaybackCommandAvailabilitySmokeTest.swift"
compile_and_run session-presentation \
  "$project_dir/Sources/SessionPresentation.swift" \
  "$project_dir/Tests/SessionPresentationSmokeTest.swift"
compile_and_run movie-playback-timeline \
  "$project_dir/Sources/MoviePlaybackTimeline.swift" \
  "$project_dir/Tests/MoviePlaybackTimelineSmokeTest.swift"
compile_and_run lossless-decoder-guard \
  "$project_dir/Tests/LosslessValidation/LosslessDecoderGuard.swift" \
  "$project_dir/Tests/LosslessDecoderGuardSmokeTest.swift"
compile_and_run lossless-decoder-pipe \
  "$project_dir/Sources/VODBuildProcess.swift" \
  "$project_dir/Tests/LosslessValidation/LosslessDecoderGuard.swift" \
  "$project_dir/Tests/LosslessValidation/LosslessDecoderPipe.swift" \
  "$project_dir/Tests/LosslessDecoderPipeSmokeTest.swift"
compile_and_run strict-decoder-diagnostics \
  "$project_dir/Sources/VODBuildProcess.swift" \
  "$project_dir/Tests/StrictDecoderDiagnosticsSmokeTest.swift"
compile_and_run error-recovery \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Tests/AirCillerErrorRecoverySmokeTest.swift"
"$swiftc_path" -sdk "$sdk_path" -target arm64-apple-macosx14.0 \
  -module-cache-path "$module_cache" -swift-version 6 -strict-concurrency=complete \
  -warnings-as-errors "$project_dir/Scripts/make_icon.swift" -o "$test_dir/make-icon"
compile_and_run icon "$project_dir/Tests/IconSmokeTest.swift"
compile_and_run track-settings \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/TrackSettings.swift" \
  "$project_dir/Tests/TrackSettingsSmokeTest.swift"
compile_and_run remote-command-ledger \
  "$project_dir/Sources/RemoteCommandLedger.swift" \
  "$project_dir/Tests/RemoteCommandLedgerSmokeTest.swift"
compile_and_run remote-command-contract \
  "$project_dir/Sources/RemoteCommand.swift" \
  "$project_dir/Tests/RemoteCommandSmokeTest.swift"
compile_and_run remote-command-envelope \
  "$project_dir/Sources/RemoteCommand.swift" \
  "$project_dir/Sources/RemoteCommandLedger.swift" \
  "$project_dir/Sources/RemoteCommandEnvelope.swift" \
  "$project_dir/Tests/RemoteCommandEnvelopeSmokeTest.swift"
compile_and_run remote-library-index \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/RemoteLibraryIndex.swift" \
  "$project_dir/Tests/RemoteLibraryIndexSmokeTest.swift"
compile_and_run playlist-audio-consent \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/PlaylistAudioConsent.swift" \
  "$project_dir/Tests/PlaylistAudioConsentSmokeTest.swift"
compile_and_run pcm-audio-eligibility \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Tests/PCMAudioEligibilitySmokeTest.swift"
compile_and_run playback-check-model \
  "$project_dir/Sources/MediaFileTypes.swift" \
  "$project_dir/Sources/PlaybackStartupTrace.swift" \
  "$project_dir/Tests/PlaybackChecks/PlaybackCheckCacheEvidence.swift" \
  "$project_dir/Tests/PlaybackChecks/PlaybackCheckModel.swift" \
  "$project_dir/Tests/PlaybackCheckModelSmokeTest.swift"
compile_and_run media-file-types \
  "$project_dir/Sources/MediaFileTypes.swift" \
  "$project_dir/Tests/MediaFileTypesSmokeTest.swift"
compile_and_run capture-policy \
  "$project_dir/Tests/PlaybackCapture/CapturePolicy.swift" \
  "$project_dir/Tests/CapturePolicySmokeTest.swift"
compile_and_run capture-tone-frequency \
  "$project_dir/Tests/PlaybackCapture/CapturePolicy.swift" \
  "$project_dir/Tests/CaptureToneFrequencySmokeTest.swift"
compile_and_run update-configuration \
  "$project_dir/Sources/UpdateConfiguration.swift" \
  "$project_dir/Tests/UpdateConfigurationSmokeTest.swift"
compile_and_run update-availability \
  "$project_dir/Sources/UpdateAvailability.swift" \
  "$project_dir/Tests/UpdateAvailabilitySmokeTest.swift"
compile_and_run power-assertion \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/PlaybackPowerAssertion.swift" \
  "$project_dir/Tests/PlaybackPowerAssertionSmokeTest.swift"
compile_and_run cancellable-process \
  "$project_dir/Sources/CancellableProcess.swift" \
  "$project_dir/Tests/CancellableProcessSmokeTest.swift"
compile_and_run process-buffer \
  "$project_dir/Sources/ProcessDataBuffer.swift" \
  "$project_dir/Tests/ProcessDataBufferSmokeTest.swift"
compile_and_run captured-process \
  "$project_dir/Sources/ProcessDataBuffer.swift" \
  "$project_dir/Sources/CancellableProcess.swift" \
  "$project_dir/Sources/CapturedProcess.swift" \
  "$project_dir/Tests/CapturedProcessSmokeTest.swift"
compile_and_run credential-store \
  -framework Security \
  "$project_dir/Sources/CredentialServiceClient.swift" \
  "$project_dir/Sources/AirPlayCredentialStore.swift" \
  "$project_dir/Tests/AirPlayCredentialStoreSmokeTest.swift"
compile_and_run opensubtitles-credential-store \
  -framework Security \
  "$project_dir/Sources/OpenSubtitlesCredentialStore.swift" \
  "$project_dir/Tests/OpenSubtitlesCredentialStoreSmokeTest.swift"
compile_and_run opensubtitles-service \
  -framework Security \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/AirCillerStorage.swift" \
  "$project_dir/Sources/OpenSubtitlesCredentialStore.swift" \
  "$project_dir/Sources/BoundedHTTPResponse.swift" \
  "$project_dir/Sources/OpenSubtitlesService.swift" \
  "$project_dir/Tests/OpenSubtitlesServiceSmokeTest.swift"
compile_and_run bounded-http-response \
  "$project_dir/Sources/BoundedHTTPResponse.swift" \
  "$project_dir/Tests/BoundedHTTPResponseSmokeTest.swift"
compile_and_run opensubtitles-redirect \
  -framework Security \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/AirCillerStorage.swift" \
  "$project_dir/Sources/OpenSubtitlesCredentialStore.swift" \
  "$project_dir/Sources/BoundedHTTPResponse.swift" \
  "$project_dir/Sources/OpenSubtitlesService.swift" \
  "$project_dir/Tests/OpenSubtitlesRedirectSmokeTest.swift"
compile_and_run airplay-runtime-probe \
  "$project_dir/Sources/AirPlayRuntimeProbe.swift" \
  "$project_dir/Tests/AirPlayRuntimeProbeSmokeTest.swift"
AIRCILLER_TEST_FFMPEG=/bin/sh AIRCILLER_TEST_FFPROBE=/bin/sh compile_and_run bundled-engine \
  "$project_dir/Sources/BundledEngine.swift" \
  "$project_dir/Tests/BundledEngineSmokeTest.swift"
AIRCILLER_TEST_FFMPEG=/bin/sh AIRCILLER_TEST_FFPROBE=/bin/sh compile_and_run standalone-engine \
  -D AIRCILLER_STANDALONE_TESTS \
  "$project_dir/Sources/BundledEngine.swift" \
  "$project_dir/Tests/BundledEngineSmokeTest.swift"
AIRCILLER_TEST_FFMPEG=relative/ffmpeg AIRCILLER_TEST_FFPROBE=/nonexistent/ffprobe \
  "$test_dir/standalone-engine"
compile_and_run media-analysis-tasks \
  "$project_dir/Sources/MediaAnalysisTasks.swift" \
  "$project_dir/Tests/MediaAnalysisTasksSmokeTest.swift"
compile_and_run component-manager \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/ProcessDataBuffer.swift" \
  "$project_dir/Sources/CancellableProcess.swift" \
  "$project_dir/Sources/CapturedProcess.swift" \
  "$project_dir/Sources/AirPlayRuntimeProbe.swift" \
  "$project_dir/Sources/BundledEngine.swift" \
  "$project_dir/Sources/DiagnosticsReport.swift" \
  "$project_dir/Sources/ManagedComponentModels.swift" \
  "$project_dir/Sources/ComponentManager.swift" \
  "$project_dir/Tests/ComponentManagerSmokeTest.swift"
compile_and_run library-recovery-archive \
  "$project_dir/Sources/LibraryRecoveryArchive.swift" \
  "$project_dir/Tests/LibraryRecoveryArchiveSmokeTest.swift"
compile_and_run library-recovery \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/HistoryStore.swift" \
  "$project_dir/Sources/LibraryRecoveryArchive.swift" \
  "$project_dir/Sources/LibraryRecovery.swift" \
  "$project_dir/Tests/LibraryRecoverySmokeTest.swift"
compile_and_run history-store \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/HistoryStore.swift" \
  "$project_dir/Tests/HistoryStoreSmokeTest.swift"
compile_and_run native-undo-commands \
  "$project_dir/Sources/NativeUndoCommands.swift" \
  "$project_dir/Tests/NativeUndoCommandsSmokeTest.swift"
compile_and_run library-list-undo \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/HistoryStore.swift" \
  "$project_dir/Sources/LibraryListUndo.swift" \
  "$project_dir/Tests/LibraryListUndoSmokeTest.swift"
compile_and_run season-folder \
  "$project_dir/Sources/MediaFileTypes.swift" \
  "$project_dir/Sources/SeasonFolder.swift" \
  "$project_dir/Tests/SeasonFolderSmokeTest.swift"
compile_and_run season-continuation \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/SeasonContinuation.swift" \
  "$project_dir/Tests/SeasonContinuationSmokeTest.swift"
compile_and_run chapter-skip \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/ChapterSkip.swift" \
  "$project_dir/Tests/ChapterSkipSmokeTest.swift"
"$project_dir/Scripts/check_library_coordinator.sh"
# The HTTPS fixture starts only its isolated coordinator and loopback servers.
# It never invokes provisioners, Keychain, launch agents or media receivers.
"$node_path" --test "$project_dir"/PrivateRemote/*.test.mjs
"$swiftc_path" "${common_swift_arguments[@]}" \
  "$project_dir/PrivateRemote/Lifecycle.swift" -o "$test_dir/private-lifecycle"
compile_and_run local-network-route \
  "$project_dir/Sources/LocalNetworkRoute.swift" \
  "$project_dir/Tests/LocalNetworkRouteSmokeTest.swift"
compile_and_run network-address-identity \
  "$project_dir/Sources/NetworkAddressIdentity.swift" \
  "$project_dir/Tests/NetworkAddressIdentitySmokeTest.swift"
compile_and_run storage \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/AirCillerStorage.swift" \
  "$project_dir/Tests/AirCillerStorageSmokeTest.swift"
compile_and_run storage-recovery \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/AirCillerStorage.swift" \
  "$project_dir/Sources/PreparedCacheSettingsState.swift" \
  "$project_dir/Tests/StorageRecoverySmokeTest.swift"
compile_and_run subtitle-ocr-text \
  "$project_dir/Sources/SubtitleOCRTextNormalizer.swift" \
  "$project_dir/Tests/SubtitleOCRTextNormalizerSmokeTest.swift"
compile_and_run ass-subtitles \
  "$project_dir/Sources/ASSSubtitleConverter.swift" \
  "$project_dir/Tests/ASSSubtitleConverterSmokeTest.swift"
compile_and_run localization \
  "$project_dir/Tests/LocalizationSmokeTest.swift"
compile_and_run track-metadata \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Tests/TrackMetadataSmokeTest.swift"
compile_and_run subtitle-fallback \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Tests/SubtitleFallbackSmokeTest.swift"
compile_and_run vod-command-builder \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/VODCommandBuilder.swift" \
  "$project_dir/Tests/VODCommandBuilderSmokeTest.swift"
AIRCILLER_TEST_FFMPEG="$engine_path/ffmpeg/bin/ffmpeg" compile_and_run attached-artwork-probe \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/ProcessDataBuffer.swift" \
  "$project_dir/Sources/CancellableProcess.swift" \
  "$project_dir/Sources/ManagedComponentModels.swift" \
  "$project_dir/Sources/BundledEngine.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/MediaFileTypes.swift" \
  "$project_dir/Sources/MediaProbeService.swift" \
  "$project_dir/Sources/ExternalVobSub.swift" \
  "$project_dir/Tests/AttachedArtworkProbeSmokeTest.swift"
compile_and_run diagnostics-report \
  "$project_dir/Sources/DiagnosticsReport.swift" \
  "$project_dir/Tests/DiagnosticsReportSmokeTest.swift"
compile_and_run media-probe-validation \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/ProcessDataBuffer.swift" \
  "$project_dir/Sources/CancellableProcess.swift" \
  "$project_dir/Sources/BundledEngine.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/MediaFileTypes.swift" \
  "$project_dir/Sources/MediaProbeService.swift" \
  "$project_dir/Sources/ExternalVobSub.swift" \
  "$project_dir/Tests/MediaProbeValidationSmokeTest.swift"
export AIRCILLER_TEST_FFPROBE="$engine_path/ffmpeg/bin/ffprobe"
compile_and_run media-probe-cancellation \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/ProcessDataBuffer.swift" \
  "$project_dir/Sources/CancellableProcess.swift" \
  "$project_dir/Sources/BundledEngine.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/MediaAnalysisTasks.swift" \
  "$project_dir/Sources/MediaFileTypes.swift" \
  "$project_dir/Sources/MediaProbeService.swift" \
  "$project_dir/Sources/ExternalVobSub.swift" \
  "$project_dir/Tests/MediaProbeCancellationSmokeTest.swift"
unset AIRCILLER_TEST_FFPROBE
compile_and_run subtitle-ocr-cancellation \
  "$project_dir/Sources/SubtitleOCRTextNormalizer.swift" \
  "$project_dir/Sources/SubtitleOCRService.swift" \
  "$project_dir/Tests/SubtitleOCRCancellationSmokeTest.swift"
export AIRCILLER_TEST_FFPROBE="$engine_path/ffmpeg/bin/ffprobe"
compile_and_run stream-diagnostics \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/ProcessDataBuffer.swift" \
  "$project_dir/Sources/CancellableProcess.swift" \
  "$project_dir/Sources/BundledEngine.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/MediaFileTypes.swift" \
  "$project_dir/Sources/MediaProbeService.swift" \
  "$project_dir/Sources/ExternalVobSub.swift" \
  "$project_dir/Sources/VODBuildProcess.swift" \
  "$project_dir/Sources/StreamDiagnostics.swift" \
  "$project_dir/Sources/HLSAudioTimelineInfo.swift" \
  "$project_dir/Sources/SubtitleService.swift" \
  "$project_dir/Sources/ASSSubtitleConverter.swift" \
  "$project_dir/Sources/PGSSubtitleConverter.swift" \
  "$project_dir/Sources/SubtitleOCRService.swift" \
  "$project_dir/Sources/SubtitleOCRTextNormalizer.swift" \
  "$project_dir/Sources/AirCillerStorage.swift" \
  "$project_dir/Tests/StreamDiagnosticsSmokeTest.swift"
unset AIRCILLER_TEST_FFPROBE
compile_and_run http-server \
  -D AIRCILLER_HTTP_TESTS \
  -framework Network \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/HTTPServerTelemetry.swift" \
  "$project_dir/Sources/LocalNetworkRoute.swift" \
  "$project_dir/Sources/NetworkAddressIdentity.swift" \
  "$project_dir/Sources/LocalHTTPServer.swift" \
  "$project_dir/Tests/HTTPServerSmokeTest.swift"

compile_and_run bitmap-timeline \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/ProcessDataBuffer.swift" \
  "$project_dir/Sources/CancellableProcess.swift" \
  "$project_dir/Sources/BundledEngine.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/MediaFileTypes.swift" \
  "$project_dir/Sources/MediaProbeService.swift" \
  "$project_dir/Sources/ExternalVobSub.swift" \
  "$project_dir/Sources/HLSAudioTimelineInfo.swift" \
  "$project_dir/Sources/SubtitleService.swift" \
  "$project_dir/Sources/ASSSubtitleConverter.swift" \
  "$project_dir/Sources/PGSSubtitleConverter.swift" \
  "$project_dir/Sources/SubtitleOCRService.swift" \
  "$project_dir/Sources/SubtitleOCRTextNormalizer.swift" \
  "$project_dir/Sources/AirCillerStorage.swift" \
  "$project_dir/Tests/BitmapTimelineSmokeTest.swift"

compile_and_run startup-trace \
  "$project_dir/Sources/PlaybackStartupTrace.swift" \
  "$project_dir/Tests/PlaybackStartupTraceSmokeTest.swift"
compile_and_run prepared-media-cache \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/HLSAudioTimelineInfo.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/PreparedMediaCache.swift" \
  "$project_dir/Tests/PreparedMediaCacheSmokeTest.swift"
export AIRCILLER_TEST_FFMPEG="$engine_path/ffmpeg/bin/ffmpeg"
compile_and_run direct-preparation-cache \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/HLSAudioTimelineInfo.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/PreparedMediaCache.swift" \
  "$project_dir/Sources/DirectPreparationCache.swift" \
  "$project_dir/Tests/DirectPreparationCacheSmokeTest.swift"
compile_and_run hls-subtitle-preparation \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/ProcessDataBuffer.swift" \
  "$project_dir/Sources/CancellableProcess.swift" \
  "$project_dir/Sources/BundledEngine.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/MediaFileTypes.swift" \
  "$project_dir/Sources/MediaProbeService.swift" \
  "$project_dir/Sources/ExternalVobSub.swift" \
  "$project_dir/Sources/HLSAudioTimelineInfo.swift" \
  "$project_dir/Sources/SubtitleService.swift" \
  "$project_dir/Sources/ASSSubtitleConverter.swift" \
  "$project_dir/Sources/PGSSubtitleConverter.swift" \
  "$project_dir/Sources/SubtitleOCRService.swift" \
  "$project_dir/Sources/SubtitleOCRTextNormalizer.swift" \
  "$project_dir/Sources/AirCillerStorage.swift" \
  "$project_dir/Tests/HLSSubtitlePreparationSmokeTest.swift"
unset AIRCILLER_TEST_FFMPEG

compile_and_run direct-hdr-sample-tables \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/HDRConfigurationInjector.swift" \
  "$project_dir/Tests/DirectHDRSampleTableSmokeTest.swift"

compile_and_run hls-preparation-service \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/ProcessDataBuffer.swift" \
  "$project_dir/Sources/CancellableProcess.swift" \
  "$project_dir/Sources/BundledEngine.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/MediaFileTypes.swift" \
  "$project_dir/Sources/MediaProbeService.swift" \
  "$project_dir/Sources/ExternalVobSub.swift" \
  "$project_dir/Sources/VODBuildProcess.swift" \
  "$project_dir/Sources/VODCommandBuilder.swift" \
  "$project_dir/Sources/StreamDiagnostics.swift" \
  "$project_dir/Sources/HLSAudioTimelineInfo.swift" \
  "$project_dir/Sources/SubtitleService.swift" \
  "$project_dir/Sources/ASSSubtitleConverter.swift" \
  "$project_dir/Sources/PGSSubtitleConverter.swift" \
  "$project_dir/Sources/SubtitleOCRService.swift" \
  "$project_dir/Sources/SubtitleOCRTextNormalizer.swift" \
  "$project_dir/Sources/AirCillerStorage.swift" \
  "$project_dir/Sources/HDRConfigurationInjector.swift" \
  "$project_dir/Sources/PreparedMediaCache.swift" \
  "$project_dir/Sources/PlaybackStartupTrace.swift" \
  "$project_dir/Sources/HLSPreparationService.swift" \
  "$project_dir/Sources/HLSAudioTimeline.swift" \
  "$project_dir/Sources/CapturedProcess.swift" \
  "$project_dir/Tests/HLSPreparationServiceSmokeTest.swift"


compile_and_run flac-manifest \
  "$project_dir/Sources/Localization.swift" \
  "$project_dir/Sources/AirCillerError.swift" \
  "$project_dir/Sources/ProcessDataBuffer.swift" \
  "$project_dir/Sources/CancellableProcess.swift" \
  "$project_dir/Sources/BundledEngine.swift" \
  "$project_dir/Sources/MediaModels.swift" \
  "$project_dir/Sources/MediaFileTypes.swift" \
  "$project_dir/Sources/MediaProbeService.swift" \
  "$project_dir/Sources/ExternalVobSub.swift" \
  "$project_dir/Sources/HLSAudioTimelineInfo.swift" \
  "$project_dir/Sources/SubtitleService.swift" \
  "$project_dir/Sources/ASSSubtitleConverter.swift" \
  "$project_dir/Sources/PGSSubtitleConverter.swift" \
  "$project_dir/Sources/SubtitleOCRService.swift" \
  "$project_dir/Sources/SubtitleOCRTextNormalizer.swift" \
  "$project_dir/Sources/AirCillerStorage.swift" \
  "$project_dir/Tests/FLACManifestSmokeTest.swift"

python_path="$(< "$project_dir/VendorPython/.airciller-python-executable")"
PYTHONPATH="$project_dir/VendorPython" \
  "$python_path" -B "$project_dir/Tests/DependencySecurityTest.py"
PYTHONPATH="$project_dir/VendorPython" \
  "$python_path" -B -W error::ResourceWarning "$project_dir/Tests/ZeroconfCompatibilityTest.py"

PYTHONPATH="$project_dir/VendorPython" \
PYTHONPYCACHEPREFIX="$build_dir/python-cache" \
  "$python_path" -W error::ResourceWarning "$project_dir/Tests/AiohttpCompatibilityTest.py"
PYTHONDONTWRITEBYTECODE=1 "$python_path" "$project_dir/Tests/BundleSizeSmokeTest.py"
PYTHONPATH="$project_dir/VendorPython" \
PYTHONPYCACHEPREFIX="$build_dir/python-cache" \
  "$python_path" "$project_dir/Tests/AirPlayHelperSmokeTest.py"
PYTHONPYCACHEPREFIX="$build_dir/python-cache" \
  "$python_path" "$project_dir/Tests/PlaybackCheckLauncherSmokeTest.py"
PYTHONPYCACHEPREFIX="$build_dir/python-cache" \
  "$python_path" "$project_dir/Tests/PlaybackCaptureSmokeTest.py"
PYTHONPYCACHEPREFIX="$build_dir/python-cache" \
  "$python_path" "$project_dir/Tests/StreamCopySmokeTest.py"
PYTHONPYCACHEPREFIX="$build_dir/python-cache" \
  "$python_path" "$project_dir/Tests/PlaybackScenariosSmokeTest.py"
PYTHONPYCACHEPREFIX="$build_dir/python-cache" \
  "$python_path" "$project_dir/Tests/PlaybackAudioTimingSmokeTest.py"
PYTHONPYCACHEPREFIX="$build_dir/python-cache" \
  "$python_path" "$project_dir/Scripts/validate_truehd_hls.py" --self-test
PYTHONPYCACHEPREFIX="$build_dir/python-cache" \
  "$python_path" "$project_dir/Tests/PlaybackStartupSmokeTest.py"
PYTHONPYCACHEPREFIX="$build_dir/python-cache" \
  "$python_path" "$project_dir/Tests/SigningIdentitySmokeTest.py"
PYTHONPYCACHEPREFIX="$build_dir/python-cache" \
  "$python_path" "$project_dir/Tests/TestAppStagingSmokeTest.py"
PYTHONDONTWRITEBYTECODE=1 "$python_path" "$project_dir/Tests/LocalInstallerSmokeTest.py"
PYTHONPYCACHEPREFIX="$build_dir/python-cache" \
  "$python_path" "$project_dir/Tests/DistributionAuditSmokeTest.py"

# Typecheck the opt-in credential client without contacting XPC or Keychain.
"$swiftc_path" "${common_swift_arguments[@]}" -typecheck \
  "$project_dir/Sources/CredentialServiceClient.swift" "$project_dir/Tests/CredentialServiceProbe.swift"
xcrun clang -target arm64-apple-macosx14.0 -fblocks -Wall -Wextra -Werror -fsyntax-only \
  -D 'AC_SIGNER_FINGERPRINT="0000000000000000000000000000000000000000"' \
  "$project_dir/CredentialService/main.c"

xcrun clang -target arm64-apple-macosx14.0 -Wall -Wextra -Werror -c \
  "$project_dir/Tests/PlaybackChecks/KeychainInteraction.c" -o "$test_dir/playback-keychain-interaction.o"
compile_and_run playback-keychain-ui \
  -import-objc-header "$project_dir/Tests/PlaybackChecks/KeychainInteraction.h" \
  "$test_dir/playback-keychain-interaction.o" \
  "$project_dir/Tests/PlaybackCheckKeychainSmokeTest.swift"

# Check the opt-in hooks without building or launching a second app on every run.
"$swiftc_path" "${common_swift_arguments[@]}" \
  -typecheck -D AIRCILLER_PLAYBACK_CHECKS \
  -import-objc-header "$project_dir/Tests/PlaybackChecks/KeychainInteraction.h" \
  -F "$project_dir/.build/dependencies/Sparkle-2.9.6" \
  "$project_dir"/Sources/*.swift \
  "$project_dir/Tests/PlaybackChecks/PlaybackCheckModel.swift" \
  "$project_dir/Tests/PlaybackChecks/PlaybackCheckRunner.swift" \
  "$project_dir/Tests/PlaybackChecks/PlaybackCheckCacheEvidence.swift" \
  "$project_dir/Tests/PlaybackChecks/PlaybackCheckScenarios.swift" \
  "$project_dir/Tests/PlaybackChecks/BitmapCancellationCheck.swift"

# Compile the standalone capture tools without discovering or opening devices.
/bin/zsh "$project_dir/Scripts/build_playback_capture.sh"
"$project_dir/Scripts/check_publication.sh"
"$project_dir/build.sh"

test -f "$project_dir/.build/AirCiller.app/Contents/Resources/en.lproj/Localizable.strings"
test -f "$project_dir/.build/AirCiller.app/Contents/Resources/es.lproj/Localizable.strings"
test -x "$project_dir/.build/AirCiller.app/Contents/Resources/Engine/ffmpeg/bin/ffmpeg"
test -x "$project_dir/.build/AirCiller.app/Contents/Resources/Engine/ffmpeg/bin/ffprobe"
test -x "$project_dir/.build/AirCiller.app/Contents/Resources/Engine/airplay/python/bin/python3"
test "$(plutil -extract ACBundledEngineRequired raw "$project_dir/.build/AirCiller.app/Contents/Info.plist")" = "true"
# Shortcuts remains on its development branch until public signing is accepted.
test "$(plutil -extract ACShortcutsAvailable raw "$project_dir/.build/AirCiller.app/Contents/Info.plist")" = "false"
test ! -e "$project_dir/.build/AirCiller.app/Contents/Resources/Metadata.appintents"
test -f "$project_dir/.build/AirCiller.app/Contents/Resources/Engine/ffmpeg/LICENSES/FFmpeg-LGPL-2.1.txt"
test -f "$project_dir/.build/AirCiller.app/Contents/Resources/Engine/airplay/python/lib/python3.13/LICENSE.txt"
test "$(< "$project_dir/.build/AirCiller.app/Contents/Resources/VendorPython/.airciller-python-executable")" \
  = "Engine/airplay/python/bin/python3"
test -d "$project_dir/.build/AirCiller.app/Contents/Frameworks/Sparkle.framework"
test -f "$project_dir/.build/AirCiller.app/Contents/Resources/Legal/Sparkle-LICENSE.txt"
otool -L "$project_dir/.build/AirCiller.app/Contents/MacOS/AirCiller" | \
  grep -Eq '@rpath/Sparkle.framework/'
codesign --verify --deep --strict "$project_dir/.build/AirCiller.app"
"$engine_path/airplay/python/bin/python3" -I -B "$project_dir/Tests/BundledPythonPackagingTest.py"

echo "AirCiller local checks: OK"
