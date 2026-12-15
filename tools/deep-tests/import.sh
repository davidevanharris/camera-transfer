#!/bin/bash
# Deep tests, parts "import" and "cull": drives the app's Debug-only test harness (-DeepTest) on a
# booted simulator with the app installed and Photos access granted. Every step is one launch of
# the app; kill points end the app on purpose and the next step resumes.
# usage: import.sh <udid> <bundle id> <out dir> [steps]
# Compatible with macOS's bash 3.2.
UDID=$1
BUNDLE=$2
OUT=$3
STEPS=${4:-"prepare full again kills vanish lowspace delete twocards cull"}
mkdir -p "$OUT/results"
w() { perl -e 'alarm shift; exec @ARGV' "$@"; }
DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
RES="$DATA/Library/DeepTest/Results"
STEPLOG="$OUT/import-steps.txt"
: > "$STEPLOG"

alive() { pgrep -f "$UDID.*CameraTransfer.app/CameraTransfer" > /dev/null; }

# step <label> <seconds> <launch arguments...>: launches, waits for the result file, the planned
# kill, a crash or the time limit.
step() {
  local LABEL=$1 LIMIT=$2
  shift 2
  rm -f "$RES/result-$LABEL.json"
  xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
  sleep 1
  local T0
  T0=$(date +%s)
  if ! w 90 xcrun simctl launch "$UDID" "$BUNDLE" -DeepTestLabel "$LABEL" "$@" > /dev/null; then
    echo "$LABEL|launch-failed|0" | tee -a "$STEPLOG"
    return
  fi
  local STATUS=timeout
  sleep 2
  while [ $(( $(date +%s) - T0 )) -lt "$LIMIT" ]; do
    if [ -f "$RES/result-$LABEL.json" ]; then STATUS=done; break; fi
    if ! alive; then
      sleep 1
      if [ -f "$RES/result-$LABEL.json" ]; then STATUS=done
      elif [ -f "$RES/killed.txt" ]; then STATUS="killed-at-$(tr -d '\n' < "$RES/killed.txt")"
      else STATUS=crashed; fi
      break
    fi
    sleep 1
  done
  [ "$STATUS" = timeout ] && xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
  echo "$LABEL|$STATUS|$(( $(date +%s) - T0 ))" | tee -a "$STEPLOG"
  [ -f "$RES/result-$LABEL.json" ] && cp "$RES/result-$LABEL.json" "$OUT/results/"
}

# The app is ended from outside (like iOS ending it) once the card stage has copied N units.
external_kill() {
  local LABEL=$1 CARD=$2 UNITS=$3
  rm -f "$RES/progress.json" "$RES/result-$LABEL.json"
  xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
  sleep 1
  w 90 xcrun simctl launch "$UDID" "$BUNDLE" -DeepTestLabel "$LABEL" -DeepTest import -DeepTestStep import -DeepTestCard "$CARD" > /dev/null
  local T0
  T0=$(date +%s)
  local STATUS=timeout
  while [ $(( $(date +%s) - T0 )) -lt 300 ]; do
    DONE=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1])).get('cardUnitsDone',0))" "$RES/progress.json" 2>/dev/null || echo 0)
    if [ "${DONE:-0}" -ge "$UNITS" ]; then
      xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
      STATUS="terminated-after-$DONE-units"
      break
    fi
    if [ -f "$RES/result-$LABEL.json" ]; then STATUS="finished-before-kill"; break; fi
    sleep 0.2
  done
  echo "$LABEL|$STATUS|$(( $(date +%s) - T0 ))" | tee -a "$STEPLOG"
}

has() { case " $STEPS " in *" $1 "*) return 0 ;; esac; return 1; }
IMPORT="-DeepTest import -DeepTestStep import"

