#!/bin/bash
# Interaction tests (.github/workflows/interaction-tests.yml): one simulator, build-for-testing once,
# then test-without-building. Usage: run.sh <iphone|ipad> [test filter, e.g. testA1_BestPhotos_DatesFromPresets]
# Everything runs on generated sample data in the iOS Simulator; nothing here talks to a network.
# macOS bash 3.2 compatible. Prints one line per test; exits 1 on any failure.

KIND=${1:-iphone}
FILTER=${2:-}
BUNDLE=com.davidharris.CameraTransfer
SCHEME=InteractionTests
mkdir -p out
SCRIPT_START=$(date +%s)

w() { perl -e 'alarm shift; exec @ARGV' "$@"; }

XC=$(ls -d /Applications/Xcode_27*.app 2>/dev/null | grep -vi beta | sort -V | tail -1)
[ -n "$XC" ] && sudo xcode-select -s "$XC"
xcodebuild -version

# A new simulator of the first device type that matches, on the newest iOS runtime.
make_sim() {
  local RUNTIMES PATTERN LINE TYPE NAME RT UDID
  RUNTIMES=$(xcrun simctl list runtimes available | grep -E "^iOS" | sort -r | grep -oE "com\.apple\.CoreSimulator\.SimRuntime\.iOS-[A-Za-z0-9-]+")
  for PATTERN in "$@"; do
    LINE=$(xcrun simctl list devicetypes | grep -E "$PATTERN" | head -1)
    TYPE=$(echo "$LINE" | grep -oE "com\.apple\.CoreSimulator\.SimDeviceType\.[A-Za-z0-9._-]+")
    [ -z "$TYPE" ] && continue
    NAME=$(echo "$LINE" | sed 's/ (com.apple.*//')
    for RT in $RUNTIMES; do
      UDID=$(xcrun simctl create "Interaction $NAME" "$TYPE" "$RT" 2>/dev/null) && { echo "$UDID"; return; }
    done
  done
}

if [ "$KIND" = "ipad" ]; then
  UDID=$(make_sim 'iPad Pro 1[13]-inch' 'iPad Air' 'iPad \(')
else
  UDID=$(make_sim 'iPhone [0-9]+ Pro \(' 'iPhone [0-9]+ \(')
fi
if [ -z "$UDID" ]; then
  echo "FAILED: no $KIND simulator could be created"; xcrun simctl list devicetypes | head -40; xcrun simctl list runtimes; exit 1
fi
echo "Simulator ($KIND): $UDID"
xcrun simctl boot "$UDID" 2>/dev/null
w 600 xcrun simctl bootstatus "$UDID" -b > /dev/null

echo "=== build-for-testing ==="
START=$(date +%s)
xcodebuild build-for-testing -project CameraTransfer.xcodeproj -scheme "$SCHEME" -derivedDataPath dd \
  -destination "platform=iOS Simulator,id=$UDID" CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" > out/build.log 2>&1
BUILD_EXIT=$?
echo "build exit $BUILD_EXIT after $(( $(date +%s) - START )) s"
if [ $BUILD_EXIT -ne 0 ]; then
  grep -E "error:" out/build.log | sort -u | head -40
  echo "---- last 50 lines of the build log ----"
  tail -50 out/build.log
  exit 1
fi

# The app can read and add to Photos in these tests (the library is the simulator's own, empty or synthetic).
APP=$(find dd/Build/Products -maxdepth 2 -name CameraTransfer.app | head -1)
if [ -n "$APP" ]; then
  w 300 xcrun simctl install "$UDID" "$APP"
  for SERVICE in photos photos-add; do xcrun simctl privacy "$UDID" grant $SERVICE "$BUNDLE" 2>/dev/null; done
fi

