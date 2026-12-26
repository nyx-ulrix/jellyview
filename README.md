# JellyView (beta)

**An Android and Windows player for Jellyfin, with downloads that look after themselves.**

[User guide](docs/USER_GUIDE.md) · [Architecture](docs/ARCHITECTURE.md) · [Decisions](docs/DECISIONS.md) · [Dashboard API](docs/API.md) · [Development](docs/DEVELOPMENT.md) · [Troubleshooting](docs/TROUBLESHOOTING.md)

![Flutter 3.47](https://img.shields.io/badge/Flutter-3.47-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3-0175C2?logo=dart&logoColor=white)
[![Built with Claude](https://img.shields.io/badge/built%20with-Claude-D97757?logo=claude&logoColor=white)](https://claude.com/claude-code)
![Platforms](https://img.shields.io/badge/platforms-Android%20arm64%20%7C%20Windows%20x64-3DDC84)
![License GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)

> **Origin.** JellyView is a fork of [Fladder](https://github.com/DonutWare/Fladder)
> by DonutWare and its contributors. The Jellyfin client, player engines, sync
> database and admin screens are their work. This repository changes the look,
> the player controls and downloads, and adds the features listed under
> [What this fork adds](#what-this-fork-adds).

> **Heads up: this app is fully vibe coded.** It was built by prompting [Claude](https://claude.com/claude-code), not hand-written.
> It works on my devices, but expect rough edges. Use at your own risk.

## Why this fork exists

[Jellyfin](https://jellyfin.org) lets people stream from their own media
server. Fladder is a capable client for it, with a large set of options.
JellyView narrows that to one job: watching films and shows on an Android phone
or tablet, or a Windows laptop, including when the server cannot be reached.

It keeps the home screen simple and hides power-user settings. The next episodes
of shows you download can arrive automatically, and new titles can be requested
from a companion dashboard.

## What this fork adds

The base is Fladder's development branch as of 14 November 2026, close to commit
[`555e85f`](https://github.com/DonutWare/Fladder/commit/555e85fc17), shortly
before its 0.12.0 release.

| Area | Addition | Where |
|---|---|---|
| Look | Pink and green on near-black (a light theme too), icon-only navigation, a hero banner (Liked, Next up or Continue watching) and 16:9 rows | [`home_banner_widget.dart`](lib/screens/dashboard/home_banner_widget.dart), [`client_settings_model.dart`](lib/models/settings/client_settings_model.dart) |
| Customize page | Theme, poster size and subtitle style with a live preview | [`customize_page.dart`](lib/screens/settings/customize_page.dart) |
| Next episode and skipping | The next episode starts as soon as one ends. Intros, recaps and credits skip themselves after 5 seconds unless you touch the screen | [`video_player_controls.dart`](lib/screens/video_player/video_player_controls.dart) |
| Language per show | The audio language picked in one episode, and subtitles on or off, are used for the rest of the show, on every device | [`show_tracks_provider.dart`](lib/providers/show_tracks_provider.dart) |
| Seek bar preview | Shows the picture at that point while you hover or drag | [`frame_grabber.dart`](lib/util/frame_grabber.dart) |
| Mini viewer | Back shrinks the video to a small player inside the app. On Windows it can float over other windows, see-through if you like | [`mini_viewer_controls.dart`](lib/screens/video_player/components/mini_viewer_controls.dart) |
| Related | Films of the same series come first, oldest first | [`related_titles.dart`](lib/util/related_titles.dart) |
| Player gestures | Swipe across the screen to seek. Fladder's hold for 2x speed is now on by default | [`video_player_controls.dart`](lib/screens/video_player/video_player_controls.dart) |
| Sound and subtitles | Audio boost, and one English subtitle track picked from all the video has | [`media_control_wrapper.dart`](lib/wrappers/media_control_wrapper.dart), [`streams_selection.dart`](lib/util/streams_selection.dart) |
| Smoother streams | Pauses and rebuffers when the connection drops, instead of stuttering | [`lib_mpv.dart`](lib/wrappers/players/lib_mpv.dart) |
| Downloads | Choice of quality, resuming after a drop, downloading with the app closed (Android), one notification, a progress ring on each button that also cancels | [`media_downloads.dart`](lib/providers/sync/media_downloads.dart), [`episode_download_button.dart`](lib/screens/shared/media/episode_download_button.dart) |
| Automatic downloads | Optionally deletes watched episodes and fetches the next ones | [`auto_sync_provider.dart`](lib/providers/sync/auto_sync_provider.dart) |
| Offline start | Switches to Downloads when the server is unreachable, for example with Tailscale off | [`home_screen.dart`](lib/screens/home_screen.dart) |
| Get tab | Search, request and manage titles through a companion media-stack dashboard, at home or away | [`get_screen.dart`](lib/screens/deluge/get_screen.dart), [`deluge_provider.dart`](lib/providers/deluge_provider.dart) |
| Tidy home rows | Remove a title from Continue watching, or hide a show from Next up until its next episode | [`dashboard_provider.dart`](lib/providers/dashboard_provider.dart) |
| Settings sync | Keeps shared settings the same on every device signed in to one Jellyfin account | [`settings_sync_provider.dart`](lib/providers/settings_sync_provider.dart) |
| Updates | Checks this repository's releases, downloads with progress, checks the file and starts the install | [`update_checker.dart`](lib/util/update_checker.dart) |

You can also long-press to select several episodes or downloads at once.

**Inherited from Fladder:** Jellyfin sign-in and profiles, library browsing,
direct play and transcoding, edge swipes for brightness and volume, subtitle
delay, intro skip buttons, trickplay, music, comic reading, live TV and server
administration.

The images in `assets/marketing/screenshots` are Fladder's. They do not show
JellyView's interface.

## What the project shows

| Topic | Evidence |
|---|---|
| Extending a large Flutter codebase | New features are Riverpod providers and routes that sit beside the originals |
| Offline-first behaviour | `AutoSync` sends offline watch state first, so finished episodes are not downloaded again |
| Settings sync with conflict handling | `SettingsSync` keeps the newest copy, waits three seconds before uploading, and leaves device-only fields alone |
| Media playback tuning | `lib_mpv.dart` sets mobile scaling, display sync and buffering per video |
| Defensive handling of server data | Item ids and titles are checked before becoming file paths, and only network addresses are played as streams |
| Automated tests | [`test/`](test) covers playback, downloads, sign-in safety, the Get tab, and overlaps and contrast in the layout |

## How it works

```mermaid
flowchart LR
    subgraph APP["JellyView on Android or Windows"]
        UI["Screens<br/>Home, Library, Get, Downloads"]
        PROV["Riverpod providers<br/>state and app logic"]
        PLAYER["Player wrapper<br/>mpv, libmdk or ExoPlayer"]
        SYNC["Sync database and files"]
        BG["Download engine"]
    end
    JF["Jellyfin server"]
    DASH["media-stack dashboard<br/>optional"]
    GH["GitHub Releases"]
    UI --> PROV
    PROV --> PLAYER
    PROV --> SYNC
    PROV --> BG
    PROV <-->|"library, watch state, settings"| JF
    PLAYER -->|"stream"| JF
    PLAYER -->|"offline file"| SYNC
    BG -->|"download"| JF
    BG --> SYNC
    PROV <-->|"search, requests, queue"| DASH
    PROV -->|"update check"| GH
```

**Data flow when an episode ends**

1. The player wrapper reports the final position to Jellyfin and to `AutoSync`.
2. If the episode counts as watched and auto-delete is on, its files are removed.
3. If automatic downloads are on, `AutoSync` sends any offline watch state, then
   asks Jellyfin for Next Up.
4. For the show just watched, and shows that already have downloads, it finds
   the next episodes that are missing.
5. Those join the download queue. On Android it carries on with the app closed.

[ARCHITECTURE.md](docs/ARCHITECTURE.md) covers the rest.

## Engineering trade-offs

| Choice | Benefit | Cost |
|---|---|---|
| [Fork Fladder](docs/DECISIONS.md#1-fork-fladder) | A complete Jellyfin client to start from | Upstream changes must be merged by hand |
| [Own download engine](docs/DECISIONS.md#2-own-download-engine) | Resumes from the last byte, keeps the queue order and carries on with the app closed | Native Android code to maintain, and a second version for Windows |
| [Store settings on the Jellyfin server](docs/DECISIONS.md#3-store-settings-on-the-jellyfin-server) | No extra account or service | The newest copy wins as a whole; changes are not merged |
| [Top up only shows already downloaded](docs/DECISIONS.md#4-top-up-only-shows-already-downloaded) | Never fills the device with every show in Next Up | The first episode must be downloaded by hand |
| [Pause when the buffer runs dry](docs/DECISIONS.md#5-pause-when-the-buffer-runs-dry) | Smooth playback after a short wait | A visible pause on slow links |

## Tech stack

| Area | Technology |
|---|---|
| App | Flutter 3.47.7 (pinned in [`.fvmrc`](.fvmrc)), Dart |
| State and routing | Riverpod, AutoRoute, Freezed |
| Playback | media_kit (mpv) by default, with fvp (libmdk) and ExoPlayer as other engines |
| Storage | Drift (SQLite), shared preferences |
| Downloads | A Kotlin foreground service on Android, Dart on Windows |
| Server | Jellyfin API, with a generated client |

## Quickstart

**Install.** Get the latest version from [Releases](../../releases):

- **Android (arm64):** the `.apk`. Android asks you to allow the install the
  first time.
- **Windows 10/11 (64-bit):** the `Setup.exe`. It isn't code-signed, so
  SmartScreen may warn you: choose **More info**, then **Run anyway**.

Then enter your Jellyfin server address and sign in. JellyView tells you when
there is a new version.

**Build.** You need Flutter 3.47.7, plus the Android SDK for the APK or Visual
Studio with "Desktop development with C++" for Windows:

```bash
git clone https://github.com/nyx-ulrix/jellyview.git
cd jellyview
flutter pub get
flutter build apk --release --flavor production --target-platform android-arm64
flutter build windows --release
```

**Configure.** Nothing is needed at build time. The Get tab appears once a
dashboard address is known; the [user guide](docs/USER_GUIDE.md#get-tab)
explains how. Release signing is covered in
[DEVELOPMENT.md](docs/DEVELOPMENT.md#release-signing).

**Test.** `flutter test`. See [DEVELOPMENT.md](docs/DEVELOPMENT.md#tests).

## Project structure

```text
lib/
  providers/    State and logic, including sync, settings and the dashboard client
  screens/      One folder per screen; deluge/ holds the Get tab
  models/       Data models
  wrappers/     Media controls and player engines
  jellyfin/     Generated Jellyfin API client
  util/         Helpers such as subtitle matching and the update check
android/        Android project, native player and download engine
windows/        Windows project and installer script
test/           Unit and widget tests
docs/           Documentation for this fork
ios/ linux/ macos/ web/   Platform folders inherited from Fladder
```

## Documentation

| Document | What it covers |
|---|---|
| [User guide](docs/USER_GUIDE.md) | Installing, playing, downloading and the Get tab |
| [Troubleshooting](docs/TROUBLESHOOTING.md) | Common problems |
| [Architecture](docs/ARCHITECTURE.md) | How this fork's features are built |
| [Dashboard API](docs/API.md) | The endpoints the Get tab calls |
| [Decisions](docs/DECISIONS.md) | Choices and their consequences |
| [Development](docs/DEVELOPMENT.md) | Set-up, code generation, tests and releases |
| [DEVELOPEMENT.md](DEVELOPEMENT.md), [CONTRIBUTING.md](CONTRIBUTING.md) | Fladder's original guides |

## Limitations

- This is a beta, built and used on Android arm64 and Windows x64. The other
  platform folders are inherited and have not been adapted.
- On Windows, downloads run only while the app is open.
- The Windows installer is not code-signed.
- The Get tab needs a separate dashboard server that is not part of this
  repository.
- Some new screens are in English only.
- Subtitle menus list only an English track; other subtitle languages are hidden.

## Credits

- [Fladder](https://github.com/DonutWare/Fladder) by DonutWare: the app JellyView is forked from.
- [Claude](https://claude.com/claude-code) by Anthropic: wrote JellyView's changes.
- [Jellyfin](https://github.com/jellyfin/jellyfin): the media server.
- [media-kit](https://github.com/media-kit/media-kit) ([DonutWare's fork](https://github.com/DonutWare/media-kit)) and [mpv](https://github.com/mpv-player/mpv): video playback.
- [fvp](https://github.com/wang-bin/fvp) and [AndroidX Media3](https://github.com/androidx/media): the other playback engines.
- [pip](https://github.com/DonutWare/pip) (DonutWare's fork): picture-in-picture.
- [Geist](https://github.com/vercel/geist-font), [Rubik](https://github.com/googlefonts/rubik) (Android TV player) and [Open Sans](https://github.com/googlefonts/opensans): fonts.

Every other package is listed in [pubspec.yaml](pubspec.yaml) and in the app under Settings > About > Licenses.

JellyView is an independent client and is not affiliated with Jellyfin, Fladder
or Netflix.

## License

GPL-3.0, the same as Fladder. See [LICENSE](LICENSE).
