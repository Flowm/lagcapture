#!/bin/bash
set -euo pipefail
root=$PWD
cd "$(dirname "$0")/.."
. scripts/shots.sh
selected=${SHOTS:-$shots}
for name in $selected; do
    [[ " $shots " == *" $name "* ]] || { echo "Choose from $shots" >&2; exit 1; }
done

mkdir -p build
work=$(mktemp -d "$PWD/build/screenshots.XXXXXX")
simulator=
cleanup() {
    local status=$?
    if [[ -n "$simulator" ]]; then
        xcrun simctl delete "$simulator" || status=1
    fi
    if (( status == 0 )); then rm -rf "$work"; else echo "Diagnostics in $work" >&2; fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

create_simulator() {
    # The caption crops target this phone's exact resolution. The Duo runtime
    # can share the iOS version, so try each matching runtime until one works.
    local runtimes runtime id
    runtimes=$(xcrun simctl list runtimes --json |
        jq -r --arg prefix "$1" '.runtimes[] | select(.isAvailable and (.name | startswith($prefix))) | .identifier')
    for runtime in $runtimes; do
        if id=$(xcrun simctl create "LagCapture-${work##*/}" "iPhone 18 Pro" "$runtime" 2>>"$work/create.log"); then
            simulator=$id
            return
        fi
    done
    if [[ -s "$work/create.log" ]]; then cat "$work/create.log" >&2; fi
    echo "Could not create an iPhone 18 Pro on $1" >&2
    exit 1
}

capture() {
    if [[ -n "${RESULT:-}" ]]; then
        result=$RESULT
        [[ "$result" = /* ]] || result="$root/$result"
    else
        result="$work/shots.xcresult"
        create_simulator "$1"
        TEST_RUNNER_LAGCAPTURE_SHOTS="$selected" \
            xcodebuild -quiet -project LagCapture.xcodeproj -scheme LagCapture -derivedDataPath build/DerivedData \
            -destination "id=$simulator" -parallel-testing-enabled NO \
            -only-testing:LagCaptureUITests/StoreScreenshots \
            -resultBundlePath "$result" CODE_SIGNING_ALLOWED=NO test
    fi
    xcrun xcresulttool export attachments --path "$result" --output-path "$work/export"

    # Publish only after every requested attachment has been found and captioned.
    mkdir "$work/raw"
    for name in $selected; do
        file=$(jq -er --arg prefix "${name}_" '[.[].attachments[] |
            select((.suggestedHumanReadableName // "") | startswith($prefix))] |
            select(length == 1) | .[0].exportedFileName' "$work/export/manifest.json") ||
            { echo "Expected one attachment for $name" >&2; exit 1; }
        mv "$work/export/$file" "$work/raw/$name.png"
    done
}

raw=screenshots/raw
folders=$types
if [[ "$1" != --caption-only ]]; then
    capture "$1"
    raw="$work/raw"
    folders="raw $types"
fi
for type in $types; do
    mkdir "$work/$type"
    swift scripts/caption.swift "$raw" "$work/$type" $(size "$type") $selected
done
for folder in $folders; do
    mkdir -p "screenshots/$folder"
    mv "$work/$folder/"*.png "screenshots/$folder/"
done
echo "Saved $selected in ios/screenshots/ for $types"
