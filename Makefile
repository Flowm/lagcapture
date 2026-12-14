DESTINATION ?= platform=iOS Simulator,name=iPhone 18 Pro
XCODEBUILD = xcodebuild -project ios/LagCapture.xcodeproj -scheme LagCapture \
	-derivedDataPath build/DerivedData -destination "$(DESTINATION)" CODE_SIGNING_ALLOWED=NO
SWIFT_SOURCES := ios/LagCapture ios/LagCaptureUITests ios/scripts \
	ios/LagCaptureKit/Package.swift ios/LagCaptureKit/Sources ios/LagCaptureKit/Tests

.PHONY: build build-for-testing test test-calibration test-ios test-stimulus check format lint fixtures demos help

build: ## Build the simulator app (override DESTINATION to select a simulator)
	$(XCODEBUILD) build

build-for-testing: DESTINATION = generic/platform=iOS Simulator
build-for-testing: ## Compile the unsigned app and UI tests without booting a simulator
	$(XCODEBUILD) build-for-testing

test: ## Run the Core and Media package tests on macOS
	swift test --package-path ios/LagCaptureKit

test-calibration: ## Check independent iPhone recordings in Fixtures/real
	LAGCAPTURE_REQUIRE_CALIBRATION=1 swift test -c release --package-path ios/LagCaptureKit --filter realCalibrationRecordings

test-ios: ## Run the UI tests on the selected simulator (DESTINATION)
	$(XCODEBUILD) test

test-stimulus: ## Test the offline stimulus page
	node --test stimulus/calibration.test.mjs

check: lint test-listing test-stimulus test build-for-testing ## Run CI checks locally, including UI test compilation

format: ## Format Swift sources with the project's Xcode toolchain
	swift format -i -r $(SWIFT_SOURCES)

lint: ## Check Swift formatting without editing files
	swift format lint -s -r $(SWIFT_SOURCES)

fixtures: ## Generate synthetic recordings for the CLI
	swift run --package-path ios/LagCaptureKit -c release lagcapture-fixtures Fixtures/synthetic

# Generate into a fresh directory so a failed encode leaves the app intact.
demos: ## Regenerate the two bundled recordings
	mkdir -p build
	@set -e; dir=$$(mktemp -d build/demos.XXXXXX); \
	    swift run --package-path ios/LagCaptureKit -c release lagcapture-fixtures --demos "$$dir"; \
	    mv "$$dir"/*.mov ios/LagCapture/Resources/; rmdir "$$dir"

# App Store Connect. Keep an inherited ASC_APP_ID from selecting another app.
override ASC_APP_ID := 6846917104
export ASC_APP_ID
LISTING_TASKS := metadata-validate metadata-download metadata-upload screenshots-download screenshots-upload release-check

.PHONY: $(LISTING_TASKS) test-listing screenshots screenshots-caption

test-listing: ## Test listing downloads offline with a stub App Store Connect CLI
	bash ios/scripts/test-listing.sh

metadata-validate: ## Validate listing text locally with asc
metadata-download: ## Fetch listing text and back up local files (optional VERSION)
metadata-upload: ## Update draft text (preview with DRY_RUN=1 ASC_READ_ONLY=1)
screenshots-download: ## Download the current App Store screenshots (optional VERSION)
screenshots-upload: ## Replace both screenshot sets (preview with DRY_RUN=1 ASC_READ_ONLY=1)
release-check: ## Check App Store Connect readiness and public URLs without writing

$(LISTING_TASKS):
	ios/scripts/listing.sh $@

screenshots: ## Capture and caption store images (optional SHOTS, RESULT, DESTINATION)
	ios/scripts/screenshots.sh "$(DESTINATION)"

screenshots-caption: ## Rebuild captions from saved raw captures (optional SHOTS)
	ios/scripts/screenshots.sh --caption-only

help: ## List commands and common overrides
	@awk -F ':.*## ' '/^[a-z-]+:.*## / {printf "  %-22s %s\n", $$1, $$2}' $(MAKEFILE_LIST)