echo "=== tests (live output below; a test that hangs is named by the last START line) ==="
# FILTER is one test name, or a group: core, more, ticks (see the workflow), or empty for all of them.
case "$FILTER" in
  core)  PATTERN='^test(A[123]|B1|C1|D|E[12]|H[12])_' ;;
  more)  PATTERN='^test(F2|I|J[12]|K[12]|C2n|F1n|G1n|G2n)_' ;;
  ticks) PATTERN='^test(C2|F1|G1|G2|C2s|F1s|G1s|G2s)_' ;;
  quiet) PATTERN='^testQ[0-9]+_' ;;
  qcull) PATTERN='^testQ[67]_' ;;
  e2x5)  PATTERN='^testE2_'; ITER=5 ;;
  dates5) PATTERN='^test(A2|B1)_'; ITER=5 ;;
  "")    PATTERN='^test' ;;
  *)     PATTERN="^$FILTER\$" ;;
esac
ITER=${ITER:-1}
ITERARG=()
[ "$ITER" -gt 1 ] && ITERARG=(-test-iterations "$ITER")
ONLY=()
for NAME in $(grep -oE "func test[A-Za-z0-9_]+" CameraTransferUITests/InteractionTests.swift | sed 's/func //' | grep -E "$PATTERN"); do
  ONLY+=(-only-testing:"CameraTransferUITests/InteractionTests/$NAME")
done
echo "tests selected: $(( ${#ONLY[@]} )) (${FILTER:-all})"
START=$(date +%s)
rm -f out/test.exit
# The app (sample mode, -SampleHeartbeat) reports how long its main thread is blocked into this file, from a
# background thread, so even a main thread that never answers is named. Streamed to the log with a clock.
: > /tmp/sample-heartbeat.log
( tail -n 0 -F /tmp/sample-heartbeat.log 2>/dev/null | perl -ne 'BEGIN{$|=1} @t=localtime; printf("%02d:%02d:%02d %s",$t[2],$t[1],$t[0],$_)' | tee -a out/heartbeat-clock.log ) &
TAILPID=$!

# While a quiet cull test leaves the app alone (QUIET ... start), sample the app process from the Mac: the main
# thread's call graph names the code that holds it. Debug build, so symbols are there.
: > out/sampler-seen
(
  while true; do
    for SCENE in cull-bursts cull-review; do
      if grep -q "QUIET|$SCENE|.*|start" out/test.log 2>/dev/null && ! grep -qx "$SCENE" out/sampler-seen; then
        echo "$SCENE" >> out/sampler-seen
        sleep 4
        APPPID=$(pgrep -f "CameraTransfer.app/CameraTransfer -SampleScreen" | head -1)
        [ -z "$APPPID" ] && ps -axo pid,command | grep -i "CameraTransfer" | grep -v grep | cut -c1-200
        echo "SAMPLER|$SCENE|sampling pid ${APPPID:-none} for 10 s"
        if [ -n "$APPPID" ]; then
          sample "$APPPID" 10 -mayDie -file "out/sample-$SCENE.txt" > /dev/null 2>&1
          echo "SAMPLER|$SCENE|raw file: $(wc -l < out/sample-$SCENE.txt) lines; first 70 lines:"
          head -70 "out/sample-$SCENE.txt" | cut -c1-200
          echo "SAMPLER|$SCENE|every Thread line:"
          grep -n "Thread_\|main-thread\|Call graph" "out/sample-$SCENE.txt" | head -20 | cut -c1-200
          echo "SAMPLER|$SCENE|first 150 lines after Call graph:"
          awk '/Call graph:/ {on=1} on {print; n++} n>150 {exit}' "out/sample-$SCENE.txt" | cut -c1-200
          echo "SAMPLER|$SCENE|main thread call graph (top 140 lines)"
          awk '/com.apple.main-thread/ && !seen {on=1; seen=1} on && /^    [0-9]+ Thread_/ && !/main-thread/ {on=0} on {print}' "out/sample-$SCENE.txt" | head -140
          echo "SAMPLER|$SCENE|sort by top of stack"
          awk '/Sort by top of stack/ {on=1; n=0} on {print; n++} n>35 {on=0}' "out/sample-$SCENE.txt"
          echo "SAMPLER|$SCENE|end"
        fi
      fi
    done
    sleep 2
  done
) &
SAMPLERPID=$!

