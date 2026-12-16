#!/bin/bash
# Interruption matrix (kill and relaunch) for the new flows, then the 3,000-pair import at scale.
# Drives the Debug harness scenarios in CameraTransfer/UI/Debug/QADeepScenarios.swift on a booted
# simulator with the app installed and Photos access granted. Generated data only.
# usage: interrupt.sh <udid> <bundle id> <out dir> [parts: kills scale]
UDID=$1; BUNDLE=$2; OUT=$3; PARTS=${4:-"kills scale"}
mkdir -p "$OUT/results"
w() { perl -e 'alarm shift; exec @ARGV' "$@"; }
DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
RES="$DATA/Library/DeepTest/Results"
LOG="$OUT/interrupt-steps.txt"
: > "$LOG"
alive() { pgrep -f "$UDID.*CameraTransfer.app/CameraTransfer" > /dev/null; }
now() { date +%s; }

launch() { # launch <label> <args...>
  local LABEL=$1; shift
  rm -f "$RES/result-$LABEL.json"
  xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
  sleep 1
  w 90 xcrun simctl launch "$UDID" "$BUNDLE" -DeepTestLabel "$LABEL" "$@" 2>&1 | grep -oE "[0-9]+$"
}

wait_result() { # wait_result <label> <seconds> -> done | crashed | timeout
  local LABEL=$1 LIMIT=$2 T0
  T0=$(now)
  while [ $(( $(now) - T0 )) -lt "$LIMIT" ]; do
    [ -f "$RES/result-$LABEL.json" ] && { echo done; return; }
    if ! alive; then sleep 1; [ -f "$RES/result-$LABEL.json" ] && { echo done; return; }; echo crashed; return; fi
    sleep 1
  done
  echo timeout
}

kill_case() { # kill_case <scenario> <seconds after "working">
  local NAME=$1 DELAY=$2 T0 PHASE=none STATUS
  rm -f "$RES/qa-phase-$NAME.txt" "$RES/qa-state-$NAME.json"
  launch "$NAME-kill" -DeepTest "$NAME" > /dev/null
  T0=$(now)
  while [ $(( $(now) - T0 )) -lt 300 ]; do
    PHASE=$(cat "$RES/qa-phase-$NAME.txt" 2>/dev/null | tr -d '\n')
    [ "$PHASE" = working ] && break
    [ "$PHASE" = done ] && break
    alive || break
    sleep 0.1
  done
  if [ "$PHASE" = working ]; then
    sleep "$DELAY"
    PHASE=$(cat "$RES/qa-phase-$NAME.txt" 2>/dev/null | tr -d '\n')
    xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
    STATUS="killed-while-$PHASE"
  else
    STATUS="not-killed-phase-$PHASE"
    xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
  fi
  echo "$NAME-kill|$STATUS|$(( $(now) - T0 ))" | tee -a "$LOG"
  launch "$NAME-verify" -DeepTest "$NAME" -QAVerify YES > /dev/null
  T0=$(now)
  STATUS=$(wait_result "$NAME-verify" 900)
  echo "$NAME-verify|$STATUS|$(( $(now) - T0 ))" | tee -a "$LOG"
  cp "$RES/result-$NAME-verify.json" "$OUT/results/" 2>/dev/null
  cp "$RES/result-$NAME-kill.json" "$OUT/results/" 2>/dev/null
}

has() { case " $PARTS " in *" $1 "*) return 0 ;; esac; return 1; }

if has kills; then
  kill_case qa-index 1
  kill_case qa-albumadd 0.4
  kill_case qa-timeshift 0.02
  kill_case qa-location 0.02
  kill_case qa-export 0.8
  kill_case qa-editsave 2
  kill_case qa-cullapply 0.6
fi

if has scale; then
  # Write the cards (all deep-test cards plus S3K: 3,000 RAW+JPEG pairs), then import S3K.
  launch qa-prepare -DeepTest import -DeepTestStep prepare -DeepTestQAScale YES > /dev/null
  STATUS=$(wait_result qa-prepare 1200)
  echo "qa-prepare|$STATUS" | tee -a "$LOG"
  cp "$RES/result-qa-prepare.json" "$OUT/results/" 2>/dev/null
  PID=$(launch qa-S3K -DeepTest import -DeepTestStep import -DeepTestCard S3K -DeepTestQAScale YES)
  T0=$(now)
  PEAK=0
  STATUS=timeout
  while [ $(( $(now) - T0 )) -lt 1800 ]; do
    if [ -f "$RES/result-qa-S3K.json" ]; then STATUS=done; break; fi
    if [ -z "$PID" ] || ! kill -0 "$PID" 2>/dev/null; then sleep 1; [ -f "$RES/result-qa-S3K.json" ] && STATUS=done || STATUS=crashed; break; fi
    RSS=$(ps -o rss= -p "$PID" 2>/dev/null | tr -d ' ')
    [ -n "$RSS" ] && [ "$RSS" -gt "$PEAK" ] && PEAK=$RSS
    sleep 2
  done
  SECONDS_TAKEN=$(( $(now) - T0 ))
  DONE_UNITS=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1])).get('cardUnitsDone',0))" "$RES/progress.json" 2>/dev/null || echo 0)
  echo "qa-S3K|$STATUS|$SECONDS_TAKEN|peakMB=$((PEAK / 1024))|cardUnitsDoneAtEnd=$DONE_UNITS" | tee -a "$LOG"
  [ "$STATUS" = timeout ] && xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
  cp "$RES/result-qa-S3K.json" "$OUT/results/" 2>/dev/null
fi
cp "$RES/harness-log.txt" "$OUT/harness-log.txt" 2>/dev/null
xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
# Exit code: 1 when a step did not finish (crashed, timeout) or a relaunch check failed.
BAD=0
grep -qE "\|(crashed|timeout)" "$LOG" && BAD=1
for f in "$OUT"/results/result-*.json; do
  [ -f "$f" ] || continue
  python3 - "$f" <<'PY' || BAD=1
import json, sys
d = json.load(open(sys.argv[1]))
bad = [c for c in d.get("checks", []) if not c.get("ok")]
for c in bad:
    print("FAILED check in %s: %s: %s" % (sys.argv[1].split("/")[-1], c.get("name"), c.get("detail")))
sys.exit(1 if bad else 0)
PY
done
exit $BAD
