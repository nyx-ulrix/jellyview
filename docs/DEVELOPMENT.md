# Development

[DEVELOPEMENT.md](../DEVELOPEMENT.md) is Fladder's original set-up guide. This
page covers what differs here.

## Requirements

| Tool | Version |
|---|---|
| Flutter | 3.47.7, pinned in [`.fvmrc`](../.fvmrc) |
| Android SDK | compile and target SDK 36 |
| Device | arm64 Android phone or tablet, or a 64-bit Windows 10/11 PC |
| Windows builds | Visual Studio 2022 or its Build Tools, with "Desktop development with C++" and ATL; [Rust](https://rustup.rs); [7-Zip](https://www.7-zip.org) on `PATH`; nuget.org as a NuGet source; [Inno Setup 6](https://jrsoftware.org/isinfo.php) for the installer |

## Set up and run

```bash
git clone https://github.com/nyx-ulrix/jellyview.git
cd jellyview
flutter pub get
flutter run --flavor development   # Android
flutter run -d windows             # Windows
```

The development flavour uses the id `com.jellyview.app.dev`, so it installs
beside the release app.

## Code generation

Models and some providers use generated files (`*.g.dart`, `*.freezed.dart`).
After changing one, run:

```bash
dart run build_runner build
```

`GetRoute` in `get_screen.dart` is written by hand in the style of the generated
routes. Check it after regenerating.

Format with the project's line length:

```bash
dart format --line-length 120 ./lib/
```

## Tests

```bash
flutter test
```

| Area | Examples |
|---|---|
| Playback | `next_episode_at_end_test.dart`, `auto_skip_countdown_test.dart`, `show_tracks_test.dart`, `player_leave_test.dart` |
| Downloads | `media_downloads_test.dart`, `downloads_database_test.dart` |
| Get tab and dashboard | `get_tab_test.dart`, `deluge_away_test.dart`, `library_tools_test.dart` |
| Security | `security_test.dart`, `account_model_test.dart` |
| Layout | `overlap_test.dart` at several window sizes, `theme_contrast_test.dart` |

One check in `frame_grabber_test.dart` needs a real video and is skipped. No
workflow runs the tests, so run them before pushing.

## Release build

```bash
flutter build apk --release --flavor production --target-platform android-arm64
flutter build windows --release
```

### Release signing

Android release builds use `android/app/keystore.jks` with the passwords in
`android/key.properties`. Both are ignored by Git. Without the keystore the build
is signed with the debug key, and it cannot update an app signed with the release
key. The Windows installer is not signed.

### Publishing

1. Raise `version` in `pubspec.yaml`, including the number after `+`.
2. Push a tag such as `v0.0.4-beta`.
   [GitHub Actions](../.github/workflows/windows-release.yml) builds the Windows
   installer and adds it to a pre-release with that name.
3. Build the APK on the computer that holds the signing key and add it to the same
   release. The app looks for a file ending in `.apk`.

The update check ignores suffixes such as `-beta`, so raise the numeric part for
existing installs to notice a release.

## Adding a feature

- Put logic in a provider under `lib/providers` and keep screens thin.
- Prefer a new file to a large edit in an inherited one. It makes upstream merges
  easier.
- If a new setting belongs to one device only, add it to `_deviceOnly` in
  `settings_sync_provider.dart`.
