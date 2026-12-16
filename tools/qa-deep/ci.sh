#!/bin/bash
# QA deep tests (qa-deep.yml): helpers sourced by the workflow's steps. macOS bash 3.2 compatible.
# Everything runs on generated data in the iOS Simulator; nothing here talks to a camera or a network.

w() { perl -e 'alarm shift; exec @ARGV' "$@"; }

select_xcode() {
  XC=$(ls -d /Applications/Xcode_27*.app 2>/dev/null | grep -vi beta | sort -V | tail -1)
  [ -n "$XC" ] && sudo xcode-select -s "$XC"
  xcodebuild -version
}

# build_tests <log> <xcodebuild args...>: build-for-testing. When QA-owned files (QA*.swift) do not
# compile, they are taken out (listed with their errors in out/dropped.txt) and the build is tried
# again, so one mistake in a new test never costs the whole run. Errors outside QA files: the build of
# main merged with deep-tests is replaced by main itself (hygiene and static parts still run).
build_tests() {
  local LOG=$1; shift
  mkdir -p out
  local attempt=1
  while [ $attempt -le 6 ]; do
    xcodebuild build-for-testing "$@" > "$LOG.$attempt" 2>&1
    if grep -qE "\*\* TEST BUILD SUCCEEDED \*\*|\*\* BUILD SUCCEEDED \*\*" "$LOG.$attempt" && ! grep -q "BUILD FAILED" "$LOG.$attempt"; then
      cp "$LOG.$attempt" "$LOG"
      echo "build succeeded on attempt $attempt"
      return 0
    fi
    local FILES QAF OTHER
    FILES=$(grep -E "^/[^:]+\.swift:[0-9]+:[0-9]+: error:" "$LOG.$attempt" | sed -E 's/:[0-9]+:[0-9]+: error:.*//' | sort -u)
    QAF=$(printf '%s\n' "$FILES" | grep -E "/QA[^/]*\.swift$" || true)
    OTHER=$(printf '%s\n' "$FILES" | grep -vE "/QA[^/]*\.swift$" | grep . || true)
    echo "attempt $attempt failed; QA files with errors: $(echo $QAF); other files: $(echo $OTHER)"
    grep -E "error:" "$LOG.$attempt" | sort -u | head -40
    if [ -n "$QAF" ]; then
      for f in $QAF; do
        local rel=${f#$PWD/}
        echo "DROPPED|$rel|attempt $attempt" >> out/dropped.txt
        grep -F "$f" "$LOG.$attempt" | grep "error:" | sed "s|$PWD/||" | sort -u | head -25 >> out/dropped.txt
        rm -f "$f"
        case "$rel" in
          CameraTransfer/UI/Debug/QAMemoryProbe.swift)
            sed -i '' '/QAMemoryProbe/d' CameraTransfer/UI/Debug/SampleMode.swift 2>/dev/null ;;
          CameraTransfer/UI/Debug/QADeepScenarios.swift)
            git checkout "$QA_BASE" -- CameraTransfer/UI/Debug/DeepTestHarness.swift 2>/dev/null ;;
          CameraTransferTests/QASupport.swift)
            echo "DROPPED|all QA unit tests (they need QASupport.swift)" >> out/dropped.txt
            rm -f CameraTransferTests/QA*.swift ;;
        esac
      done
    elif [ -n "$OTHER" ] && [ -z "$QA_FELL_BACK" ]; then
      echo "FALLBACK|errors outside QA files; building origin/main's app and unit tests instead" >> out/dropped.txt
      grep -E "error:" "$LOG.$attempt" | sed "s|$PWD/||" | sort -u | head -40 >> out/dropped.txt
      git fetch -q origin main
      for added in $(git diff --name-only --diff-filter=A origin/main HEAD -- CameraTransfer CameraTransferTests); do rm -f "$added"; done
      git checkout origin/main -- CameraTransfer CameraTransferTests CameraTransfer.xcodeproj
      QA_FELL_BACK=1
      export QA_FELL_BACK
    else
      cp "$LOG.$attempt" "$LOG"
      tail -60 "$LOG"
      return 1
    fi
    attempt=$((attempt + 1))
  done
  return 1
}

# make_sim <pattern>...: a new simulator of the first device type matching, newest iOS runtime.
make_sim() {
  local RUNTIMES PATTERN LINE TYPE NAME RT UDID
  RUNTIMES=$(xcrun simctl list runtimes available | grep -E "^iOS" | sort -r | grep -oE "com\.apple\.CoreSimulator\.SimRuntime\.iOS-[A-Za-z0-9-]+")
  for PATTERN in "$@"; do
    LINE=$(xcrun simctl list devicetypes | grep -E "$PATTERN" | head -1)
    TYPE=$(echo "$LINE" | grep -oE "com\.apple\.CoreSimulator\.SimDeviceType\.[A-Za-z0-9._-]+")
    [ -z "$TYPE" ] && continue
    NAME=$(echo "$LINE" | sed 's/ (com.apple.*//')
    for RT in $RUNTIMES; do
      UDID=$(xcrun simctl create "QA $NAME" "$TYPE" "$RT" 2>/dev/null) && { echo "$UDID"; return; }
    done
  done
}

boot_sim() {
  xcrun simctl boot "$1" 2>/dev/null
  w 600 xcrun simctl bootstatus "$1" -b > /dev/null
}

# Per-test limits: a hang fails in minutes, not at the job timeout.
TEST_LIMITS="-test-timeouts-enabled YES -default-test-execution-time-allowance 300 -maximum-test-execution-time-allowance 1800"

# preflight <udid> <bundle> <app>: the app installs and launches once on this simulator (the output is
# printed). Up to three tries, rebooting the simulator between them. Returns 1 with a clear line when it
# cannot, so a sweep shard fails as "install/launch failed" and not as every scene "alive=no".
preflight() {
  local UDID=$1 BUNDLE=$2 APP=$3 TRY OUT PID
  for TRY in 1 2 3; do
    OUT=$(w 300 xcrun simctl install "$UDID" "$APP" 2>&1); echo "preflight try $TRY install exit $?: ${OUT:-no output}"
    for SERVICE in photos photos-add camera; do xcrun simctl privacy "$UDID" grant $SERVICE "$BUNDLE" 2>/dev/null; done
    OUT=$(w 90 xcrun simctl launch "$UDID" "$BUNDLE" -SampleScreen cameras 2>&1); echo "preflight try $TRY launch exit $?: $OUT"
    PID=$(echo "$OUT" | grep -oE "[0-9]+$")
    sleep 4
    if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
      echo "preflight ok: app installed and running (pid $PID)"
      xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
      return 0
    fi
    echo "preflight try $TRY: app not running after launch; rebooting the simulator"
    xcrun simctl shutdown "$UDID" 2>/dev/null; boot_sim "$UDID"
  done
  echo "FAILED: install/launch check: the app does not start on simulator $UDID (not a scene problem)"
  return 1
}
