DESTINATION ?= platform=iOS Simulator,name=iPhone 18 Pro
XCODEBUILD = xcodebuild -project ios/LagCapture.xcodeproj -scheme LagCapture \
	-derivedDataPath build/DerivedData -destination "$(DESTINATION)" CODE_SIGNING_ALLOWED=NO

.PHONY: build test test-ios fixtures

build:
	$(XCODEBUILD) build

test:
	swift test --package-path ios/LagCaptureKit

test-ios:
	$(XCODEBUILD) test

fixtures:
	swift run --package-path ios/LagCaptureKit -c release lagcapture-fixtures Fixtures/synthetic
