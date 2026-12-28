#!/bin/bash
#
# Copyright ©2026 Syd Polk. All Rights Reserved.
# SPDX-License-Identifier: BSD-3-Clause
#
# **Runs every test, on everything the app is released for.** This is the run
# made once before a release:
#
#   mac          the whole MyMusicLibrary scheme on this Mac: the app's tests,
#                and MusicCore's;
#   ios          builds MusicCore and its tests for iOS, and does not run them,
#                so it needs no simulator. There is no app for iOS yet. Once
#                there is, the tests are to run on simulators too.
#
# **Apple silicon only**, as macOS 27 is.
#
# **This does launch My Music Library**, on this Mac, to host the app's tests.
#
# **Everything is built unsigned**, into <output>, so this runs on a Mac that
# has no signing certificate and never touches Xcode's own build folders. What
# it tests is the Debug build, not the archive a release is made from.
#
# **Every run is made, whatever the one before it did**, so one pass says
# everything that is wrong. The exit status is 0 only if all of them passed.
# The last thing printed is a count for each run of the tests that passed,
# failed, failed as expected, and were expected to fail and passed.
#
# Asks nothing and changes nothing in the repository, so a release script or a
# CI job can call it as it is. Anyone may run it, an agent included.

set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT="${MML_BUILD_ROOT:-$HOME/Library/Developer/Xcode/DerivedData/MyMusicLibrary-scripts}/release-tests"
RUNS=()

usage() {
    cat <<'HELPTEXT'
Runs every one of My Music Library's tests on this Mac, the app's and
MusicCore's, and builds MusicCore for iOS. The run made once before a release.

USAGE
  ./Scripts/run-tests-release.sh [options] [run ...]

RUNS
  mac          xcodebuild: the whole MyMusicLibrary scheme on this Mac. The
               app's tests, which My Music Library is launched to host, and
               MusicCore's.
  ios          MusicCore and its tests, built for iOS and not run.

  With none named, both.

OPTIONS
  --output <dir>       Where things are built and the logs are kept. Default:
                       ~/Library/Developer/Xcode/DerivedData/MyMusicLibrary-scripts/release-tests
                       or $MML_BUILD_ROOT/release-tests. Never the repository.
  -h, --help           This.

NEEDS
  Xcode, for xcodebuild, with its iOS platform. No simulator.

RESULT
  The logs, and the tests' .xcresult, in <output>. At the end, whether each run
  passed, and how many of its tests:

    passed
    failed
    failed as expected       a known issue
    were expected to fail    and passed. That fails the run, which is the
                             signal to take the marking off.

EXIT STATUS
  0  every run passed
  1  a run failed
  2  it could not start: a bad option, or something it needs is missing
HELPTEXT
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --output)
            [[ -n "${2:-}" ]] || { echo "--output needs a directory" >&2; exit 2; }
            OUTPUT="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        mac|ios) RUNS+=("$1"); shift ;;
        *) echo "unknown option or run: $1" >&2; usage >&2; exit 2 ;;
    esac
