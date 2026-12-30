#!/bin/zsh
set -euo pipefail

# The development encoder only creates synthetic inputs. Everything under test
# uses the same pinned binaries as AirCiller. No user media or receiver needed.
project_dir="${0:A:h:h}"
if (( $# != 1 )) || [[ "$1" != /* || ! -f "$1" || ! -x "$1" ]]; then
  echo "Usage: $0 /absolute/path/to/development/ffmpeg" >&2
  exit 2
fi
if [[ "${AIRCILLER_TEST_STORAGE_CHILD:-}" != "${0:A}" ]]; then
  exec python3 -B "$project_dir/Scripts/test_storage.py" run -- "${0:A}" "$1"
fi

source "$project_dir/Scripts/development_tools.zsh"
source "$project_dir/Scripts/preparation_sources.zsh"
require_engine
engine="$engine_path/ffmpeg/bin"
run_dir="$(python3 -B "$project_dir/Scripts/test_storage.py" benchmark performance)"
cd "$run_dir"
echo "Local media check: $run_dir"
sources=("${preparation_sources[@]}" "$project_dir/Sources/DirectPreparationCache.swift"
         "$project_dir/Tests/LocalMediaRoundTrip.swift")
shasum -a 256 "${sources[@]}" "$0" "$1" "$engine/ffmpeg" "$engine/ffprobe" > sources.txt
xcrun swiftc -target arm64-apple-macosx14.0 -parse-as-library -swift-version 6 \
  -module-cache-path "$project_dir/.build/test-module-cache" -D AIRCILLER_STANDALONE_TESTS \
  -warn-concurrency -strict-concurrency=complete -warnings-as-errors "${sources[@]}" -o round-trip

print -r '1
00:00:00,500 --> 00:00:01,600
First caption

2
00:00:04,200 --> 00:00:08,100
Boundary caption

3
00:00:46,500 --> 00:00:47,875
Final caption' > captions.srt
inputs=(-nostdin -v error -n -f lavfi -i testsrc2=s=320x180:r=24:d=48
        -f lavfi -i sine=frequency=617:sample_rate=48000:duration=48 -i captions.srt
        -map 0:v -map 1:a -map 2:s -metadata:s:s:0 language=eng -threads 2 -c:s srt -preset ultrafast -g 144)
"$1" "${inputs[@]}" -c:v libx264 -pix_fmt yuv420p -bf 0 -c:a aac -ac 2 hls.mkv
"$1" "${inputs[@]}" -c:v libx265 -vf format=yuv420p10le,setparams=color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc \
  -x265-params 'pools=2:frame-threads=2:log-level=error:colorprim=9:transfer=16:colormatrix=9' \
  -color_primaries bt2020 -colorspace bt2020nc -color_trc smpte2084 -c:a eac3 -ac 6 -b:a 448k direct.mkv
shasum -a 256 hls.mkv direct.mkv > originals.sha256
AIRCILLER_TEST_FFMPEG="$engine/ffmpeg" AIRCILLER_TEST_FFPROBE="$engine/ffprobe" \
  ./round-trip | tee preparation.txt
for mode in hls direct; do
  python3 -B "$project_dir/Scripts/verify_stream_copy.py" "$mode.mkv" "$mode-hot" "$engine" | tee "$mode.json"
done
shasum -a 256 -c originals.sha256
print "Local media round trip: OK"
