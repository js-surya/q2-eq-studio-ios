#!/usr/bin/env bash
# Prints the notes for a GitHub release: how to install, then every user-facing change since the
# previous release, under New (feat:), Fixes (fix:) and Improvements (anything else, e.g. perf:).
# Housekeeping commits (chore/ci/docs/test, version bumps) are left out; empty sections aren't shown.
# Usage: scripts/release-notes.sh [REV]   (default HEAD; the previous release is the tag before it)
set -euo pipefail
cd "$(dirname "$0")/.."
rev="${1:-HEAD}"
previous=$(git describe --tags --abbrev=0 "$rev^" 2>/dev/null || true)

cat <<'NOTES'
## Install
Get Q2 Studio for iPhone and iPad from the **[TestFlight beta](https://testflight.apple.com/join/FEpafpXF)**. Open the link on your device and follow the steps, or build it from the source using the README.

Requires iOS / iPadOS 26 or later, and [EQ Studio](https://github.com/DiamondBond/q2-eq-studio) running on a Shanling Q2 with [Q2 Pod](https://github.com/DiamondBond/q2-pod).
NOTES

# Features land on develop, so pull-request-based notes would miss them: read the commit log.
changes=$(git log --no-merges --format='%s' ${previous:+$previous..}"$rev" \
  | grep -vE '^(chore|ci|docs|test)(\(|!|:)' \
  | grep -vE '^Release [0-9]' \
  | grep -vE '^Build [0-9]+$' || true)

# "fix(eq): Bands fold…" → "- Bands fold…"; capitalise only an all-lowercase first word (keeps iPhone, iPad).
tidy() { perl -pe 's/^[a-z]+(\([^)]*\))?!?: //; s/^([a-z])(?=[a-z]*(?:[^A-Za-z]|$))/\u$1/; s/^/- /'; }

section() {
  local title=$1 lines=$2
  [ -n "$lines" ] || return 0
  printf '\n## %s\n%s\n' "$title" "$(printf '%s\n' "$lines" | tidy)"
}

# The first release: what the app is, not every commit that built it.
if [ -z "$previous" ]; then
  printf '\n## The first beta\n%s\n' "In the first public beta, you can shape the Q2's EQ on your iPhone or iPad, pick a preset for your headphones, compare responses, and save presets to the card."
  exit 0
fi

kind() { printf '%s\n' "$changes" | grep -E "^$1(\(|!|:)" || true; }
section "New" "$(kind feat)"
section "Fixes" "$(kind fix)"
section "Improvements" "$(printf '%s\n' "$changes" | grep -vE '^(feat|fix)(\(|!|:)' | grep -v '^$' || true)"
