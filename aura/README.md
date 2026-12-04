# Aura

A beautiful iOS + Android client for self-hosted [AudioBookShelf](https://github.com/advplyr/audiobookshelf)
servers, built with Flutter in the **Neural Expressive** design language (true-black
"Deep Canvas", frosted-glass surfaces, Gemini Glow gradients, organic circular shapes).

## Features (v1)

- **Audiobooks and podcasts** from one or more ABS servers, with quick server switching
- **Streaming or offline playback** with gapless multi-file books, chapter
  navigation, and lock-screen / notification media controls
- **Progress sync** with the ABS server — resume on any device; live updates over
  Socket.IO when another client listens
- **Modern ABS auth** (short-lived access token + refresh token, ABS ≥ 2.26)
- **Smart resume** — rewinds a little when you resume, scaled by how long you were
  paused (default max 15 s, configurable 0–60 s in Settings)
- **Sleep timer** — presets, end-of-chapter mode, gentle volume fade-out
- **Environmental Aura** — the Now Playing background glow is generated from each
  book's cover-art palette
- **Listening stats** — today / all-time totals, day streak, 14-day activity chart
- **Global playback speed** (0.5–3×), applied to everything you play
- **Author and genre browsing** — tap an author or a genre tag on any book's
  detail page to see all matching books in the library
- **People-aware search** — searching an author, narrator, or series name
  surfaces them as tappable chips that open their full book list (the ABS
  server only matches titles in the book results themselves)
- **Continue Listening** — a side-scrolling carousel of your three most recent
  in-progress books, right at the top of the library
- **View all** — browse the whole library with sort (title, author, recently
  added, duration) and filter (genre, or listening status: in progress /
  finished / not started)
- **Offline downloads** — keep books on the device and play them with no
  connection at all; progress you make offline syncs to the server as soon as
  it is reachable again (Settings → Downloads)
- **Android Auto** — browse Continue Listening / Recently Added and play from
  the car; resumes your latest book on connect (see [docs/car-integration.md](docs/car-integration.md))
- **CarPlay** — full Now Playing controls (art, chapter, skip, scrub); a
  browsable CarPlay app needs Apple's CarPlay entitlement, see the same doc
- **Responsive layouts** — phone and tablet, portrait and landscape (nav rail +
  two-pane player on tablets)
- **Branded launch** — Aura app icon (iOS + Android adaptive) and a native
  launch splash that hands off seamlessly into the app

### Regenerating the icon & splash

Branding art lives in `assets/branding/`:
`aura_logo_simple.png` (the simplified "A"-waveform mark) is the **app icon**;
`aura_logo.png` (the detailed coin with wordmark) and its sized-down copy
`aura_splash.png` drive the **splash**. Config is in `pubspec.yaml`. After
changing the art, regenerate with:

```sh
dart run flutter_launcher_icons
dart run flutter_native_splash:create
```

## Requirements

- Flutter ≥ 3.44 (installed at `~/development/flutter` on this machine)
- Android: Android SDK 36 (`~/Library/Android/sdk`), any device/emulator API 26+
- iOS: Xcode 26 (see *iOS setup* below)
- An AudioBookShelf server v2.26+ (older servers work via the legacy token)

## Running in development

```bash
cd aura
flutter pub get
flutter run            # pick a device, or -d <device-id>
```

### Mock server

`tool/mock_abs_server.py` is a dependency-free mock ABS server used to exercise every
screen without a real library:

```bash
python3 tool/mock_abs_server.py        # serves on 0.0.0.0:13378
```

Log in from the app with any username/password:

- Android emulator: `http://10.0.2.2:13378`
- iOS simulator: `http://127.0.0.1:13378`

It serves five mock books (generated covers, a 2-minute three-chapter tone WAV), one
podcast, progress sync, and listening stats.

## Tests

```bash
flutter test
```

Unit tests cover the API client (auth headers, refresh single-flight/backoff,
parsing), the multi-server registry, download manifests, the offline progress
queue, the car browse tree, smart-resume tiers, the sleep-timer state machine,
the multi-file timeline / chapter math, and formatters.

Offline downloads have their own end-to-end test that takes the server down
mid-run — see [docs/offline-downloads.md](docs/offline-downloads.md).

### End-to-end smoke test

With the mock server running, an integration test drives the real app on a
device or simulator through login → library → item detail → playback:

```bash
python3 tool/mock_abs_server.py &
flutter test integration_test/e2e_smoke_test.dart -d <device-id> \
  --dart-define=ABS_URL=http://127.0.0.1:13378   # iOS simulator
# Android emulator: --dart-define=ABS_URL=http://10.0.2.2:13378
```

Uninstall the app first for a deterministic run — a restored session skips the
login screen.

## Building for sideload

### Android

```bash
flutter build apk --release
# → build/app/outputs/flutter-apk/app-release.apk
adb install build/app/outputs/flutter-apk/app-release.apk
```

(The release build uses the debug keystore by default — fine for sideloading; create a
proper keystore before any store release.)

### iOS

One-time setup (requires admin password):

1. Install **Xcode** from the Mac App Store.
2. ```bash
   sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
   sudo xcodebuild -license accept
   sudo xcodebuild -runFirstLaunch
   xcodebuild -downloadPlatform iOS        # simulator runtime
   sudo gem install cocoapods              # or: brew install cocoapods
   ```
3. Open `ios/Runner.xcworkspace` in Xcode, select your personal team under
   *Signing & Capabilities*, plug in your iPhone, and Run. (Free personal teams must
   re-sign every 7 days; a paid developer account lifts that.)

## Architecture

```
lib/
├── core/          # Neural Expressive design system: theme tokens, glass/glow
│                  # widgets, responsive breakpoints
├── api/           # AbsApi (dio + token refresh), Socket.IO client, JSON models
├── data/          # Persistence: server registry (multi-server), settings,
│                  # progress map, Riverpod wiring
├── player/        # AuraAudioHandler (audio_service + just_audio), global
│                  # timeline math, sleep timer, smart resume
└── features/      # Screens: onboarding, shell, library, item detail, player,
                   # search, stats, settings
```

State management is Riverpod 3; navigation is go_router with auth-driven redirects.
Playback runs in an `audio_service` background session so lock-screen controls and
backgrounded playback work on both platforms.

## Design

The design system is specified in `../stitch_neural_audio_vault/neural_expressive/DESIGN.md`
(colors, typography, shapes, motion) with screen mockups in the sibling folders. Core
rules: never pure white text (Silver-White `#E2E8F0`), no sharp corners, no drop
shadows on black (glow + glass borders instead), Inter only.
