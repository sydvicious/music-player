#!/bin/bash
#
# Copyright ©2026 Syd Polk. All Rights Reserved.
# SPDX-License-Identifier: BSD-3-Clause
#
# Measures how fast the app's own code finds music, reads its tags and sorts it,
# on a folder of any size, and counts the tracks that have each tag.
#
#   Scripts/measure-library.sh <folder> [how many files to read at once]...
#
# With no numbers, it tries 4, 1, 2, 8, 16 and then 4 again. Each number reads the
# whole folder once, so for a very large one, give only a few, such as 4 8.
#
# It only reads the music. Its library is in memory, so the app's own is not
# touched, and it builds in a temporary folder. It needs Xcode 27 or later.

set -euo pipefail

usage() { sed -n '/^# Measures/,/^$/p' "$0" | sed 's/^# \{0,1\}//'; }

case "${1:-}" in
    "") usage >&2; exit 2 ;;
    -h | --help) usage; exit 0 ;;
esac

folder="$1"
shift
if [[ ! -d "$folder" ]]; then
    echo "There is no folder at $folder." >&2
    exit 1
fi
if [[ $# -eq 0 ]]; then set -- 4 1 2 8 16 4; fi
for limit in "$@"; do
    if [[ ! "$limit" =~ ^[1-9][0-9]*$ ]]; then
        echo "$limit is not a number of files." >&2
        exit 2
    fi
done

repo="$(cd "$(dirname "$0")/.." && pwd)"
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT

echo "Building..."
xcrun swiftc -O -swift-version 6 -parse-as-library -o "$build/measure-library" \
    "$repo"/MusicCore/*.swift "$repo/Scripts/measure-library.swift"
"$build/measure-library" "$folder" "$@"
