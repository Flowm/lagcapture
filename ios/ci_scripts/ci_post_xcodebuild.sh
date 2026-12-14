#!/bin/sh
set -eu

# Xcode Cloud also runs this hook after tests and failed builds.
if [ "$CI_XCODEBUILD_ACTION" != archive ] || [ "$CI_XCODEBUILD_EXIT_CODE" != 0 ]; then
    exit 0
fi

# Check the processed app plist, where TestFlight reads the declaration.
app=$(plutil -extract ApplicationProperties.ApplicationPath raw "$CI_ARCHIVE_PATH/Info.plist")
plist="$CI_ARCHIVE_PATH/Products/$app/Info.plist"
if [ "$(plutil -extract ITSAppUsesNonExemptEncryption raw -expect bool "$plist")" != false ]; then
    echo "error: Expected ITSAppUsesNonExemptEncryption to be Boolean false in $plist. Review export compliance in Config/App.xcconfig." >&2
    exit 1
fi
