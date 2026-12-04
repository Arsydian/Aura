# Aura in the car — Android Auto & CarPlay

## Status

| | Playback controls (Now Playing) | Browse the library from the car |
|---|---|---|
| **Android Auto** | ✅ shipped | ✅ shipped |
| **CarPlay** | ✅ works today (no entitlement needed) | ⛔ blocked on an Apple entitlement |

---

## Android Auto

### What the driver sees

```
Aura
 ├── Continue Listening   → up to 24 in-progress books ("62% listened")
 └── Recently Added       → up to 24 newest books
```

Two taps to audio, which is what Android Auto's driver-distraction rules
expect. On connect, Android Auto also asks for the `recent` root and gets the
single most-recent in-progress book, so "resume" works with no tapping. Voice
("play *title* on Aura") is handled by `playFromSearch`.

### How it's wired

| Piece | Where |
|---|---|
| Declares Aura a media app | `android/app/src/main/res/xml/automotive_app_desc.xml` + the `com.google.android.gms.car.application` meta-data in `AndroidManifest.xml` |
| Serves the tree | `lib/player/car_browse.dart` (`CarBrowse.children`) |
| Handler hooks | `getChildren` / `playFromMediaId` / `playFromSearch` in `lib/player/aura_audio_handler.dart` |
| Hook wiring | `lib/main.dart` — a shared `ProviderContainer`, set up **before** `runApp` |
| Grid/list layout hints | `carBrowsableRootExtras`, passed as `androidBrowsableRootExtras` |

The wiring lives in `main()` rather than in the player because a car can bind
the `MediaBrowserService` with **no UI running** (headless start). In that
case a cold `ProviderContainer` restores the saved session from secure
storage, loads libraries and shelves, and answers the browse request — the
path covered by `integration_test/car_browse_test.dart`.

Cover art uses `AbsApi.coverUrlForCar()`, which puts the access token in the
query string: the car fetches artwork itself and cannot send an
`Authorization` header. ABS accepts this (`ExtractJwt.fromUrlQueryParameter`).

### ⚠️ Sideloaded builds are hidden by default

Android Auto only lists media apps **installed from the Play Store**. A
sideloaded APK (`installerPackageName=com.google.android.packageinstaller`)
does not appear in the car's app list at all — no error, just absent. This is
Android Auto policy, not an app bug.

To use a sideloaded build, enable it once per phone:

1. Open Android Auto settings — on a Pixel:
   `adb shell am start -n com.google.android.projection.gearhead/.companion.settings.DefaultSettingsActivity`
   (or Settings → Connected devices → Connection preferences → Android Auto)
2. Scroll to the bottom and tap **Version** 10× → accept *Allow development
   settings?*
3. Overflow menu (⋮) → **Developer settings** → scroll → tick **Unknown
   sources**
4. Reconnect to the car.

Publishing to Play — even the internal test track — removes the need for this
on every device.

### Testing without a car

The Desktop Head Unit (DHU) renders the real Android Auto UI on the desktop:

```bash
sdkmanager "extras;google;auto"
# On the phone: Android Auto → Settings → tap "Version" 10× → Developer
# settings → "Start head unit server", then:
adb forward tcp:5277 tcp:5277
~/Library/Android/sdk/extras/google/auto/desktop-head-unit
```

DHU is not currently installed on this machine, so the browse tree has been
verified through the cold-container integration test and the manifest
declaration through `aapt2 dump`; the final "it appears in my car" check is
best done in the actual vehicle.

---

## CarPlay

### What already works — no entitlement, nothing to install

Aura appears on CarPlay's **Now Playing** screen with cover art, title,
author, chapter, play/pause, ±skip and scrubbing. This is not accidental:
`audio_service`'s iOS plugin publishes `MPNowPlayingInfoCenter` (including
artwork and elapsed time) and registers `MPRemoteCommandCenter` handlers, and
Aura sets the skip intervals to match the app (30 s forward / 10 s back).

For an audiobook app this covers the large majority of in-car use: start a
book on the phone, and the car's built-in Now Playing screen drives it.

### What's blocked — the browsable Aura icon

A CarPlay app with its own icon and library browsing (`CPListTemplate`)
requires the **CarPlay audio entitlement** from Apple. Apple's own words:

> "Request CarPlay app entitlement to let us know if your app has the
> potential to be supported by CarPlay." — <https://developer.apple.com/carplay/>

That entitlement is:

1. requested through Apple's CarPlay contact form (not self-serve), and
2. attached to a **paid** Apple Developer Program team's provisioning
   profile — a free personal team (what this project signs with today) cannot
   carry it, so the code cannot be signed, run, or even tested in the CarPlay
   simulator without it.

Because of that, no CarPlay template code is committed: it would be
unbuildable, untestable, and would rot. The work is small and well-defined
once the entitlement lands.

### When the entitlement is granted

1. Add `com.apple.developer.carplay-audio` to `Runner.entitlements` and
   regenerate the provisioning profile.
2. Add a `UIApplicationSceneManifest` to `ios/Runner/Info.plist` declaring a
   `CPTemplateApplicationSceneSessionRoleAudio` scene.
   *Verify the normal app still launches after this* — a Flutter app's main
   window is not scene-based, and a malformed manifest can break startup.
3. Add a `CPTemplateApplicationSceneDelegate` in Swift that builds a
   `CPListTemplate` mirroring the Android Auto tree (Continue Listening /
   Recently Added), and calls into Dart over a `MethodChannel` — the Dart
   side already has everything it needs in `CarBrowse` and
   `AuraAudioHandler.playFromMediaId`.
4. Test in Xcode's CarPlay Simulator (I/O → External Displays → CarPlay).
