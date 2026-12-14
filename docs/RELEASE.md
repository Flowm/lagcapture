# Releasing LagCapture

[LagCapture](https://appstoreconnect.apple.com/apps/6846917104) · `org.frcy.app.lagcapture` · iPhone · en-US

Run from the repository root with Xcode 27.2, [jq](https://jqlang.org/) and
[asc](https://github.com/rudrankriyam/App-Store-Connect-CLI) (tested with 5.14.3).
Use `asc auth login` or select a profile with `ASC_PROFILE`. Keep credentials outside Git.

## First internal TestFlight build

1. Match `MARKETING_VERSION` in [App.xcconfig](../ios/Config/App.xcconfig) to
   the App Store draft. For manual uploads, choose an unused build number.
2. Run `make fixtures`, `make test`, `make test-ios` and
   `node --test stimulus/calibration.test.mjs`. Complete the
   [iPhone checks](TESTING.md#iphone-checks) and [calibration](TESTING.md#accuracy-checks).
3. Confirm membership of the **All** internal group before merging to `main`.
   The **Default** Xcode Cloud workflow archives changes to `main` for
   distribution. **All** has access to every build.
4. Check TestFlight processing and export compliance. Repeat the device checks
   on the signed build and verify saved runs reopen after a beta update.

The [Xcode Cloud archive check](../ios/ci_scripts/ci_post_xcodebuild.sh)
verifies that `ITSAppUsesNonExemptEncryption` is Boolean `false` in the built
app. Reassess [the declaration](https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption)
if the app or a dependency adds encryption.

### What to test

> Try the tutorial, analyze Game Mode, then import and analyze Standard.
> Compare their medians (about 30 and 60 ms respectively). Inspect one press
> in Frame review. Film a button and screen together, try Auto-detect and
> export a CSV. Report the iPhone model, frame rate, lighting and press number.
> Check for private details before sharing a video.

## Listing text

Edit [app info](../ios/metadata/app-info/en-US.json) and
[version text](../ios/metadata/ios/1.0/en-US.json). For a new release, copy
the version folder and update `MARKETING_VERSION`. Omitted fields stay unchanged.

```sh
make metadata-validate
make metadata-upload DRY_RUN=1 ASC_READ_ONLY=1
```

Validate offline, then preview remote changes. `make metadata-download`
backs up local files under `build/` and refreshes app info and the selected
version. Other versions stay intact. A draft without version text leaves
all local files unchanged. Both downloads prefer the newest active draft,
including one in review, then the live version. Override with `VERSION=1.0`.
Run `make test-listing` to test downloads offline.

## Screenshots

The [capture test](../ios/LagCaptureUITests/StoreScreenshots.swift) uses an isolated library.
Use the iPhone 18 Pro simulator on iOS 27.2 in portrait, with English and default text size.

```sh
make screenshots
make screenshots-upload DRY_RUN=1 ASC_READ_ONLY=1
```

- Limit capture or captioning with `SHOTS="1Frame 4Regions"`.
- Edit [headlines and crops](../ios/scripts/caption.swift), then run
  `make screenshots-caption` to reuse `ios/screenshots/raw/`. Recover captures
  with `make screenshots RESULT=build/capture.xcresult`.
- After changing [demo timing or artwork](../ios/LagCaptureKit/Sources/GenerateFixtures/DemoMovies.swift),
  run `make demos`, `make test` and `make screenshots` in order.
- Use `make screenshots-download` to refresh `ios/screenshots/app-store/`.

Check both [display sizes](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)
(1206 × 2622 and 1320 × 2868). Keep generated images out of Git.

| File | Check before uploading |
| --- | --- |
| 1Frame | Moving key and both signal edges visible |
| 2Results | Median, P95 and jitter visible |
| 3Compare | Standard first and both distributions visible |
| 4Regions | Boxes on the moving key and monitor target |

## Before submitting 1.0

- Confirm the support and marketing links open on GitHub while signed out.
  Test [Support](../ios/LagCapture/SupportView.swift) from **Runs → ?**.
- Replace the [temporary privacy page](https://satvis.space/data/privacy) or add
  LagCapture coverage matching [in-app privacy](../ios/LagCapture/PrivacyView.swift).
  Keep `PrivacyPolicyURL` in [Info.plist](../ios/Config/Info.plist) in sync with
  app info. Rebuild and retest after a URL change. Check both URLs signed out
  and open **Runs → Privacy**.
- Verify the [privacy manifest](../ios/LagCapture/PrivacyInfo.xcprivacy) and
  encryption declaration. Publish App Privacy answers. Complete category,
  rights, age rating, pricing, territories, copyright and review contact.
- Select the tested build and release timing. Review both dry runs before
  applying changes. **Screenshot upload replaces both en-US sets.**

```sh
make metadata-upload
make screenshots-upload
make release-check
```

Inspect both sets after processing. Resolve blockers from the read-only
release check, then submit manually in App Store Connect.

### App Review notes

> No account, external hardware or permissions are needed for the demos.
> Choose Import Video → Standard → Analyze. Return to Runs and repeat with
> Game Mode. Return to Runs, tap Select, choose Standard first and Game Mode
> second, then tap Compare. To inspect individual presses, go back to Runs,
> open either run and tap Frame review.
> Live capture uses the camera. Photos imports require access to the selected
> video. All analysis runs on the iPhone.
