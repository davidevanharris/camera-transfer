#!/bin/bash
# Every -SampleScreen scene launched on its own: crash check, peak memory (resident size of the app
# process, sampled every 0.5 s for 10 s) and a simulated memory warning after 4 s.
# usage: scenes.sh <udid> <bundle id> <device label> <out file>
UDID=$1; BUNDLE=$2; DEV=$3; OUT=$4
w() { perl -e 'alarm shift; exec @ARGV' "$@"; }
SCENES=${QA_SCENES:-"cameras ricoh om3 dji sony manual-join auto-transfer import import-empty import-scan import-options import-running
import-nothing-added import-unfinished import-unreadable import-start import-step2 import-paused import-stopped import-done
library raw-pairing cull cull-bursts cull-review cull-inspect cull-best cull-full cull-full-compare settings privacy diagnostics
welcome activity-pill history-timeline settings-search whats-new undo-banner video-editor photo-editor photo-editor-crop photo-editor-masks"}
for SCENE in $SCENES; do
  xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
  sleep 0.5
  T0=$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
  LINE=$(w 60 xcrun simctl launch "$UDID" "$BUNDLE" -SampleScreen "$SCENE" -QAMemoryWarningAfter 4 2>&1)
  T1=$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
  PID=$(echo "$LINE" | grep -oE "[0-9]+$")
  PEAK=0
  ALIVE=yes
  for i in $(seq 1 20); do
    sleep 0.5
    if [ -z "$PID" ] || ! kill -0 "$PID" 2>/dev/null; then ALIVE=no; break; fi
    RSS=$(ps -o rss= -p "$PID" 2>/dev/null | tr -d ' ')
    [ -n "$RSS" ] && [ "$RSS" -gt "$PEAK" ] && PEAK=$RSS
  done
  LAUNCH=$(perl -e "printf '%.2f', $T1 - $T0")
  echo "QASCENE|$DEV|$SCENE|peakMB=$((PEAK / 1024))|alive=$ALIVE|launchSeconds=$LAUNCH" | tee -a "$OUT"
done
xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
exit 0
