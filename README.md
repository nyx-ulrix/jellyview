# JellyView (beta)

> **Heads up: this app is fully vibe coded.** It was built by prompting [Claude](https://claude.com/claude-code), not hand-written.
> It works on my devices, but expect rough edges. Use at your own risk.

JellyView is an Android and Windows player for [Jellyfin](https://jellyfin.org), forked from [Fladder](https://github.com/DonutWare/Fladder).

## What's different from Fladder

- **Neon risograph look:** pink and green ink on near-black (a light theme too), hero banner (Liked, Next up or Continue watching), 16:9 thumbnails.
- **Player gestures:** each one can be turned on or off.
  - Edge swipes change brightness and volume.
  - Hold for 2x speed.
  - Swipe across the screen to seek.
- **Audio boost and subtitle delay** in the player.
- **Next episode plays by itself** as soon as an episode ends.
- **Intros, recaps and credits skip themselves** after 5 seconds. Touch the screen to keep watching instead.
- **Language per show:** pick an audio or subtitle language in one episode and the rest of the show uses it, on all your devices.
- **Subtitles:**
  - Picked automatically by keyword ("eng", "English", ...).
  - No more doubled subtitles.
- **Streams:** auto pause and resume when the buffer runs out (never for downloads).
- **Downloads:**
  - Pick the quality.
  - Watched episodes are deleted automatically.
  - The next episodes of shows you're watching download automatically.
  - Downloads stay available offline, including when Tailscale is off.
- **Selection:** long-press to select several episodes or downloads.
- **Get tab:** search for and request movies and shows from a companion media-stack dashboard.
- **Updates:** checks this repo's releases when you open the app, shows the download progress and starts the install.

## Install

Get the latest version from [Releases](../../releases):

- **Android:** the `.apk`. The first time, Android asks you to allow installs from JellyView.
- **Windows 10/11 (64-bit):** the `Setup.exe`. It isn't code-signed, so SmartScreen may warn you: choose **More info**, then **Run anyway**.

After that, JellyView tells you when there is a new version. Choose **Download and install** to update; your settings and downloads are kept.

## Build

Flutter 3.47.7:

```
flutter pub get
flutter build apk --release --flavor production --target-platform android-arm64
flutter build windows --release
```

The Windows build needs Visual Studio with the "Desktop development with C++" workload.

### Release

1. Raise `version` in `pubspec.yaml`.
2. Push a tag such as `v0.0.3-beta`. [GitHub Actions](.github/workflows/windows-release.yml) builds the Windows installer and adds it to the release.
3. Add the APK to the same release. It is built locally, because Android only accepts updates signed with the same key.

## Credits

- [Fladder](https://github.com/DonutWare/Fladder) by DonutWare: the app JellyView is forked from.
- [Claude](https://claude.com/claude-code) by Anthropic: wrote JellyView's changes.
- [Jellyfin](https://github.com/jellyfin/jellyfin): the media server.
- [media-kit](https://github.com/media-kit/media-kit) ([DonutWare's fork](https://github.com/DonutWare/media-kit)) and [mpv](https://github.com/mpv-player/mpv): video playback.
- [fvp](https://github.com/wang-bin/fvp) and [AndroidX Media3](https://github.com/androidx/media): the other playback engines.
- [pip](https://github.com/DonutWare/pip) (DonutWare's fork): picture-in-picture.
- [Geist](https://github.com/vercel/geist-font), [Space Mono](https://github.com/googlefonts/spacemono), [Rubik](https://github.com/googlefonts/rubik) (Android TV player) and [Open Sans](https://github.com/googlefonts/opensans): fonts.

Every other package is listed in [pubspec.yaml](pubspec.yaml) and in the app under Settings > About > Licenses.

## License

GPL-3.0, same as Fladder. See [LICENSE](LICENSE).
