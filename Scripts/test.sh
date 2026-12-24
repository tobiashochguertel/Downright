#!/bin/bash
# Run Swift tests through the same toolchain and isolation as the source gate.
set -uo pipefail
# A user's non-interactive bash startup file must not alter the PATH or shell
# state of the test host and helpers below.
unset BASH_ENV
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
SCRATCH="${SCRATCH:-.build-main}"
TEST_SELECTION=()
INTERACTIVE=0
usage() { echo "Usage: Scripts/test.sh [--filter REGEX] [--interactive]" >&2; }
while [ "$#" -gt 0 ]; do
    case "$1" in
        --filter)
            [ -n "${2:-}" ] || { usage; exit 2; }
            TEST_SELECTION=(--filter "$2")
            shift 2
            ;;
        --interactive)
            INTERACTIVE=1
            shift
            ;;
        *) usage; exit 2 ;;
    esac
done
# Tests that need the display or system focus are excluded by default; the
# post-merge run enables them once instead of interrupting work per branch.
if [ "$INTERACTIVE" = 1 ]; then
    export DOWNRIGHT_INTERACTIVE_TESTS=1
fi

# Never inherit a development or installed app's support state.
# Pin the default test locale to English so localized host machines run the
# existing English UI assertions deterministically; LocalizationTests explicitly
# exercises other locales via `L10n.withLanguage`.
export DOWNRIGHT_LANGUAGE="${DOWNRIGHT_LANGUAGE:-en}"
# The source-test host must never activate windows in the user's session.
export DOWNRIGHT_TEST_HOST=1
if ! TEST_SUPPORT_DIRECTORY="$(mktemp -d "${TMPDIR:-/tmp}/downright-test-support.XXXXXX")"; then
    echo "test: could not create an isolated Application Support directory" >&2
    exit 1
fi
export DOWNRIGHT_SUPPORT_DIRECTORY="$TEST_SUPPORT_DIRECTORY"
# The test job's process group id, written by its first process. Files rather
# than variables keep the pipeline paths identical: both branches need the
# group after `swift test` has already exited.
TEST_PGID_FILE="${TMPDIR:-/tmp}/downright-test-pgid.$$"
TEST_HOST_STATUS_FILE="${TMPDIR:-/tmp}/downright-test-status.$$"
trap 'find "$TEST_SUPPORT_DIRECTORY" -depth -delete; rm -f "$TEST_PGID_FILE" "$TEST_HOST_STATUS_FILE"' EXIT
# UI driver failure snapshots land with the run's evidence, which CI uploads.
if [ -n "${CHECK_EVIDENCE_DIRECTORY:-}" ] && [ -z "${DOWNRIGHT_UI_TEST_ARTIFACTS:-}" ]; then
    export DOWNRIGHT_UI_TEST_ARTIFACTS="$CHECK_EVIDENCE_DIRECTORY/ui-failures"
fi

LOG_TAG="$(printf '%s' "$SCRATCH" | tr -c 'A-Za-z0-9._-' '-')"
LOG_DIR="${TMPDIR:-/tmp}"
LOG_PREFIX="$LOG_DIR/downright-test-$LOG_TAG"
TEST_LOG="$LOG_PREFIX.log"
CLI_BUILD_LOG="$LOG_DIR/downright-cli-build-$LOG_TAG.log"
VERBOSE_FLAG=""
if [ "${CHECK_VERBOSE_BUILD:-0}" = "1" ]; then VERBOSE_FLAG=--verbose; fi

# CLT ships Testing.framework outside SwiftPM's default search paths. Without
# -F the generated runner can compile out Swift Testing and execute zero tests.
CLT_FRAMEWORKS="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
TEST_FLAGS=()
SELECTED_DEVELOPER="$(xcode-select -p 2>/dev/null || true)"
if [[ "$SELECTED_DEVELOPER" == /Library/Developer/CommandLineTools* ]] \
    && [ -d "$CLT_FRAMEWORKS/Testing.framework" ]; then
    TEST_FLAGS=(-Xswiftc -F -Xswiftc "$CLT_FRAMEWORKS")
    TEST_SCRATCH="${TEST_SCRATCH:-${SCRATCH}-test}"
else
    TEST_SCRATCH="${TEST_SCRATCH:-$SCRATCH}"
fi

# Worker tests launch the actual CLI from $SCRATCH. When the tests build in
# that same graph, `swift test` builds `down` before running anything. A
# separate `--product` build there would plan a different manifest and make
# `swift test` re-check and relink the CLI. A separate test graph never builds
# it, so build it here, even on a cold focused run.
if [ "$TEST_SCRATCH" != "$SCRATCH" ] || [ "${#TEST_FLAGS[@]}" -gt 0 ]; then
    if ! swift build --scratch-path "$SCRATCH" --product down > "$CLI_BUILD_LOG" 2>&1; then
        tail -40 "$CLI_BUILD_LOG" >&2
        exit 1
    fi
fi
if ! CLI_BIN_DIRECTORY="$(swift build --scratch-path "$SCRATCH" --show-bin-path)"; then
    echo "test: cannot locate the built CLI for worker tests" >&2
    exit 1
fi
export DOWNRIGHT_TEST_CLI_EXECUTABLE="$CLI_BIN_DIRECTORY/down"

