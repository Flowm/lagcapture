# Task comments list the overrides shown by make help after a | separator.

## DEVICE       Simulator name (default iPhone 18 Pro)
## RUNTIME      Start of the runtime name (default iOS 27.2)
## UDID         Select a simulator directly instead of DEVICE and RUNTIME
## DESTINATION  Full xcodebuild destination for builds or UI tests
## SHOTS        Screenshots to capture or caption, e.g. "1Frame 4Regions"
## RESULT       Reuse an existing .xcresult instead of running the capture test
## DRY_RUN      Set to 1 to preview uploads without writing
## VERSION      Listing version (downloads prefer a draft, other tasks use MARKETING_VERSION)
## ASC_*        asc settings, e.g. ASC_PROFILE or ASC_READ_ONLY=1

DEVICE ?= iPhone 18 Pro
RUNTIME ?= iOS 27.2
UDID = $(or $(shell scripts/simulator-udid.sh "$(DEVICE)" "$(RUNTIME)"),$(error No available simulator named "$(DEVICE)" $(RUNTIME)))
DESTINATION ?= id=$(UDID)
DERIVED_DATA = build/DerivedData
APP = $(DERIVED_DATA)/Build/Products/Debug-iphonesimulator/LagCapture.app
XCODEBUILD = xcodebuild -project LagCapture.xcodeproj -scheme LagCapture \
	-derivedDataPath $(DERIVED_DATA) -destination "$(DESTINATION)" CODE_SIGNING_ALLOWED=NO
SOURCES = LagCapture LagCaptureUITests scripts LagCaptureKit/Package.swift LagCaptureKit/Sources LagCaptureKit/Tests
# Debug builds make the video tests too slow for CI. The tests use @testable imports.
KIT_TEST = swift test -c release -Xswiftc -enable-testing --package-path LagCaptureKit $(KIT_PARALLEL)

# An inherited or command-line ASC_APP_ID must never select another app.
override ASC_APP_ID := 6846917104
export ASC_APP_ID
LISTING_TASKS := metadata-download metadata-upload screenshots-download screenshots-upload release-check

.DEFAULT_GOAL := help
.PHONY: help build run logs format lint clean check test test-kit test-ios
.PHONY: screenshots screenshots-caption listing-check $(LISTING_TASKS)
.PHONY: fixtures demos test-calibration

#@ Development
help: ## List the tasks and the variables they take
	@echo "Usage: make <task> [VARIABLE=value ...]"
	@awk -F ':.*## | \\| ' '/^#@ / {printf "\n%s\n", substr($$0, 4)} /^[a-z -]+:.*## / { line = sprintf("  %-21s %-44s %s", $$1, $$2, $$3); sub(/ +$$/, "", line); print line }' $(MAKEFILE_LIST)
	@echo
	@echo Variables:
	@awk '/^## / { name = $$2; $$1 = $$2 = ""; sub(/^ +/, ""); printf "  %-21s %s\n", name, $$0 }' $(MAKEFILE_LIST)

build: ## Build the app for the simulator | DEVICE RUNTIME UDID
	$(XCODEBUILD) build

run: build ## Build and launch the app on the simulator | DEVICE RUNTIME UDID
	xcrun simctl boot $(UDID) 2>/dev/null || true
	xcrun simctl install $(UDID) $(APP)
	xcrun simctl launch --terminate-running-process $(UDID) org.frcy.app.lagcapture

logs: ## Stream the app's simulator log | DEVICE RUNTIME UDID
	xcrun simctl spawn $(UDID) log stream --level debug --style compact --predicate 'process == "LagCapture"'

format: ## Format the Swift sources
	swift format -i -r $(SOURCES)

lint: ## Check Swift formatting as CI does
	swift format lint -r -s $(SOURCES)

clean: ## Clear caches, keeping screenshots and backups
	rm -rf build/DerivedData LagCaptureKit/.build

check: override DESTINATION = generic/platform=iOS Simulator
# Parallel video tests stall on the virtualized CI runner. Serial runs finish.
check: override KIT_PARALLEL = --no-parallel
check: lint test-kit ## Run CI checks without booting a simulator
	bash scripts/test-listing.sh
	node --test ../stimulus/calibration.test.mjs
	$(XCODEBUILD) build-for-testing

#@ Testing
test: test-kit ## Run package tests, then UI tests | DEVICE RUNTIME UDID
test-ios: ## Run only the UI tests | DEVICE RUNTIME UDID
test test-ios:
	$(XCODEBUILD) test

test-kit: ## Run the package tests on macOS
	$(KIT_TEST)

#@ App Store
screenshots: ## Capture and caption App Store screenshots | SHOTS RESULT RUNTIME
	scripts/screenshots.sh "$(RUNTIME)"

screenshots-caption: ## Rebuild captions from saved raw captures | SHOTS
	scripts/screenshots.sh --caption-only

listing-check: ## Check listing text and screenshots offline | VERSION
	scripts/listing.sh metadata-validate
	scripts/listing.sh screenshots-validate

metadata-download: ## Back up and refresh the local listing text | VERSION
metadata-upload: ## Update draft text from metadata/ | DRY_RUN VERSION
screenshots-download: ## Download a version's screenshots | VERSION
screenshots-upload: ## Replace both App Store screenshot sets | DRY_RUN VERSION
release-check: ## Check Store readiness and URLs read-only | VERSION
$(LISTING_TASKS):
	scripts/listing.sh $@

#@ LagCapture
fixtures: ## Generate synthetic recordings for the CLI
	swift run --package-path LagCaptureKit -c release lagcapture-fixtures ../Fixtures/synthetic

# Generate into a fresh directory so a failed encode leaves the app intact.
demos: ## Regenerate the two bundled recordings
	mkdir -p build
	@set -e; dir=$$(mktemp -d build/demos.XXXXXX); \
	    swift run --package-path LagCaptureKit -c release lagcapture-fixtures --demos "$$dir"; \
	    mv "$$dir"/*.mov LagCapture/Resources/; rmdir "$$dir"

test-calibration: ## Check iPhone recordings in ../Fixtures/real
	LAGCAPTURE_REQUIRE_CALIBRATION=1 $(KIT_TEST) --filter realCalibrationRecordings
