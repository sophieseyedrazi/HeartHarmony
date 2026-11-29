# HeartHarmony

HeartHarmony records sessions from a Bluetooth heart rate monitor, stores them locally in SQLite, and calculates heart rate variability metrics.

## Build and test

1. Open `HeartHarmony.xcodeproj` in Xcode. The project was created with Xcode 16.4.
2. Select the **HeartHarmony** scheme and an iPhone simulator running iOS 18.5 or later.
3. Choose **Product → Build** (⌘B) to compile the app or **Product → Test** (⌘U) to run the unit and UI tests.
4. To record a live session, run the app on a compatible physical device, grant Bluetooth access, and connect a heart rate monitor.

## Project layout

- `src/HeartHarmony/` contains the Swift app, asset catalog, and entitlements.
- `tests/HeartHarmonyTests/` contains the unit tests.
- `tests/HeartHarmonyUITests/` contains the UI tests.
- `configs/HeartHarmonyInfo.plist` contains the app's bundle configuration.
