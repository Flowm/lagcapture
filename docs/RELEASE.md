# Releasing LagCapture

The [App Store Connect record](https://appstoreconnect.apple.com/apps/6846917104)
uses `org.frcy.app.lagcapture`, iPhone only, with US English as the primary language.
Run the commands below from the repository root with Xcode 27.2,
[jq](https://jqlang.org/) and [asc](https://github.com/rudrankriyam/App-Store-Connect-CLI)
(tested with 5.14.3). Sign in with `asc auth login` for remote operations.
Use `ASC_PROFILE` to choose a profile. Keep credentials outside the repository.

## First internal TestFlight build

1. Check `MARKETING_VERSION` in [App.xcconfig](../ios/Config/App.xcconfig)
   against the App Store draft. For 1.0, use [the 1.0 text](../ios/metadata/ios/1.0/en-US.json).
   Xcode Cloud manages its own build numbers. For manual uploads choose an
   unused build number.
2. Run `make fixtures`, `make test`, `make test-ios`, and
   `node --test stimulus/calibration.test.mjs`. For hardware validation, run
   [the iPhone checks](TESTING.md#iphone-checks) and
   [calibration tests](../Fixtures/real/README.md).
3. Review the changes before merging to `main`. The **Default** Xcode Cloud
   workflow archives the shared **LagCapture** scheme for App Store distribution
   on changes to `main`. The internal TestFlight group **All** has access to
   all builds. Confirm its membership before triggering a build.
4. In TestFlight, check processing and export compliance for the new version.
   Install the signed build on an iPhone, repeat the device checks and confirm
   saved runs reopen after updating from the previous beta.

### What to test

> Try Start tutorial, open Game Mode and tap Analyze. Then try
> Import Video → Standard → Analyze.
> Compare the two demos and look for medians around 60 and 30 ms. Step
> through a press in Frame review. Next, film a button and its
> screen response together. Try Auto-detect, then record several presses.
> Compare two runs and export a CSV. If a press looks wrong, include your
> iPhone model, frame rate, lighting and the press number in your feedback.
> Check the video for private details before sharing it.

## Listing text

Edit the [app name, subtitle and privacy URL](../ios/metadata/app-info/en-US.json)
and the [description, keywords and support URL](../ios/metadata/ios/1.0/en-US.json).
For a new version, copy the version folder and update `MARKETING_VERSION`.
An omitted field stays unchanged on App Store Connect.

```sh
make metadata-validate
make metadata-upload DRY_RUN=1 ASC_READ_ONLY=1
```

Validation works offline. The dry run compares the local text with the
editable iOS version. To bring remote edits back into Git, run
`make metadata-download` and inspect the diff. This replaces the local
metadata tree and backs it up under `build/`. A draft without version text
leaves the local tree intact. Both download commands accept `VERSION=1.0`
and otherwise prefer the newest active draft, including drafts waiting
for review, then the live version.

## Screenshots

Install the iPhone 18 Pro simulator for iOS 27.2. Use default text size,
English and portrait orientation. The capture test uses a disposable library
and never erases a simulator or opens Photos.

```sh
make screenshots
make screenshots SHOTS="1Frame 4Regions"
make screenshots-upload DRY_RUN=1 ASC_READ_ONLY=1
```

To change the headlines or crop, edit [caption.swift](../ios/scripts/caption.swift)
and run `make screenshots-caption` to reuse the saved originals. To recover
captures from an Xcode test result, run `make screenshots RESULT=build/capture.xcresult`.
Both commands skip the simulator and accept `SHOTS` for individual pictures.

The [UI test](../ios/LagCaptureUITests/StoreScreenshots.swift) imports the
bundled Standard and Game Mode demos through **Import Video**. Each movie
shows twelve simulated key presses at 240 fps. The app analyzes the clips
and saves the runs exactly as it does for a user. The examples make no
performance claim about a real monitor.

Only regenerate the two checked-in movies when changing the
[illustration or timing](../ios/LagCaptureKit/Sources/GenerateFixtures/DemoMovies.swift).
Run `make demos`, then `make test` to check the measurements with both
preset regions and Auto-detect. Refresh the screenshots after changing a demo.

| File | Check before uploading |
| --- | --- |
| 1Frame | The key is moving and the zoomed chart shows both signal edges. |
| 2Results | The demo has a median, P95 and jitter. |
| 3Compare | Standard is the baseline and both distributions are visible. |
| 4Regions | The boxes cover the moving key and the target on the monitor. |

Inspect the originals in `ios/screenshots/raw/`. The [caption script](../ios/scripts/caption.swift)
removes the status bar and fits the same capture onto two opaque sRGB canvases.
The [display sizes](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)
are 1206 × 2622 in `IPHONE_61/` and 1320 × 2868 in `IPHONE_67/`. Only
the four named files per size are staged. Generated images stay out of Git.
Use `make screenshots-download` to refresh `ios/screenshots/app-store/`
with Apple's copies. Recheck the device requirements before later releases,
especially iPhone Duo for submissions from April 2027.

## Before submitting 1.0

- The draft uses the GitHub repository for support, as Satvis does. While
  the repository is private, use a public support page before uploading.
  Live metadata uploads check GitHub access signed out. Test
  [in-app support](../ios/LagCapture/SupportView.swift) from **Runs → ?**.
- Replace the temporary [Satvis privacy page](https://satvis.space/data/privacy)
  or add LagCapture coverage.
- Cover local processing, Photos originals, backups, deletion and sharing
  as described in [Privacy](../ios/LagCapture/PrivacyView.swift). Keep
  `PrivacyPolicyURL` in [Info.plist](../ios/Config/Info.plist) in sync with
  the app-info JSON. If the URL changes after testing, rebuild and retest
  before selecting the release build. Check both URLs signed out and open
  **Runs → Privacy**.
- Review the [privacy manifest](../ios/LagCapture/PrivacyInfo.xcprivacy)
  and encryption declaration against the shipping code. Publish the App
  Privacy answers in App Store Connect.
- Complete the category, content rights, age rating, pricing, territories,
  copyright and review contact. Choose the tested 1.0 build and release timing.
- Review both dry runs. Run the following only when ready to apply the
  changes. Screenshot upload **replaces** the two en-US sets. Check both sets
  after processing, particularly if one upload fails.

```sh
make metadata-upload
make screenshots-upload
make release-check
```

The check reads the remote listing and exits nonzero for blockers. These
commands do not submit the app for review. Submit from App Store Connect
after resolving any remaining issues.

### App Review notes

> No account, external hardware or permissions are needed for the demo.
> Choose Import Video → Standard → Analyze. Repeat with Game Mode.
> In Runs, select both examples and tap Compare. The simulated medians
> are about 60 ms and 30 ms. Open either run and choose Frame review
> to inspect the key movement and display response. New Live Run
> requests camera access. Importing an original from Photos requires access
> to the selected video. The app analyzes recordings on the device.
