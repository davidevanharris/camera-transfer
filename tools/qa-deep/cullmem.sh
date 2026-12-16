#!/bin/bash
# Memory by phase for the Cull sample scenes (QAMemoryProbe, DEBUG sample mode): each scene is launched
# RUNS times; the app writes launch / analysis / settled footprints (MB) to Documents/qamem.txt.
# usage: cullmem.sh <udid> <bundle> <device name> <out file>
UDID=$1; BUNDLE=$2; DEV=$3; OUT=$4
RUNS=${QA_MEM_RUNS:-3}
SCENES=${QA_MEM_SCENES:-"cull-bursts cull-review cull-inspect cull-full cull-full-compare cull-finish cull-tuning"}
w() { perl -e 'alarm shift; exec @ARGV' "$@"; }
DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
for SCENE in $SCENES; do
  for RUN in $(seq 1 $RUNS); do
    xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
    sleep 1
    rm -f "$DATA/Documents/qamem.txt"
    w 60 xcrun simctl launch "$UDID" "$BUNDLE" -SampleScreen "$SCENE" -QAMemoryPhases 1 > /dev/null 2>&1
    for i in $(seq 1 60); do [ -f "$DATA/Documents/qamem.txt" ] && break; sleep 1; done
    LINE=$(cat "$DATA/Documents/qamem.txt" 2>/dev/null | tr -d '\n')
    echo "QAMEMRUN|$DEV|$RUN|${LINE:-QAMEM|$SCENE|missing}" | tee -a "$OUT"
  done
done
xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1
exit 0
