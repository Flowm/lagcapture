#!/bin/bash
# Exercise listing commands in a disposable checkout with a local asc stub.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/ios/"{Config,scripts,metadata/ios/1.0}
cp Config/App.xcconfig "$work/ios/Config/"
cp scripts/{listing,screenshots,shots}.sh "$work/ios/scripts/"
cd "$work/ios"
export PATH="$PWD:$PATH" ASC_APP_ID=test
unset VERSION

cat > asc <<'STUB'
#!/bin/bash
set -euo pipefail
case "$1 $2" in
    "versions list") cat versions.json ;;
    "metadata pull")
        # --platform IOS --version TARGET --dir DIR
        mkdir -p "$8/app-info"
        echo '{"name":"LagCapture"}' > "$8/app-info/en-US.json"
        if [[ ! -f empty-draft ]]; then
            mkdir -p "$8/version/$6"
            echo '{"description":"Updated"}' > "$8/version/$6/en-US.json"
        fi
        ;;
    "localizations list") jq -n --arg id "$6" '{data:[{id:$id}]}' ;;
    "screenshots download") echo "$4" > "$6/version" ;;
    "screenshots upload")
        [[ "$4" == "draft" && "$*" == *" --replace --dry-run "* ]]
        echo "${10}" >> uploads
        ;;
    *) exit 1 ;;
esac
STUB
chmod +x asc

echo '{"description":"Original"}' > metadata/ios/1.0/en-US.json
cp metadata/ios/1.0/en-US.json original.json
echo '{"data":[{"attributes":{"versionString":"1.0","appVersionState":"IN_REVIEW"}}]}' > versions.json
scripts/listing.sh metadata-download
jq -e '.description == "Updated"' metadata/ios/1.0/en-US.json >/dev/null
cmp original.json build/previous-metadata.*/metadata/ios/1.0/en-US.json

cat > versions.json <<'JSON'
{"data":[
  {"attributes":{"versionString":"1.0","appVersionState":"READY_FOR_DISTRIBUTION"}},
  {"attributes":{"versionString":"2.0","appVersionState":"IN_REVIEW"}}
]}
JSON
cp metadata/ios/1.0/en-US.json saved.json
scripts/listing.sh metadata-download
cmp saved.json metadata/ios/1.0/en-US.json
test -f metadata/ios/2.0/en-US.json
scripts/listing.sh screenshots-download
test "$(cat screenshots/app-store/version)" = 2.0

cp original.json metadata/ios/2.0/en-US.json
VERSION=1.0 scripts/listing.sh metadata-download
cmp original.json metadata/ios/2.0/en-US.json
touch empty-draft
scripts/listing.sh metadata-download
cmp original.json metadata/ios/2.0/en-US.json

# Check staging and version selection without requiring generated screenshots.
cat > sips <<'STUB'
#!/bin/bash
cat "${!#}"
STUB
chmod +x sips
. scripts/shots.sh
for type in $types; do
    mkdir -p "screenshots/$type"
    read -r width height <<< "$(size "$type")"
    for name in $shots; do
        printf 'pixelWidth: %s\npixelHeight: %s\nhasAlpha: no\nformat: png\n' "$width" "$height" > "screenshots/$type/$name.png"
    done
done
scripts/listing.sh screenshots-validate
echo '{"data":[{"id":"draft","attributes":{"platform":"IOS","versionString":"2.0","appVersionState":"PREPARE_FOR_SUBMISSION"}}]}' > versions.json
if VERSION=1.0 DRY_RUN=1 scripts/listing.sh screenshots-upload 2>/dev/null; then exit 1; fi
test ! -e uploads
VERSION=2.0 DRY_RUN=1 scripts/listing.sh screenshots-upload
test "$(paste -sd ' ' uploads)" = "$types"
echo 'hasAlpha: yes' >> "screenshots/$type/$name.png"
if scripts/listing.sh screenshots-validate 2>/dev/null; then exit 1; fi

# Failed captures must remove only the simulator created by this invocation.
cat > xcrun <<'STUB'
#!/bin/bash
echo "$*" >> calls
case "$1 $2" in
    "simctl list") echo '{"runtimes":[{"name":"iOS 27.2","isAvailable":true,"identifier":"test"}]}' ;;
    "simctl create") echo disposable ;;
    "simctl delete") test "$3" = disposable ;;
    *) exit 1 ;;
esac
STUB
cat > xcodebuild <<'STUB'
#!/bin/bash
echo "$*" > build-args
exit 65
STUB
chmod +x xcrun xcodebuild
unset RESULT SHOTS
if scripts/screenshots.sh "iOS 27.2" 2>/dev/null; then exit 1; fi
grep -q -- '-destination id=disposable -parallel-testing-enabled NO' build-args
test "$(tail -1 calls)" = "simctl delete disposable"
test "$(wc -l < calls)" -eq 3
echo "Listing tests passed."
