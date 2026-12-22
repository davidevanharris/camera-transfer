#!/bin/bash
# Runs the unit tests on CI (GitHub's virtual Mac) so that a slow or stuck run can always be read
# afterwards: the simulator is started first, every slow test is printed as it ends, a heartbeat
# shows the machine's load and the busiest processes, and a watchdog stops everything early enough
# for the log upload to run, after saving a sample of the stuck processes and the simulator's log.
#
# Usage: scripts/ci_unit_tests.sh <derived data folder>   (after xcodebuild build-for-testing)
# Writes test.log and the folder diag/. Exit status 0 only when every test passed.

DERIVED="${1:-DerivedData}"
LIMIT_MINUTES="${LIMIT_MINUTES:-24}"      # stop everything after this long
STALL_MINUTES="${STALL_MINUTES:-6}"       # or when no test has started or ended for this long
mkdir -p diag
: > test.log
rm -f test-*.log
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
            echo "  ($1 did not answer within ${secs}s)" >&2
            return 1
        fi
        sleep 1
        waited=$((waited + 1))
    done
    wait $pid
}

machine_state() {
    echo "  load: $(sysctl -n vm.loadavg) | swap: $(sysctl -n vm.swapusage | sed 's/  */ /g')"
    echo "  memory (16 KB pages): $(vm_stat | awk -F: '/Pages free|Pages wired|occupied by compressor|stored in compressor|^Pageins/ {gsub(/[ .]/,"",$2); printf "%s=%s ", $1, $2}')"
    local host
    host=$(pgrep -f "$UDID.*/CameraTransfer.app/CameraTransfer" | head -1)
    [ -n "$host" ] && echo "  test host: $(bounded 10 ps -o rss=,pcpu= -p "$host" | awk '{printf "%d MB resident, %s%% cpu", $1/1024, $2}')"
    bounded 20 ps -Ao pcpu=,pmem=,rss=,comm= -r > diag/heartbeat-ps.txt 2>&1
    echo "  busiest (cpu%, mem%, rss MB, command):"
    head -6 diag/heartbeat-ps.txt | awk '{ c=$4; for (i=5;i<=NF;i++) c=c" "$i; n=split(c,p,"/"); printf "    %5s %5s %6d %s\n", $1, $2, $3/1024, p[n] }'
}

# Memory guard. GitHub's virtual Mac has little memory; when it starts swapping hard the runner itself stops
# answering and the whole log is lost ("The hosted runner lost communication with the server"). So when the
# test host grows past HOST_MB, or swap grows past SWAP_MB, the test host is stopped: xcodebuild then reports
# the running test as crashed, by name, and goes on with the next one. Every jump of 300 MB is printed with
# the test that was running, so a test that leaks or balloons can be found from the log.
HOST_MB="${HOST_MB:-2500}"
SWAP_MB="${SWAP_MB:-2000}"
swap_mb() { sysctl -n vm.swapusage | sed -E 's/.*used = ([0-9]+)[.0-9]*M.*/\1/'; }
SWAP_START=$(swap_mb)
LAST_RSS=0
running_test() { grep "Test Case '.*' started" "$1" | tail -1 | sed -E "s/.*-\[CameraTransferTests\.([^]]*)\].*/\1/"; }
memory_guard() {
    local host rss swap
    host=$(pgrep -f "$UDID.*/CameraTransfer.app/CameraTransfer" | head -1)
    if [ -z "$host" ]; then LAST_RSS=0; return; fi
    rss=$(bounded 5 ps -o rss= -p "$host" | tr -dc '0-9')
    rss=$(( ${rss:-0} / 1024 ))
    swap=$(( $(swap_mb) - SWAP_START ))
    if [ "$rss" -ge $((LAST_RSS + 300)) ]; then
        echo "[$(elapsed)] memory: test host ${LAST_RSS} -> ${rss} MB, swap +${swap} MB, during $(running_test "$LOG")"
    fi
    LAST_RSS=$rss
    if [ "$rss" -ge "$HOST_MB" ] || [ "$swap" -ge "$SWAP_MB" ]; then
        echo "[$(elapsed)] MEMORY GUARD: test host ${rss} MB, swap +${swap} MB, during $(running_test "$LOG"); stopping the test host"
        kill -9 "$host" 2>/dev/null
        GUARD_HITS=$((GUARD_HITS + 1))
        LAST_RSS=0
    fi
}
GUARD_HITS=0
echo "machine: $(sysctl -n hw.ncpu) cpus, $(( $(sysctl -n hw.memsize) / 1048576 )) MB memory, swap at start ${SWAP_START} MB"

# The simulator, started and waited for (some runs needed many minutes before it took a connection).
UDID="${UDID:-$(xcrun simctl list devices available | grep -E "iPhone" | head -1 | grep -oE "[0-9A-F-]{36}")}"
echo "Simulator: $UDID"
bounded 120 xcrun simctl boot "$UDID" 2>/dev/null
bounded 300 xcrun simctl bootstatus "$UDID" -b > diag/bootstatus.txt 2>&1
sleep 20
bounded 30 xcrun simctl list devices > diag/simulators.txt 2>&1
echo "[$(elapsed)] simulator state: $(grep "$UDID" diag/simulators.txt | head -1 | sed 's/^ *//')"
machine_state

