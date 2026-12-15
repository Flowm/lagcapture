#!/bin/bash
# Keep Satvis's checked-in layout. asc expects version/<version>/ next to app-info/.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ASC_APP_ID:?Run the listing targets through make}"
fail() { echo "$*" >&2; exit 1; }
check_version() {
    [[ "$1" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || fail "Invalid iOS version '$1'"
}
version=${VERSION:-$(awk '$1 == "MARKETING_VERSION" {print $3}' Config/App.xcconfig)}
check_version "$version"
mkdir -p build
stage=$(mktemp -d build/listing.XXXXXX)
trap 'rm -rf "$stage"' EXIT

editable=PREPARE_FOR_SUBMISSION,DEVELOPER_REJECTED,REJECTED,METADATA_REJECTED,INVALID_BINARY

editable_version() {
    asc versions list --platform IOS --version "$version" \
        --state "$editable" --output json |
        jq -er --arg version "$version" --arg editable "$editable" '
            .data | select(length == 1) | .[0] |
            select(.attributes.versionString == $version and .attributes.platform == "IOS") |
            (.attributes.appVersionState // .attributes.appStoreState) as $state |
            select(($editable | split(",") | index($state)) != null) |
            .id | strings | select(length > 0)' || fail "No editable iOS version $version"
}

# asc's default lookup can select a removed version ahead of the live one.
download_version() {
    if [[ -n "${VERSION:-}" ]]; then
        printf '%s\n' "$VERSION"
        return
    fi
    # Drafts in review can still be downloaded. Prefer the current state over
    # appStoreState, which can still say READY_FOR_SALE after removal.
    asc versions list --platform IOS --paginate --output json |
        jq -er --arg drafts "$editable,READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW" '
            ($drafts | split(",")) as $states |
            [.data[].attributes |
                (.appVersionState // .appStoreState) as $state |
                if ($states | index($state)) != null then .priority = 1
                elif $state == "READY_FOR_DISTRIBUTION" or $state == "READY_FOR_SALE" then .priority = 0
                else empty end] |
            max_by(.priority, .createdDate).versionString' ||
        fail "Could not select an active draft or live iOS version. Set VERSION to download a specific version."
}

case "$1" in
    metadata-validate|metadata-upload)
        test -f "metadata/ios/$version/en-US.json" && test -f metadata/app-info/en-US.json ||
            fail "Missing en-US metadata for iOS $version"
        mkdir "$stage/version"
        cp -R metadata/app-info "$stage/"
        cp -R "metadata/ios/$version" "$stage/version/"
        asc metadata validate --dir "$stage" --output table
        [[ $(plutil -extract PrivacyPolicyURL raw Config/Info.plist) == "$(jq -er .privacyPolicyUrl metadata/app-info/en-US.json)" ]] ||
            fail "The in-app and listing privacy URLs must match. Check ios/Config/Info.plist."
        if [[ "$1" == metadata-upload ]]; then
            editable_version >/dev/null
            asc metadata push --platform IOS --version "$version" --dir "$stage" \
                ${DRY_RUN:+--dry-run} --output table
        fi
        ;;
    metadata-download)
        target=$(download_version)
        check_version "$target"
        asc metadata pull --platform IOS --version "$target" --dir "$stage/pull"
        mkdir "$stage/metadata"
        mv "$stage/pull/app-info" "$stage/metadata/app-info"
        # asc omits version/ entirely on a new app with no description yet.
        if [[ -d "$stage/pull/version" ]]; then
            mv "$stage/pull/version" "$stage/metadata/ios"
        fi
        shopt -s nullglob
        for file in "$stage"/metadata/{app-info,ios/*}/*.json; do
            jq . "$file" > "$stage/formatted"
            mv "$stage/formatted" "$file"
        done
        localizations=("$stage/metadata/ios/$target/"*.json)
        if (( ${#localizations[@]} == 0 )); then
            empty=$(mktemp -d build/empty-listing.XXXXXX)
            mv "$stage/metadata" "$empty/"
            echo "No remote version text yet. Saved app info in $empty/metadata and kept the local draft."
            exit 0
        fi
        # asc pulls one version. Preserve the others without reformatting them.
        for previous in metadata/ios/*; do
            [[ "${previous##*/}" == "$target" ]] || cp -Rp "$previous" "$stage/metadata/ios/"
        done
        # Keep the previous app info and draft recoverable.
        if [[ -d metadata ]]; then
            backup=$(mktemp -d build/previous-metadata.XXXXXX)
            mv metadata "$backup/"
            echo "Previous listing saved in $backup/metadata"
        fi
        mv "$stage/metadata" metadata
        ;;
    screenshots-download)
        target=$(download_version)
        check_version "$target"
        localizations=$(asc localizations list --platform IOS --version "$target" --locale en-US --output json)
        id=$(jq -er '.data[0].id' <<< "$localizations")
        mkdir "$stage/download"
        asc screenshots download --version-localization "$id" --output-dir "$stage/download"
        mkdir -p screenshots
        rm -rf screenshots/app-store
        mv "$stage/download" screenshots/app-store
        ;;
    screenshots-validate|screenshots-upload)
        # Stage only the complete captioned sets, never raw shots or past downloads.
        . scripts/shots.sh
        for type in $types; do
            mkdir "$stage/$type"
            for name in $shots; do
                file="screenshots/$type/$name.png"
                test -s "$file" || fail "Missing $file. Run make screenshots."
                cp "$file" "$stage/$type/"
                info=$(sips -g pixelWidth -g pixelHeight -g hasAlpha -g format "$stage/$type/$name.png" |
                    awk '/pixelWidth:|pixelHeight:|hasAlpha:|format:/ {print $2}' | paste -sd ' ' -)
                [[ "$info" == "$(size "$type") no png" ]] || fail "Unexpected image format for $file ($info)"
            done
        done
        [[ "$1" == screenshots-upload ]] || exit 0
        id=$(editable_version)
        action=--confirm
        if [[ -n "${DRY_RUN:-}" ]]; then action=--dry-run; fi
        for type in $types; do
            asc screenshots upload --version-id "$id" --locale en-US --path "$stage/$type" \
                --device-type "$type" --replace "$action" --output table
        done
        ;;
    release-check)
        asc --read-only validate --version "$version" --platform IOS --check-urls --output table
        ;;
    *) fail "Unknown listing task $1" ;;
esac