# Two more watchers (stall samples): (a) the first time the app's own heartbeat says its main thread has not
# answered for 5 s or more, and (b) when the test log has been silent for 50 s (a hung query). Each samples the
# app (and, for (b), the UI test runner) for 5 s and prints the main-thread call graph unfiltered.
: > out/stall-count
print_main() { # file: the sample output; prints the first thread (the main thread) of the call graph
  awk '/^Call graph:/ {on=1; print; next} on && /^    [0-9]+ Thread_/ {n++; if (n>1) exit} on {print; c++} c>260 {exit}' "$1" | cut -c1-210
}
stall_sample() { # label
  [ "$(wc -l < out/stall-count | tr -d ' ')" -ge 6 ] && return
  echo x >> out/stall-count
  APPPID=$(pgrep -f "CameraTransfer.app/CameraTransfer -SampleScreen" | head -1)
  RUNPID=$(pgrep -f "CameraTransferUITests-Runner" | head -1)
  N=$(wc -l < out/stall-count | tr -d ' ')
  echo "STALL|$1|app pid ${APPPID:-none}, runner pid ${RUNPID:-none}; sampling 5 s"
  if [ -n "$APPPID" ]; then
    sample "$APPPID" 5 -mayDie -file "out/stall-app-$N.txt" > /dev/null 2>&1
    echo "STALL|$1|APP main thread:"; print_main "out/stall-app-$N.txt"
  fi
  if [ -n "$RUNPID" ] && [ "$2" = "runner" ]; then
    sample "$RUNPID" 5 -mayDie -file "out/stall-runner-$N.txt" > /dev/null 2>&1
    echo "STALL|$1|TEST RUNNER main thread:"; print_main "out/stall-runner-$N.txt"
  fi
  echo "STALL|$1|end"
}
(
  LASTSAMPLE=0
  while true; do
    NOW=$(date +%s)
    if [ $((NOW - LASTSAMPLE)) -gt 90 ]; then
      HB=$(grep -E "HEARTBEAT\|[^|]+\|main thread has not answered for ([5-9]|[0-9][0-9]+)\." out/heartbeat-clock.log 2>/dev/null | tail -1)
      LASTHB=$(cat out/stall-lasthb 2>/dev/null)
      if [ -n "$HB" ] && [ "$HB" != "$LASTHB" ]; then
        echo "$HB" > out/stall-lasthb; LASTSAMPLE=$NOW
        stall_sample "heartbeat: $HB" runner
        continue
      fi
      MT=$(stat -f %m out/test.log 2>/dev/null || echo $NOW)
      if [ $((NOW - MT)) -gt 50 ] && grep -q "Test Case .* started" out/test.log 2>/dev/null; then
        LASTSAMPLE=$NOW
        stall_sample "test log silent for $((NOW - MT)) s; last: $(grep -E 'STEP\|' out/test.log | tail -1 | cut -c1-160)" runner
        continue
      fi
    fi
    sleep 3
  done
) &
STALLPID=$!
# The job's own limit is 30 minutes and a killed job shows nothing after the kill. So the run stops itself
# in time for the summary below, and the tests are told how much time is left: a test that would start
# after that is reported as NOT RUN (never as passed).
REMAIN=$(( 2520 - (START - SCRIPT_START) ))
[ $REMAIN -lt 240 ] && REMAIN=240
export TEST_RUNNER_INTERACTION_BUDGET_SECONDS=$(( REMAIN - 150 ))
echo "test time available: $REMAIN s (tests start only within the first $(( REMAIN - 150 )) s)"
# Streams while it runs, with a clock on every line.
LIVE='STEP\||PROBE\||QUIET\||TRACE\||SNAP\||DIAG\||PROGRESS\||Test Case|INTERACTION\||error:|Executed|TEST (EXECUTE )?(SUCCEEDED|FAILED)|HIERARCHY\||H\| |crash|Crash|Restarting|failed to launch|Timed out|timed out|exceeded|SIGALRM|Terminated'
( w $REMAIN xcodebuild test-without-building -project CameraTransfer.xcodeproj -scheme "$SCHEME" -derivedDataPath dd \
    -destination "platform=iOS Simulator,id=$UDID" -parallel-testing-enabled NO \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 90 -maximum-test-execution-time-allowance 180 \
    ${ONLY[@]+"${ONLY[@]}"} ${ITERARG[@]+"${ITERARG[@]}"} -resultBundlePath out/interaction.xcresult CODE_SIGNING_ALLOWED=NO 2>&1
  echo "$?" > out/test.exit ) \
  | perl -ne 'BEGIN{$|=1} @t=localtime; printf("%02d:%02d:%02d %s",$t[2],$t[1],$t[0],$_)' \
  | tee out/test.log | grep --line-buffered -E "$LIVE"