# The simulator's own extensions. On first boot iOS starts dozens of widget, poster and intents extensions
# (Wallet, Health, Reminders, Maps...): 51 processes and about 5 GB resident in run 50981752158, on a virtual
# Mac with 7 GB, which then thrashed (load 300-500, 20 GB paged in, ps taking over 20 s) until xcodebuild
# needed 9 minutes to start a test host. The unit tests need none of them. They are paused (SIGSTOP), not
# killed: a paused process stays registered, so nothing launches it again, and its memory can be compressed.
# Only the runtime's own extensions match (paths under CoreSimulator/Volumes or Profiles); the app and its
# extensions live under the device folder.
PAUSED=" "
slim_simulator() {
    local pid new=0
    for pid in $(pgrep -f "CoreSimulator/(Volumes|Profiles)/.*/(PlugIns|Extensions)/[^ ]*\.appex/"); do
        case "$PAUSED" in *" $pid "*) continue ;; esac
        kill -STOP "$pid" 2>/dev/null && { PAUSED="$PAUSED$pid "; new=$((new + 1)); }
    done
    [ $new -gt 0 ] && echo "[$(elapsed)] paused $new simulator extension processes ($(echo $PAUSED | wc -w | tr -d ' ') in all)"
}

# Everything this run started in the simulator, stopped hard, so the steps after this one (log upload,
# clean-up) get the machine back. Run 50987341259 lost its log because clean-up was still starved 40 min later.
stop_simulator() {
    pkill -9 -f "$UDID.*/CameraTransfer.app/CameraTransfer" 2>/dev/null
    pkill -9 -f "CoreSimulator/(Volumes|Profiles|Devices)/" 2>/dev/null
    pkill -9 launchd_sim 2>/dev/null
    bounded 60 xcrun simctl shutdown all 2>/dev/null
}

# Backstop that does not depend on the watchdog loop below: two minutes after the limit, xcodebuild and the
# simulator are stopped whatever the loop is doing.
( sleep $(( LIMIT_MINUTES * 60 + 120 )); echo "[backstop] stopping xcodebuild and the simulator"
  pkill -9 xcodebuild; pkill -9 -f "CoreSimulator/(Volumes|Profiles|Devices)/"; pkill -9 launchd_sim ) &
BACKSTOP=$!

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
    echo "  last 20 lines of "$LOG":"
    tail -20 "$LOG" | cut -c1-250 | sed 's/^/    /'
}

