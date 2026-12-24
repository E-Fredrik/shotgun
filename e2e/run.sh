#!/bin/sh
# Runs every test. The UI tests are split over two simulators at once (three overloads a 16 GB Mac). Screenshots land in build/shots.
cd "$(dirname "$0")/.." || exit 1
e2e/build.sh build-for-testing | tee build/build.log; grep -q 'SUCCEEDED' build/build.log || exit 1
rm -rf build/shots build/results; mkdir -p build/shots build/results
trap 'kill $servers 2>/dev/null' EXIT
one() { # simulator, port, tests
  sim=$1 port=$2; shift 2; only=$(printf -- '-only-testing:%s ' "$@")
  TEST_RUNNER_SPOTIFY_PORT=$port xcodebuild test-without-building -project Shotgun.xcodeproj -scheme Shotgun -derivedDataPath build \
    -destination "platform=iOS Simulator,name=$sim" -parallel-testing-enabled NO -test-timeouts-enabled YES -maximum-test-execution-time-allowance 180 -resultBundlePath "build/results/$port.xcresult" $only 2>&1 |
    tee "build/results/$port.log" | grep --line-buffered -E "error: |Test [Cc]ase .*(passed|failed)|[✘]|Test run with|\*\* TEST" | sed "s/^/[$sim] /" | cut -c1-260
  xcrun xcresulttool export attachments --path "build/results/$port.xcresult" --output-path "build/shots/$port" >/dev/null 2>&1
}
for p in 9101 9102; do python3 e2e/fake_spotify.py $p & servers="$servers $!"; done
one "iPhone 17" 9101 ${A:-ShotgunUITests/DriveTests ShotgunUITests/PlaceTests ShotgunUITests/StopTests ShotgunUITests/MapTests ShotgunUITests/LeavingTests} & a=$!
one "iPhone Air" 9102 ${B:-ShotgunTests ShotgunUITests/MusicTests ShotgunUITests/CarTests ShotgunUITests/RestTests} & b=$!
wait $a $b
python3 - <<'P'
import json, pathlib, shutil
for m in pathlib.Path("build/shots").glob("*/manifest.json"):
    for t in json.loads(m.read_text()):
        for a in t["attachments"]: 
            n = a["suggestedHumanReadableName"].rsplit("_", 2)[0]
            if n.split("-")[0] in ("drive", "place", "car", "music", "stop", "map"): shutil.copy(m.parent / a["exportedFileName"], f"build/shots/{n}.png")
P
! grep -lE '\*\* TEST .*FAILED' build/results/*.log
