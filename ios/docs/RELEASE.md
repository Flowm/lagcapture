# Releasing LagCapture

[LagCapture](https://appstoreconnect.apple.com/apps/6846917104) · `org.frcy.app.lagcapture` · iPhone · en-US

Run these commands in `ios/` with Xcode 27.2, [jq](https://jqlang.org/) and
[asc](https://github.com/rudrankriyam/App-Store-Connect-CLI) (tested with 5.14.3).
Use `asc auth login` or select a profile with `ASC_PROFILE`. Keep credentials outside Git.

## First internal TestFlight build

1. Match `MARKETING_VERSION` in [App.xcconfig](../Config/App.xcconfig) to
   the App Store draft. For manual uploads, choose an unused build number.
2. Run `make fixtures`, `make check` and `make test-ios`. Complete the
   [iPhone checks](TESTING.md#iphone-checks) and [calibration](TESTING.md#accuracy-checks).
3. Confirm membership of the **All** internal group before merging to `main`.
   The **Default** Xcode Cloud workflow archives changes to `main` for
   distribution. **All** has access to every build.
4. Check TestFlight processing and export compliance. Repeat the device checks
   on the signed build and verify saved runs reopen after a beta update.

### What to test

> Try the tutorial and analyze the demo. Check that the median is about
> 30 ms and inspect one press in Frame review. Film a button and screen
> together, try Auto-detect and export a CSV. Report the iPhone model,
> frame rate, lighting and press number.
> Check for private details before sharing a video.

## Listing text

Edit [app info](../metadata/app-info/en-US.json) and
[version text](../metadata/ios/1.0/en-US.json). For a new release, copy
the version folder and update `MARKETING_VERSION`. Omitted fields stay unchanged.

```sh
make metadata-upload DRY_RUN=1 ASC_READ_ONLY=1
```

Both downloads prefer the newest active draft, including one in review,
then the live version. Validation, uploads and release checks default to
`MARKETING_VERSION`. Set `VERSION=1.0` to select a specific release.

- `make metadata-download` refreshes app info and the selected version.
- `make screenshots-download` saves Apple’s copies by display size under
  `screenshots/app-store/ios/<version>/`.

Empty downloads leave local files intact. Replacements keep a backup in
`build/previous-metadata.*/` or `build/previous-app-store.*/`. Both survive
`make clean`. The offline script tests run with `make check`.

## Screenshots

The [capture test](../LagCaptureUITests/StoreScreenshots.swift) uses a temporary
iPhone 18 Pro on iOS 27.2. The script deletes that simulator after the run,
including on failure. Captioning and recovery need no simulator.

```sh
make screenshots
make listing-check
make screenshots-upload DRY_RUN=1 ASC_READ_ONLY=1
```

- Limit capture or captioning with `SHOTS="1Frame 4Regions"`.
- The comparison screenshot pairs the Game Mode demo with the slower
  Standard recording. Only UI tests can import Standard. Release builds
  exclude that movie.
- Edit [headlines and crops](../scripts/caption.swift), then run
  `make screenshots-caption` to reuse `screenshots/raw/`. Recover captures
  with `make screenshots RESULT=build/capture.xcresult`.
- After changing [demo timing or artwork](../LagCaptureKit/Sources/GenerateFixtures/DemoMovies.swift),
  run `make demos`, `make test-kit` and `make screenshots` in order.

`make listing-check` validates the local listing text and both screenshot sets
offline. Each upload also validates its own files before contacting the Store.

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
  Tap the life preserver in the upper left of **Runs** to open
  [Support](../LagCapture/Support/SupportView.swift). Check that **Report an
  issue** opens the issue list and **View project on GitHub** opens the
  repository without requiring private access.
- Keep the [privacy policy](../../PRIVACY.md) consistent with
  [in-app privacy](../LagCapture/Support/PrivacyView.swift) and the App
  Privacy answers. Update all three when data handling changes.
  Keep `PrivacyPolicyURL` in [Info.plist](../Config/Info.plist) in sync with
  app info. Rebuild and retest after a URL change. Check the URL signed out
  and open **Runs → Support → Privacy**.
- Verify the [privacy manifest](../LagCapture/PrivacyInfo.xcprivacy) and
  [encryption declaration](https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption)
  if dependencies change. Publish App Privacy answers. Complete category,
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

> No account, external hardware or permissions are needed for the demo.
> Tap the life preserver in Runs and choose Tutorial → Screen flash →
> Open demo → Analyze. Tap Frame review to inspect individual presses.
> To try Compare, analyze the demo again, return to
> Runs, tap Select, choose both runs and tap Compare.
> Live capture uses the camera. Photos imports require access to the selected
> video. All analysis runs on the iPhone.
