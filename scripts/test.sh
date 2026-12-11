#!/usr/bin/env bash
# Runs the EQ logic's tests, then the app's own (Deck's client, AppTests) on an iOS Simulator, which
# builds the app. SIMULATOR names another one: SIMULATOR='iPhone 17 Pro' scripts/test.sh
set -euo pipefail
cd "$(dirname "$0")/.."

swift test --package-path Packages/EQCore
xcodegen generate --quiet
xcodebuild test -scheme EQStudio -destination "platform=iOS Simulator,name=${SIMULATOR:-iPhone 17}" CODE_SIGNING_ALLOWED=NO -quiet
echo "All green."
