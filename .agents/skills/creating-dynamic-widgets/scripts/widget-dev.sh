#!/bin/bash
# Checks a directory of widget programs without publishing them. See ../SKILL.md, "Verify".
# Mac with Xcode only: every command runs swift test or xcodebuild, and most drive the iOS Simulator.
#
#   widget-dev.sh validate [programs-dir]             runtime checks and a text report, on the Mac
#   widget-dev.sh run <function> [programs-dir]       runs an actions.js function; prints the state and strings
#   widget-dev.sh snapshot [programs-dir] [out-dir]   PNGs per fixture, family and appearance, in the simulator
#   widget-dev.sh build                               builds WidgetDemo and installs it in the simulator
#   widget-dev.sh install  [programs-dir]             installs programs into the simulator's Display widget store
#   widget-dev.sh reload                              reloads the Home Screen widgets' timelines
#   widget-dev.sh age <key>                           makes a stored program due for refresh, then reloads
#   widget-dev.sh lock | unlock                       holds the simulator lock across several commands
#
# programs-dir defaults to $DWK_PROGRAMS, then Examples/Programs. DWK_ONLY=key1,key2 limits a run.
# install also reads DWK_FIXTURE=name to save fixtures/<name>.json as the widget's state.
# run starts from DWK_FIXTURE (default: the defaults), passes DWK_ARGS (JSON) as ctx.args, and adds
# DWK_AFTER milliseconds to the fixture's date, e.g. DWK_AFTER=86400000 for the same state a day later.
# snapshot, build, install and reload need SIMULATOR_UDID (a booted iOS 18+ simulator).
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)
PROJECT="$ROOT/Examples/WidgetDemo/WidgetDemo.xcodeproj"
DERIVED=${DWK_DERIVED_DATA:-$ROOT/.build/WidgetDemo}
LOCK=${DWK_SIM_LOCK:-/tmp/dwk-sim.lock}
APP_ID=com.winstondu.DynamicWidgetKit
held=0

absolute() { (cd "$1" && pwd); }
programs() { absolute "${1:-${DWK_PROGRAMS:-$ROOT/Examples/Programs}}"; }
# Every command but lock and unlock needs macOS and Xcode's command line tools.
require_mac() {
    [ "$(uname -s)" = Darwin ] || { echo "widget-dev.sh runs only on macOS with Xcode." >&2; exit 69; }
    command -v xcodebuild >/dev/null && xcrun --find simctl >/dev/null 2>&1 \
        || { echo "widget-dev.sh needs Xcode (xcodebuild, simctl); install it and run xcode-select." >&2; exit 69; }
}
simulator() { : "${SIMULATOR_UDID:?Set SIMULATOR_UDID to a booted iOS simulator}"; }

# One agent at a time may build for, or drive, the simulator. `lock` keeps it for the caller.
acquire() {
    [ "${DWK_SIM_LOCK_HELD:-0}" = 1 ] && return
    wait_lock
    held=1
    trap release EXIT INT TERM
}
release() { if [ "$held" = 1 ]; then rmdir "$LOCK" 2>/dev/null || true; rm -f "$LOCK.owner"; held=0; fi; }
# The owner note sits beside the lock, so a plain `rmdir` still releases it.
wait_lock() {
    until mkdir "$LOCK" 2>/dev/null; do
        echo "Waiting for $LOCK ($(cat "$LOCK.owner" 2>/dev/null || echo "owner unknown")) ..." >&2; sleep 10
    done
    echo "${DWK_ONLY:-pid $$}: ${cmd:-lock} since $(date +%H:%M:%S)" > "$LOCK.owner"
}

build() {
    xcodebuild build-for-testing -project "$PROJECT" -scheme WidgetDemo -skipMacroValidation \
        -destination "platform=iOS Simulator,id=$SIMULATOR_UDID" -derivedDataPath "$DERIVED" -quiet
    xcrun simctl install "$SIMULATOR_UDID" "$DERIVED/Build/Products/Debug-iphonesimulator/WidgetDemo.app"
}

# Without an App Group, a simulator's widget extension keeps the Console and Display store here.
store() {
    echo "$HOME/Library/Developer/CoreSimulator/Devices/$SIMULATOR_UDID/data/Library/Application Support/Widgets-v2.sqlite"
}

# Reinstalling the app makes WidgetKit ask every placed widget for a new timeline.
reload() {
    local app
    app=$(xcrun simctl get_app_container "$SIMULATOR_UDID" "$APP_ID" app)
    xcrun simctl install "$SIMULATOR_UDID" "$app"
}

cmd=${1:-}
case "$cmd" in validate|run|snapshot|build|install|reload|age) require_mac ;; esac
case "$cmd" in
validate)
    cd "$ROOT" && DWK_PROGRAMS=$(programs "${2:-}") swift test --filter ProgramDirectoryTests/validates
    ;;
run)
    : "${2:?Name the actions.js function to run}"
    cd "$ROOT" && DWK_PROGRAMS=$(programs "${3:-}") DWK_RUN=$2 swift test --filter ProgramDirectoryTests/runs
    ;;
snapshot)
    simulator
    out=${3:-${DWK_SNAPSHOTS:-$ROOT/.build/widget-snapshots}}
    mkdir -p "$out"
    acquire
    out=$(absolute "$out")
    status=0
    TEST_RUNNER_DWK_PROGRAMS=$(programs "${2:-}") TEST_RUNNER_DWK_SNAPSHOTS=$out TEST_RUNNER_DWK_ONLY=${DWK_ONLY:-} \
        xcodebuild test -project "$PROJECT" -scheme WidgetDemo -skipMacroValidation \
        -destination "platform=iOS Simulator,id=$SIMULATOR_UDID" -derivedDataPath "$DERIVED" \
        -collect-test-diagnostics never -only-testing:WidgetDemoTests/ProgramSnapshotTests \
        > "$out/xcodebuild.log" 2>&1 || status=$?
    # Only this run's reports: the folder may hold older ones for other programs.
    for report in "$out"/*/report.txt; do
        key=$(basename "$(dirname "$report")")
        case ",${DWK_ONLY:-$key}," in *",$key,"*) cat "$report" 2>/dev/null || true ;; esac
    done
    grep -E "error:|\*\* TEST" "$out/xcodebuild.log" || true
    echo "Snapshots: $out/<key>/<fixture>.png (contact sheet) and <fixture>-<family>-<light|dark>.png. Log: $out/xcodebuild.log"
    exit "$status"
    ;;
build)
    simulator; acquire; build
    ;;
install)
    simulator; acquire
    xcrun simctl get_app_container "$SIMULATOR_UDID" "$APP_ID" app >/dev/null 2>&1 || build
    database=$(store)
    [ -d "$(dirname "$database")" ] || { echo "No simulator data at $(dirname "$database")" >&2; exit 1; }
    (cd "$ROOT" && DWK_PROGRAMS=$(programs "${2:-}") DWK_STORE=$database swift test --filter ProgramDirectoryTests/installs)
    reload
    ;;
reload)
    simulator; acquire; reload
    ;;
age)
    # A refresh function runs when a timeline is built and the state was saved at least five minutes ago.
    simulator; acquire
    sqlite3 "$(store)" "UPDATE documents SET updated_at = updated_at - 600 WHERE program_key = '${2:?Name the program key}'"
    reload
    ;;
lock)
    wait_lock
    echo "Locked. Run commands with DWK_SIM_LOCK_HELD=1, then '$0 unlock'."
    ;;
unlock)
    rmdir "$LOCK" 2>/dev/null || true; rm -f "$LOCK.owner"
    ;;
*)
    sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit 64
    ;;
esac
