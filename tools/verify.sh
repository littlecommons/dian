#!/bin/bash
#
# dian's verify command: vault harness, then unsigned iOS (with Watch) and
# macOS builds into scratch DerivedData, so it never locks the user's Xcode.
#
#   tools/verify.sh           everything (several minutes)
#   tools/verify.sh --quick   harness only
#
# Stops at the first failure and prints the tail of its log.
#
set -u
cd "$(dirname "$0")/.."

echo "== vault harness"
tools/vault-harness/run.sh || { echo "VERIFY FAILED: harness"; exit 1; }

[ "${1:-}" = "--quick" ] && { echo "VERIFY PASSED (harness only)"; exit 0; }

build() {
  local name="$1" dest="$2" log="/tmp/dian-verify-$1.log"
  echo "== $name build"
  if ! xcodebuild -project dian.xcodeproj -scheme dian \
      -destination "$dest" -configuration Debug \
      -derivedDataPath "/tmp/dian-claude-$name" -jobs 2 \
      ONLY_ACTIVE_ARCH=YES ARCHS=arm64 CODE_SIGNING_ALLOWED=NO \
      build > "$log" 2>&1; then
    grep -E "error:" "$log" | head -20
    tail -20 "$log"
    echo "VERIFY FAILED: $name build (log: $log)"
    exit 1
  fi
  tail -1 "$log"
}

build ios 'generic/platform=iOS Simulator'
build mac 'generic/platform=macOS'

echo "VERIFY PASSED (harness + iOS + macOS builds)"
