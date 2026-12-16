# Build 8 screenshot capture

The capture host and fixture here are injected into an isolated copy of the Xcode project for review captures. `PreviewData` fills only the in-memory SwiftData container; it does not connect to Microsoft To Do or modify account data. Keep the fixture out of the shipping app target.

## Capture flow

1. Copy the project to a temporary directory and add `StoreShotCaptureHost.swift` to the app target. In the temporary app root, switch the root view to `StoreShotCaptureHost` only when launched with `--store-shot-capture`; leave the production launch path unchanged.
2. Replace the temporary copy's `Services/PreviewData.swift` with the fixture in this folder. The host selects locales and screens, and writes 9 raw PNGs to `Documents/FQShots-765`.
3. Build the temporary app against the chosen simulator using an isolated DerivedData directory and `CURRENT_PROJECT_VERSION=8 CODE_SIGNING_ALLOWED=NO`. Install and launch the temporary bundle with `--store-shot-capture` once. Wait for the nine files, then copy them to `build/101/captures/raw-765/`.
4. From the repository root, render and assemble the App Store exports:

```sh
swift docs/app-store/1.0.1/render.swift build/101/captures/raw-765
swift docs/app-store/1.0.1/overview.swift build/101/Store/iPhone
```

The capture output is 1608×3496 pixels. Store exports are 1320×2868 pixels. `overview.swift` creates a contact sheet for review.

## Fixture contents

Three locales (`zh-Hans`, `en-US`, `fr-FR`) use the same six quadrant tasks and four daytime schedule blocks. The schedule begins at 07:30. English and French task names are shortened to fit the board. The samples are fictional and are used only by the isolated in-memory capture harness.
