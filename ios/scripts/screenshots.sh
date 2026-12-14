#!/bin/bash
set -euo pipefail
root=$PWD
cd "$(dirname "$0")/.."
. scripts/shots.sh
selected=${SHOTS:-$shots}
for name in $selected; do
    [[ " $shots " == *" $name "* ]] || { echo "Choose from $shots" >&2; exit 1; }
done

mkdir -p ../build
work=$(mktemp -d "$PWD/../build/screenshots.XXXXXX")
trap 'if [[ $? == 0 ]]; then rm -rf "$work"; else echo "Diagnostics in $work" >&2; fi' EXIT
capture() {
    if [[ -n "${RESULT:-}" ]]; then
        result=$RESULT
        [[ "$result" = /* ]] || result="$root/$result"
    else
        result="$work/shots.xcresult"
        # Xcode clones the simulator only when parallel testing has more than one
        # worker. The single test keeps all four captures on the same clone.
        TEST_RUNNER_LAGCAPTURE_SHOTS="$selected" \
            xcodebuild -quiet -project LagCapture.xcodeproj -scheme LagCapture -derivedDataPath ../build/DerivedData \
            -destination "$1" -parallel-testing-enabled YES -parallel-testing-worker-count 2 \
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
