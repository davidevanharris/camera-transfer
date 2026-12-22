#!/bin/bash
# Runs the unit tests on CI (GitHub's virtual Mac) so that a slow or stuck run can always be read
# afterwards: the simulator is started first, every slow test is printed as it ends, a heartbeat
# shows the machine's load and the busiest processes, and a watchdog stops everything early enough
# for the log upload to run, after saving a sample of the stuck processes and the simulator's log.
#
# Usage: scripts/ci_unit_tests.sh <derived data folder>   (after xcodebuild build-for-testing)
# Writes test.log and the folder diag/. Exit status 0 only when every test passed.

DERIVED="${1:-DerivedData}"
LIMIT_MINUTES="${LIMIT_MINUTES:-22}"      # stop everything after this long
STALL_MINUTES="${STALL_MINUTES:-6}"       # or when no test has started or ended for this long
mkdir -p diag
: > test.log
START=$(date +%s)
elapsed() { echo $(( ($(date +%s) - START) / 60 ))m$(( ($(date +%s) - START) % 60 ))s; }

# Runs a command for at most N seconds. On a starved machine even ps and simctl can hang for many
# minutes, so nothing the watchdog runs may wait on them; a command that does not answer is left behind.
bounded() {
    local secs=$1; shift
    "$@" &
    local pid=$! waited=0
    while kill -0 $pid 2>/dev/null; do
        if [ $waited -ge $secs ]; then
            kill -9 $pid 2>/dev/null
            echo "  ($1 did not answer within ${secs}s)"
            return 1
        fi
        sleep 1
        waited=$((waited + 1))
    done
    wait $pid
}

machine_state() {
    echo "  load: $(sysctl -n vm.loadavg) | swap: $(sysctl -n vm.swapusage | sed 's/  */ /g') | free pages: $(vm_stat | awk '/Pages free/ {print $3}')"
    local host
    host=$(pgrep -f "$UDID.*/CameraTransfer.app/CameraTransfer" | head -1)
    [ -n "$host" ] && echo "  test host: $(bounded 10 ps -o rss=,pcpu= -p "$host" | awk '{printf "%d MB resident, %s%% cpu", $1/1024, $2}')"
    bounded 20 ps -Ao pcpu=,pmem=,rss=,comm= -r > diag/heartbeat-ps.txt 2>&1
    echo "  busiest (cpu%, mem%, rss MB, command):"
    head -6 diag/heartbeat-ps.txt | awk '{ c=$4; for (i=5;i<=NF;i++) c=c" "$i; n=split(c,p,"/"); printf "    %5s %5s %6d %s\n", $1, $2, $3/1024, p[n] }'
}

# The simulator, started and waited for (some runs needed many minutes before it took a connection).
UDID="${UDID:-$(xcrun simctl list devices available | grep -E "iPhone" | head -1 | grep -oE "[0-9A-F-]{36}")}"
echo "Simulator: $UDID"
bounded 120 xcrun simctl boot "$UDID" 2>/dev/null
bounded 300 xcrun simctl bootstatus "$UDID" -b > diag/bootstatus.txt 2>&1
bounded 30 xcrun simctl list devices > diag/simulators.txt 2>&1
echo "[$(elapsed)] simulator state: $(grep "$UDID" diag/simulators.txt | head -1 | sed 's/^ *//')"
machine_state

xcodebuild test-without-building \
    -project CameraTransfer.xcodeproj \
    -scheme CameraTransfer \
    -destination "platform=iOS Simulator,id=$UDID" \
    -derivedDataPath "$DERIVED" \
    -parallel-testing-enabled NO \
    -test-timeouts-enabled YES \
    -default-test-execution-time-allowance 120 \
    -maximum-test-execution-time-allowance 300 \
    > test.log 2>&1 &
XCB=$!

save_diagnostics() {
    echo "[$(elapsed)] watchdog: $1; saving diagnostics to diag/"
    machine_state
    bounded 30 ps -Ao pid,ppid,pcpu,pmem,rss,etime,state,command -r > diag/ps.txt 2>&1
    vm_stat > diag/vm_stat.txt 2>&1
    sysctl vm.swapusage >> diag/vm_stat.txt 2>&1
    HOST=$(pgrep -f "$UDID.*/CameraTransfer.app/CameraTransfer" | head -1)
    if [ -n "$HOST" ]; then
        echo "  test host pid $HOST"
        bounded 40 sample "$HOST" 10 -file diag/sample-test-host.txt > /dev/null 2>&1
        bounded 30 footprint "$HOST" > diag/footprint-test-host.txt 2>&1
    else
        echo "  no test host process is running"
    fi
    bounded 30 sample $XCB 5 -file diag/sample-xcodebuild.txt > /dev/null 2>&1
    bounded 60 xcrun simctl spawn "$UDID" log show --last 15m --style compact > diag/simulator-log.txt 2>&1
    echo "  busiest processes at the stop:"
    head -15 diag/ps.txt | cut -c1-220
    echo "  last 20 lines of test.log:"
    tail -20 test.log | cut -c1-250 | sed 's/^/    /'
}