has prepare && step prepare 900 -DeepTest import -DeepTestStep prepare
has full && step A-full 1200 $IMPORT -DeepTestCard A
# Same card again: nothing new; items Photos refused can still be retried.
# Photos block size: three cards of 300 RAW+JPEG pairs, blocks of 20 (the app), 40 and 80.
if has full; then
  step B20-full 900 $IMPORT -DeepTestCard B20
  step B40-full 900 $IMPORT -DeepTestCard B40 -DeepTestBatchUnits 40
  step B80-full 900 $IMPORT -DeepTestCard B80 -DeepTestBatchUnits 80
  # 40 pairs with 25 MB RAWs: RAW checksums while copying, then after the copy (as before).
  step BIGS-full 900 $IMPORT -DeepTestCard BIGS
  step BIGP-full 900 $IMPORT -DeepTestCard BIGP -DeepTestChecksumAfterCopy YES
fi
has again && step A-again 600 $IMPORT -DeepTestCard A -DeepTestExpectRetry YES
if has kills; then
  # During card copy (after the 12th unit is staged), inside a Photos change before it commits,
  # after a Photos change committed but before it was recorded, between the stages, and from outside.
  step K1-kill 600 $IMPORT -DeepTestCard K1 -DeepTestFault staged:12:kill
  step K1-resume 600 $IMPORT -DeepTestCard K1
  step K2-kill 600 $IMPORT -DeepTestCard K2 -DeepTestFault willCommit:2:kill
  step K2-resume 600 $IMPORT -DeepTestCard K2
  step K3-kill 600 $IMPORT -DeepTestCard K3 -DeepTestFault afterCommit:2:kill
  step K3-resume 600 $IMPORT -DeepTestCard K3
  step K4-kill 600 $IMPORT -DeepTestCard K4 -DeepTestFault cardFinished:1:kill
  step K4-resume 600 $IMPORT -DeepTestCard K4
  external_kill K5-kill K5 8
  step K5-resume 600 $IMPORT -DeepTestCard K5
  # Between the stages again (K6, natural timing), and a Photos change committed late after the
  # relaunch, simulated by hiding the ended change's assets after a kill once Photos committed it:
  # found by a re-check (K7, 6 s) or, past the re-checks, by name and time (K8, 15 s).
  step K6-kill 600 $IMPORT -DeepTestCard K6 -DeepTestFault cardFinished:1:kill
  step K6-resume 600 $IMPORT -DeepTestCard K6
  step K7-kill 600 $IMPORT -DeepTestCard K7 -DeepTestFault afterCommit:2:kill
  step K7-resume 600 $IMPORT -DeepTestCard K7 -DeepTestHideInFlight 6
  step K8-kill 600 $IMPORT -DeepTestCard K8 -DeepTestFault afterCommit:2:kill
  step K8-resume 600 $IMPORT -DeepTestCard K8 -DeepTestHideInFlight 15
fi
# The card folder disappears after 10 units are staged, then comes back and the import resumes.
has vanish && step V-vanish 900 $IMPORT -DeepTestCard V -DeepTestFault staged:10:vanish
if has lowspace; then
  step L1-nospace 600 $IMPORT -DeepTestCard L1 -DeepTestFreeSpace 200000000 -DeepTestExpect none
  step L2-lowspace 600 $IMPORT -DeepTestCard L2 -DeepTestFreeSpace 6000000000
fi
has delete && step D-delete 900 $IMPORT -DeepTestCard D -DeepTestDeleteAfter YES
has twocards && step M-twocards 600 $IMPORT -DeepTestCard M
if has cull; then
  step C-import 900 $IMPORT -DeepTestCard C
  step cull 1200 -DeepTest cull
fi
cp "$RES/harness-log.txt" "$OUT/harness-log.txt" 2> /dev/null
# The app's own import log (generated test data only) for the steps that went wrong.
tail -6000 "$DATA/Library/Application Support/Importer/import-log.txt" > "$OUT/import-log.txt" 2> /dev/null
xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
exit 0
