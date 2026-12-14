DESTINATION ?= platform=iOS Simulator,name=iPhone 18 Pro
XCODEBUILD = xcodebuild -project ios/LagCapture.xcodeproj -scheme LagCapture \
	-derivedDataPath build/DerivedData -destination "$(DESTINATION)" CODE_SIGNING_ALLOWED=NO

.PHONY: build test test-calibration test-ios fixtures demos

build:
	$(XCODEBUILD) build

test:
	swift test --package-path ios/LagCaptureKit

test-calibration:
	LAGCAPTURE_REQUIRE_CALIBRATION=1 swift test -c release --package-path ios/LagCaptureKit --filter realCalibrationRecordings

test-ios:
	$(XCODEBUILD) test

fixtures:
	swift run --package-path ios/LagCaptureKit -c release lagcapture-fixtures Fixtures/synthetic

# Generate into a fresh directory so a failed encode leaves the app intact.
demos:
	mkdir -p build
	@set -e; dir=$$(mktemp -d build/demos.XXXXXX); \
	    swift run --package-path ios/LagCaptureKit -c release lagcapture-fixtures --demos "$$dir"; \
	    mv "$$dir"/*.mov ios/LagCapture/Resources/; rmdir "$$dir"

# App Store Connect. Keep an inherited ASC_APP_ID from selecting another app.
override ASC_APP_ID := 6846917104
export ASC_APP_ID
LISTING_TASKS := metadata-validate metadata-download metadata-upload screenshots-download screenshots-upload release-check

.PHONY: $(LISTING_TASKS) test-listing screenshots screenshots-caption

$(LISTING_TASKS):
	ios/scripts/listing.sh $@

test-listing:
	bash ios/scripts/test-listing.sh

screenshots:
	ios/scripts/screenshots.sh "$(DESTINATION)"

screenshots-caption:
	ios/scripts/screenshots.sh --caption-only