# Only this run's xcodebuild, simulator and test host.
stop_everything() {
    kill $XCB 2>/dev/null
    sleep 5
    kill -9 $XCB 2>/dev/null
    pkill -9 -f "$UDID.*/CameraTransfer.app/CameraTransfer" 2>/dev/null
    bounded 60 xcrun simctl shutdown "$UDID" 2>/dev/null
}

SEEN=0                 # lines of test.log already looked at
LAST_ACTIVITY=$(date +%s)
LAST_HEARTBEAT=0
SUITE_END=0
STOPPED=""
while kill -0 $XCB 2>/dev/null; do
    sleep 15
    NOW=$(date +%s)
    LINES=$(wc -l < test.log | tr -d ' ')
    if [ "$LINES" -gt "$SEEN" ]; then
        NEW=$(sed -n "$((SEEN + 1)),${LINES}p" test.log)
        SEEN=$LINES
        if echo "$NEW" | grep -q "Test Case '"; then LAST_ACTIVITY=$NOW; fi
        # Every test that took 5 s or more, every failure and every time-limit message, as they happen.
        echo "$NEW" | grep -E "Test Case '.*' (passed|failed) \(" | while read -r line; do
            secs=$(echo "$line" | sed -E 's/.*\(([0-9.]+) seconds\).*/\1/')
            name=$(echo "$line" | sed -E "s/.*-\[CameraTransferTests\.([^]]*)\].*/\1/")
            if echo "$line" | grep -q "' failed ("; then echo "[$(elapsed)] FAILED ${secs}s $name";
            elif [ "${secs%.*}" -ge 5 ]; then echo "[$(elapsed)] slow ${secs}s $name"; fi
        done
        echo "$NEW" | grep -E "exceeded execution time|error: -\[|Restarting after|crashed|unable to connect" | cut -c1-300 | sed "s/^/[$(elapsed)] /"
        if [ "$SUITE_END" = 0 ] && grep -qE "Test Suite 'All tests' (passed|failed)" test.log; then SUITE_END=$NOW; fi
    fi
    if [ $((NOW - LAST_HEARTBEAT)) -ge 60 ]; then
        LAST_HEARTBEAT=$NOW
        DONE=$(grep -cE "Test Case '.*' (passed|failed) \(" test.log)
        echo "[$(elapsed)] heartbeat: $DONE tests done | running: $(grep "Test Case '.*' started" test.log | tail -1 | sed -E "s/.*-\[CameraTransferTests\.([^]]*)\].*/\1/")"
        machine_state
    fi
    # xcodebuild sometimes never exits after the last test: two minutes after the suite ends it is stopped.
    if [ "$SUITE_END" != 0 ] && [ $((NOW - SUITE_END)) -ge 120 ]; then
        echo "[$(elapsed)] watchdog: the suite ended but xcodebuild did not exit; stopping it"
        STOPPED="after-suite"; stop_everything; break
    fi
    # Before the first test the simulator connection can take long; allow twice the time.
    STALL=$STALL_MINUTES
    grep -q "Test Case '" test.log || STALL=$((STALL_MINUTES * 2))
    if [ $((NOW - LAST_ACTIVITY)) -ge $((STALL * 60)) ]; then
        save_diagnostics "no test started or ended for $STALL minutes"
        STOPPED="stall"; stop_everything; break
    fi
    if [ $((NOW - START)) -ge $((LIMIT_MINUTES * 60)) ]; then
        save_diagnostics "the tests ran past $LIMIT_MINUTES minutes"
        STOPPED="limit"; stop_everything; break
    fi
done
wait $XCB 2>/dev/null

echo "---- the 25 slowest tests ----"
grep -oE "Test Case '.*' (passed|failed) \([0-9.]+ seconds\)" test.log \
    | sed -E "s/.*-\[CameraTransferTests\.([^]]*)\]' (passed|failed) \(([0-9.]+) seconds\)/\3 s  \2  \1/" | sort -rn | head -25
grep -E "Executed [0-9]+ tests?, with" test.log | tail -1

PASSED=no
if grep -q "TEST SUCCEEDED" test.log; then PASSED=yes; fi
if [ "$STOPPED" = after-suite ] && grep -q "Test Suite 'All tests' passed" test.log \
    && ! grep -qE "Test Case '.*' failed|with [1-9][0-9]* failures" test.log; then PASSED=yes; fi
if [ "$PASSED" = yes ]; then
    echo "[$(elapsed)] unit tests passed"
    exit 0
fi
echo "---- failure detail ----"
grep -nE "error|failed|Failing|XCTAssert|Restarting|crash|timed out|exceeded" test.log | grep -v "warning:" | cut -c1-400 | head -60
echo "---- tail ----"
tail -40 test.log | cut -c1-300
exit 1
