#!/bin/sh
# Quiet build: e2e/build.sh [build|build-for-testing]. Prints only problems in our own files and the result.
cd "$(dirname "$0")/.." && xcodebuild -project Shotgun.xcodeproj -scheme Shotgun -destination "platform=iOS Simulator,name=${SIM:-iPhone 17}" -derivedDataPath build "${1:-build}" 2>&1 |
  grep -E '^/.*(error|warning): |\*\* .* \*\*|^error' | sort -u | cut -c1-300