# The suite runs in CHUNKS parts (test classes in name order), each in a fresh test host, so memory
# the tests leave behind in the process does not pile up over the whole suite on a small machine.
CHUNKS="${CHUNKS:-1}"
CLASSES=($(grep -rhoE "class [A-Za-z0-9_]+ *: *XCTestCase" CameraTransferTests | awk '{print $2}' | tr -d ':' | sort -u))
PER=$(( (${#CLASSES[@]} + CHUNKS - 1) / CHUNKS ))
echo "[$(elapsed)] ${#CLASSES[@]} test classes in $CHUNKS part(s)"
slim_simulator

# Only this run's xcodebuild and test host (and, at the end, its simulator).
stop_xcodebuild() {
    kill $XCB 2>/dev/null
    sleep 5
    kill -9 $XCB 2>/dev/null
    pkill -9 -f "$UDID.*/CameraTransfer.app/CameraTransfer" 2>/dev/null
}

# run_chunk <log> <xcodebuild test selection arguments...>; sets STOPPED.
run_chunk() {
    LOG=$1; shift
    : > "$LOG"
    xcodebuild test-without-building \
        -project CameraTransfer.xcodeproj \
        -scheme CameraTransfer \
        -destination "platform=iOS Simulator,id=$UDID" \
        -derivedDataPath "$DERIVED" \
        -parallel-testing-enabled NO \
        -test-timeouts-enabled YES \
        -default-test-execution-time-allowance 180 \
        -maximum-test-execution-time-allowance 300 \
        "$@" > "$LOG" 2>&1 &
    XCB=$!
    local seen=0 last_activity last_heartbeat=0 suite_end=0 now lines new finished stall
    last_activity=$(date +%s)
    STOPPED=""
    while kill -0 $XCB 2>/dev/null; do
        sleep 5
        memory_guard
        now=$(date +%s)
        lines=$(wc -l < "$LOG" | tr -d ' ')
        if [ "$lines" -gt "$seen" ]; then
            new=$(sed -n "$((seen + 1)),${lines}p" "$LOG")
            seen=$lines
            if echo "$new" | grep -q "Test Case '"; then last_activity=$now; fi
            # Every test that took 5 s or more, every failure and every time-limit message, as they happen.
            echo "$new" | grep -E "Test Case '.*' (passed|failed) \(" | while read -r line; do
                secs=$(echo "$line" | sed -E 's/.*\(([0-9.]+) seconds\).*/\1/')
                name=$(echo "$line" | sed -E "s/.*-\[CameraTransferTests\.([^]]*)\].*/\1/")
                if echo "$line" | grep -q "' failed ("; then echo "[$(elapsed)] FAILED ${secs}s $name";
                elif [ "${secs%.*}" -ge 5 ]; then echo "[$(elapsed)] slow ${secs}s $name"; fi
            done
            echo "$new" | grep -E "exceeded execution time|error: -\[|Restarting after|crashed|unable to connect" | cut -c1-300 | sed "s/^/[$(elapsed)] /"
            if [ "$suite_end" = 0 ] && grep -qE "Test Suite '(All|Selected) tests' (passed|failed)" "$LOG"; then suite_end=$now; fi
        fi
        if [ $((now - last_heartbeat)) -ge 60 ]; then
            last_heartbeat=$now
            finished=$(grep -cE "Test Case '.*' (passed|failed) \(" "$LOG")
            echo "[$(elapsed)] heartbeat $LOG: $finished tests done | running: $(grep "Test Case '.*' started" "$LOG" | tail -1 | sed -E "s/.*-\[CameraTransferTests\.([^]]*)\].*/\1/")"
            machine_state
            slim_simulator
        fi
        # xcodebuild sometimes never exits after the last test: two minutes after the suite ends it is stopped.
        if [ "$suite_end" != 0 ] && [ $((now - suite_end)) -ge 120 ]; then
            echo "[$(elapsed)] watchdog: the suite ended but xcodebuild did not exit; stopping it"
            STOPPED="after-suite"; stop_xcodebuild; break
        fi
        # Before the first test the simulator connection can take long; allow twice the time.
        stall=$STALL_MINUTES
        grep -q "Test Case '" "$LOG" || stall=$((STALL_MINUTES * 2))
        if [ $((now - last_activity)) -ge $((stall * 60)) ]; then
            save_diagnostics "no test started or ended for $stall minutes"
            STOPPED="stall"; stop_xcodebuild; break
        fi
        if [ $((now - START)) -ge $((LIMIT_MINUTES * 60)) ]; then
            save_diagnostics "the tests ran past $LIMIT_MINUTES minutes"
            STOPPED="limit"; stop_xcodebuild; break
        fi
    done
    [ -z "$STOPPED" ] && wait $XCB 2>/dev/null
}

chunk_passed() {
    grep -q "TEST EXECUTE SUCCEEDED\|TEST SUCCEEDED" "$1" && return 0
    [ "$STOPPED" = after-suite ] && grep -qE "Test Suite '(All|Selected) tests' passed" "$1" \
        && ! grep -qE "Test Case '.*' failed|with [1-9][0-9]* failures" "$1"
}

ALL_PASSED=yes
EARLIER=()
for ((part = 1; part <= CHUNKS; part++)); do
    ARGS=()
    if [ $part -lt $CHUNKS ]; then
        for name in "${CLASSES[@]:$(( (part - 1) * PER )):$PER}"; do
            ARGS+=("-only-testing:CameraTransferTests/$name")
            EARLIER+=("-skip-testing:CameraTransferTests/$name")
        done
    else
        # The last part is everything not run yet, so a class the list above missed still runs.
        ARGS=("-only-testing:CameraTransferTests" "${EARLIER[@]}")
    fi
    echo "[$(elapsed)] part $part of $CHUNKS"
    run_chunk "test-$part.log" "${ARGS[@]}"
    echo "[$(elapsed)] part $part: $(grep -E "Executed [0-9]+ tests?, with" "test-$part.log" | tail -1 | sed 's/^[[:space:]]*//')"
    if ! chunk_passed "test-$part.log"; then
        ALL_PASSED=no
        echo "---- part $part failure detail ----"
        grep -nE "error|failed|Failing|XCTAssert|Restarting|crash|timed out|exceeded" "test-$part.log" | grep -v "warning:" | cut -c1-400 | head -60
        echo "---- part $part tail ----"
        tail -30 "test-$part.log" | cut -c1-300
    fi
    if [ "$STOPPED" = stall ] || [ "$STOPPED" = limit ]; then break; fi
done
kill $BACKSTOP 2>/dev/null
stop_simulator
cat test-*.log > test.log

echo "---- the 25 slowest tests ----"
grep -oE "Test Case '.*' (passed|failed) \([0-9.]+ seconds\)" test.log \
    | sed -E "s/.*-\[CameraTransferTests\.([^]]*)\]' (passed|failed) \(([0-9.]+) seconds\)/\3 s  \2  \1/" | sort -rn | head -25
echo "memory guard stopped the test host $GUARD_HITS times"
echo "tests run: $(grep -cE "Test Case '.*' (passed|failed) \(" test.log), failed: $(grep -cE "Test Case '.*' failed \(" test.log)"

if [ "$ALL_PASSED" = yes ]; then
    echo "[$(elapsed)] unit tests passed"
    exit 0
fi
echo "[$(elapsed)] unit tests did not pass"
exit 1