# The test job runs under job control, which gives the whole pipeline its own
# process group. The first process records that group id, so completion can
# wait for the group — not merely the leader — to empty.
run_swift_tests() {
    swift test ${VERBOSE_FLAG:+"$VERBOSE_FLAG"} --no-parallel --scratch-path "$TEST_SCRATCH" \
        ${TEST_FLAGS[@]+"${TEST_FLAGS[@]}"} ${TEST_SELECTION[@]+"${TEST_SELECTION[@]}"}
}

# Give a just-finishing worker a short grace period, then terminate the group
# and fail the gate: a test process outliving the command is a completion bug,
# not something to leave running behind the prompt.
TEST_HOST_LEFT_PROCESSES=0
wait_for_test_host() {
    local group deadline
    [ -s "$TEST_PGID_FILE" ] || return 0
    group="$(cat "$TEST_PGID_FILE")"
    deadline=$((SECONDS + 3))
    while kill -0 -"$group" 2>/dev/null; do
        if [ "$SECONDS" -ge "$deadline" ]; then
            echo "test: terminating processes left behind by the test host (group $group)" >&2
            kill -TERM -"$group" 2>/dev/null || true
            sleep 0.2
            kill -KILL -"$group" 2>/dev/null || true
            TEST_HOST_LEFT_PROCESSES=1
            return 1
        fi
        sleep 0.05
    done
    return 0
}

if [ "${CI:-}" = "true" ]; then
    # Preserve progress and collect stack evidence from this gate's own descendants.
    python3 -u "$ROOT/Scripts/sample-test-processes.py" \
        --parent-pid "$$" --output-prefix "$LOG_PREFIX" &
    TEST_DIAGNOSTICS_PID=$!
    set -m
    {
        NSUnbufferedIO=YES run_swift_tests 2>&1
        printf '%s' "$?" > "$TEST_HOST_STATUS_FILE"
    } | tee "$TEST_LOG" &
    TEST_JOB_PID=$!
    printf '%s' "$(ps -o pgid= -p "$TEST_JOB_PID" | tr -d ' ')" > "$TEST_PGID_FILE"
    set +m
    wait "$TEST_JOB_PID" 2>/dev/null || true
    kill "$TEST_DIAGNOSTICS_PID" 2>/dev/null || true
    wait "$TEST_DIAGNOSTICS_PID" 2>/dev/null || true
else
    # Stream a pytest-style progress line per suite instead of going silent
    # until the end: the app suites create real windows, and a run with no
    # output is indistinguishable from tests still executing after the command.
    set -m
    {
        run_swift_tests 2>&1
        printf '%s' "$?" > "$TEST_HOST_STATUS_FILE"
    } | tee "$TEST_LOG" | grep --line-buffered -aE \
        "Suite .* (started|passed|failed)|Test run with [0-9]+ tests?|failed after|Expectation failed|error:" &
    TEST_JOB_PID=$!
    printf '%s' "$(ps -o pgid= -p "$TEST_JOB_PID" | tr -d ' ')" > "$TEST_PGID_FILE"
    set +m
    wait "$TEST_JOB_PID" 2>/dev/null || true
fi
TEST_STATUS="$(cat "$TEST_HOST_STATUS_FILE" 2>/dev/null || echo 1)"
wait_for_test_host || TEST_STATUS=1

grep -aE "Test run|✘|Suite .* (passed|failed)|error:|failed after" "$TEST_LOG" | tail -40
if [ "$TEST_HOST_LEFT_PROCESSES" -ne 0 ]; then
    echo "    TESTS LEFT PROCESSES RUNNING — the test host outlived its command"
    exit 1
fi
if [ "$TEST_STATUS" -ne 0 ]; then
    echo "    Failure details"
    grep -aE -A 3 "✘|Expectation failed|Issue recorded|error:|failed after" "$TEST_LOG" | head -120
    echo "    TESTS FAILED (swift test exited $TEST_STATUS) — see $TEST_LOG"
    exit 1
fi

# Read completed Swift Testing summaries, subtracting skipped tests. XCTest
# can also emit a successful zero count on a Swift Testing-only toolchain.
# Match the message, not its leading glyph: Swift Testing 6.4 emits private-use
# symbols (U+1007C8 started, U+10105B passed/failed) where older toolchains
# printed `◇`, `✔` and `✘`, and a glyph-anchored regex counts zero runs on the
# newer toolchain.
COUNT="$(LC_ALL=en_US.UTF-8 awk '
    / Test run with [0-9]+ tests?/ { count += $5 }
    / Test .* skipped/ { skipped++ }
    END { print count - skipped }
' "$TEST_LOG")"
# A test runner can stop after AppKit event posting without a summary yet exit
# 0 (https://github.com/swiftlang/swift/issues/91716). Every started Swift
# Testing run must reach its completion line, or its tests did not all run.
STARTED="$(grep -ac 'Test run started' "$TEST_LOG")"
FINISHED="$(grep -acE 'Test run with [0-9]+ tests?' "$TEST_LOG")"
if [ "$STARTED" -ne "$FINISHED" ]; then
    echo "    INCOMPLETE — $STARTED Swift Testing runs started but $FINISHED finished ($TEST_LOG)"
    exit 1
fi
if ! [[ "$COUNT" =~ ^[1-9][0-9]*$ ]]; then
    echo "    NO TESTS RAN — check the filter or selected Swift toolchain ($TEST_LOG)"
    exit 1
fi
echo "    $COUNT tests executed"