done
(( ${#RUNS[@]} > 0 )) || RUNS=(mac ios)

case "$OUTPUT" in
    "$REPO"|"$REPO"/*) echo "refusing to build inside the repository: $OUTPUT" >&2; exit 2 ;;
esac

wants() { [[ " ${RUNS[*]} " == *" $1 "* ]]; }

# Everything that would stop a run, found before any of them is made.
problems=()
[[ "$(uname -s)" == "Darwin" ]] || problems+=("this runs on a Mac; this is $(uname -s)")
command -v xcodebuild >/dev/null || problems+=("no xcodebuild on the PATH; install Xcode")
if (( ${#problems[@]} > 0 )); then
    echo "cannot run the tests:" >&2
    printf '  %s\n' "${problems[@]}" >&2
    exit 2
fi

mkdir -p "$OUTPUT" || exit 2

xcode() {
    xcodebuild -project "$REPO/MyMusicLibrary.xcodeproj" "$@" \
        CODE_SIGNING_ALLOWED=NO
}

# Every run leaves <output>/<run>.status, its exit status and how long it took,
# for the table at the end.
record() { echo "$2 $((SECONDS - $3))" > "$OUTPUT/$1.status"; }

# What an earlier pass left for a run is removed before it is made again, so
# that a run that stops early is not counted from the last one's results.
forget() {
    rm -rf "$OUTPUT/$1.xcresult"
    rm -f "$OUTPUT/$1.status" "$OUTPUT/$1.log" "$OUTPUT/$1-build.log" "$OUTPUT/$1-summary.json"
}

# The log that says the most about a run: its tests', or the build's if it got
# no further than that.
log_of() {
    local log
    for log in "$OUTPUT/$1.log" "$OUTPUT/$1-build.log"; do
        [[ -f "$log" ]] && { echo "$log"; return; }
    done
}

# build <run> <scheme> <derived data> <destination> [build settings]
build() {
    local run="$1" scheme="$2" derived="$3" destination="$4"
    shift 4
    xcode -scheme "$scheme" -quiet -destination "$destination" -derivedDataPath "$derived" \
        build-for-testing "$@" > "$OUTPUT/$run-build.log" 2>&1
}

# check <run> <scheme> <derived data> <destination> [xcodebuild options]
#
# Built and tested in two steps: built unsigned, `xcodebuild test` stops at the
# test bundle it then cannot sign. The failures' own words are not in what
# xcodebuild prints, so the result bundle's summary is kept beside it.
check() {
    local run="$1" scheme="$2" derived="$3" destination="$4" status=0
    local bundle="$OUTPUT/$run.xcresult"
    shift 4
    xcode -scheme "$scheme" -destination "$destination" -derivedDataPath "$derived" -resultBundlePath "$bundle" \
        -collect-test-diagnostics never "$@" test-without-building > "$OUTPUT/$run.log" 2>&1 || status=1
    [[ -d "$bundle" ]] || return 1
    xcrun xcresulttool get test-results summary --path "$bundle" > "$OUTPUT/$run-summary.json"
    return "$status"
}

mac() {
    local derived="$OUTPUT/xcode-mac" started=$SECONDS status=1
    echo "==> Mac"
    forget mac
    build mac MyMusicLibrary "$derived" "platform=macOS,arch=arm64" \
        && check mac MyMusicLibrary "$derived" "platform=macOS,arch=arm64" \
        && status=0
    record mac "$status" "$started"
}

# For a device, since that needs no simulator to be installed. The tests are
# built too, so that they go on compiling for iOS.
ios() {
    local started=$SECONDS status=1
    echo "==> iOS, which is built and not run"
    forget ios
    build ios MusicCore "$OUTPUT/xcode-ios" "generic/platform=iOS" && status=0
    record ios "$status" "$started"
}

# What each run's tests did, as four numbers: passed, failed, failed as
# expected, and expected to fail but passed. A test of the last kind is taken
# out of the failed, so the four add up to the tests that ran. From the result
# bundle's summary.
count_bundle() {
    local json="$OUTPUT/$1-summary.json" passed failed expected surprised
    [[ -f "$json" ]] || { echo "0 0 0 0"; return; }
    passed="$(plutil -extract passedTests raw -o - "$json")"
    failed="$(plutil -extract failedTests raw -o - "$json")"
    expected="$(plutil -extract expectedFailures raw -o - "$json")"
    surprised="$(grep -cE '"failureText" *: *"(Known issue was not recorded|Expected failure .* but none recorded)' "$json")"
    echo "$passed $((failed - surprised)) $expected $surprised"
}

# The system a run's tests ran on, as the result bundle has it: "iOS 27.0, ".
# Nothing for a run that has no bundle.
system_of() {
    local json="$OUTPUT/$1-summary.json" platform version
    [[ -f "$json" ]] || return
    platform="$(plutil -extract devicesAndConfigurations.0.device.platform raw -o - "$json" 2>/dev/null)" || return
    version="$(plutil -extract devicesAndConfigurations.0.device.osVersion raw -o - "$json" 2>/dev/null)" || return
    echo "$platform $version, "
}

echo "My Music Library $(sed -n 's/^MARKETING_VERSION = //p' "$REPO/Version.xcconfig")" \
    "($(sed -n 's/^CURRENT_PROJECT_VERSION = //p' "$REPO/Version.xcconfig"))," \
    "at $(git -C "$REPO" rev-parse --short HEAD)$([[ -z "$(git -C "$REPO" status --porcelain)" ]] || echo ", with changes not committed")"
echo

# Each run's name in the table, and the name its files go by.
labels=()
files=()
if wants mac; then mac; labels+=("Mac"); files+=("mac"); fi
if wants ios; then ios; labels+=("iOS"); files+=("ios"); fi
echo

ROW='%-18s %7s %7s %10s %12s   %s\n'
failed=0
rows=()
totals=(0 0 0 0)
for (( i = 0; i < ${#files[@]}; i++ )); do
    file="${files[i]}"
    read -r status seconds < "$OUTPUT/$file.status"
    read -r -a counts <<< "$(count_bundle "$file")"
    system="$(system_of "$file")"
    for n in 0 1 2 3; do totals[n]=$((totals[n] + counts[n])); done
    if (( status == 0 )); then
        note="${system}passed in ${seconds}s"
        [[ "$file" == ios ]] && note="built in ${seconds}s, tests not run"
    else
        note="${system}FAILED in ${seconds}s: $(log_of "$file")"
        failed=1
        # A run that fails with no test failing did not get as far as its tests.
        if (( counts[1] + counts[3] == 0 )); then
            note="$note (it did not run to the end)"
        elif [[ -f "$OUTPUT/$file-summary.json" ]]; then
            echo "==> ${labels[i]} failed"
            cat "$OUTPUT/$file-summary.json"
            echo
        fi
    fi
    rows+=("$(printf "$ROW" "${labels[i]}" "${counts[@]}" "$note")")
done

printf "$ROW" "" "" "" "expected" "expected to" ""
printf "$ROW" "" "passed" "failed" "failures" "fail, passed" ""
printf '%s\n' "${rows[@]}"
printf "$ROW" "total" "${totals[@]}" ""
exit "$failed"