kill $TAILPID $SAMPLERPID $STALLPID 2>/dev/null
cp /tmp/sample-heartbeat.log out/heartbeat.log 2>/dev/null
TEST_EXIT=$(cat out/test.exit 2>/dev/null || echo 99)
echo "tests exit $TEST_EXIT after $(( $(date +%s) - START )) s (142 = stopped by the time limit)"

echo "=== result per test ($KIND) ==="
grep -E "INTERACTION\|[^|]*\|[^|]*\|(PASS|FAIL|NOT RUN)" out/test.log | sed -E "s/^[0-9:]+ //" | sort -u
# A test that hung has no result line of its own (the runner kills and restarts): name it.
grep -E "Test Case .* exceeded execution time" out/test.log | sed -E "s/.*InteractionTests ([A-Za-z0-9_]+)\].*/INTERACTION|$KIND|\1|HANG (no answer within the time limit; the runner was restarted)/" | sort -u
echo "--- main thread: worst gap reported per scene (HEARTBEAT lines) ---"
grep -oE "HEARTBEAT\|[^|]+\|(max main-thread gap in the last 5 s: [0-9.]+|main thread has not answered for [0-9.]+)" out/heartbeat.log 2>/dev/null \
  | sed -E 's/HEARTBEAT\|([^|]+)\|.*(gap in the last 5 s: |for )([0-9.]+).*/\1 \3/' | sort -k1,1 -k2,2nr | awk '!seen[$1]++ {print "  " $1 ": worst " $2 " s"}'
echo "--- quiet windows: the app left alone (QUIET start/end), with the heartbeat lines inside ---"
cat out/test.log out/heartbeat-clock.log 2>/dev/null | grep -E "QUIET\||HEARTBEAT\|" | sort -s -k1,1 | awk '/QUIET\|.*\|start/{on=1} on{print} /QUIET\|.*\|end/{on=0}'
grep -h "QUIET|" out/test.log | grep -E "took|heartbeat value"
echo "--- last step before each hang or failure ---"
for T in $(grep -E "Test Case .* exceeded execution time" out/test.log | sed -E "s/.*InteractionTests ([A-Za-z0-9_]+)\].*/\1/" | sort -u); do
  grep -F "STEP|-[InteractionTests $T" out/test.log | tail -1 | sed -E "s/^[0-9:]+ /last step: /"
done
echo "--- tests that started but have no result ---"
for T in $(grep -E "Test Case .* started" out/test.log | sed -E "s/.*InteractionTests ([A-Za-z0-9_]+)\].*/\1/" | sort -u); do
  grep -qE "Test Case .*InteractionTests $T\]' (passed|failed)" out/test.log || echo "NO RESULT: $T"
done
PASSED=$(grep -E "Test Case .* passed" out/test.log | wc -l | tr -d ' ')
FAILED=$(grep -E "Test Case .* failed" out/test.log | wc -l | tr -d ' ')
echo "RESULT|$KIND|passed=$PASSED|failed=$FAILED|xcodebuild exit=$TEST_EXIT"

if [ "$TEST_EXIT" -ne 0 ] || [ "$FAILED" -ne 0 ] || [ "$PASSED" -eq 0 ]; then
  echo "=== failures ==="
  grep -E "error:|Test Case .* failed" out/test.log | sort -u | head -80
  echo "=== accessibility hierarchy at each failure ==="
  grep -E "(HIERARCHY\||H\| )" out/test.log | head -400
  echo "=== last 50 lines of the test log ==="
  tail -50 out/test.log
  exit 1
fi
echo "All interaction tests passed on $KIND."
