# Architecture

This document covers the parts JellyView adds or changes. The general structure
comes from [Fladder](https://github.com/DonutWare/Fladder).

## Layers

```mermaid
flowchart TB
    SCR["screens/ and widgets/"]
    PRO["providers/<br/>Riverpod state"]
    WRAP["wrappers/<br/>media controls and players"]
    MOD["models/"]
    API["jellyfin/<br/>generated API client"]
    DB["Drift database<br/>and shared preferences"]
    SCR --> PRO
    PRO --> WRAP
    PRO --> API
    PRO --> DB
    PRO --> MOD
```

Screens watch providers and never call the server directly. The package is still
named `fladder` in Dart imports, which keeps the difference from upstream small.
The Android application id is `com.jellyview.app`, so both apps can be installed
side by side.

## Start-up and connectivity

1. The saved account is loaded and the server is probed.
2. After sign-in, `SettingsSync.pull` fetches the account's settings.
3. `autoSyncProvider` starts with the home screen and tops up downloads.
4. If the server is unreachable, the app waits three seconds and probes again. If
   it is still offline and a top-level tab is open, it switches to Downloads. The
   second probe is there because a cold Tailscale tunnel often misses the first.

## Downloads

```mermaid
sequenceDiagram
    participant U as User
    participant B as Download button
    participant S as Sync provider
    participant D as MediaDownloads
    participant E as Engine
    participant J as Jellyfin server
    U->>B: Tap
    B->>B: Show preparing ring
    B->>S: Queue this episode
    S->>S: Save episode and season details
    S->>D: Add to the queue
    D->>E: Start when a slot is free
    E->>J: Fetch, from the last byte after a drop
    E-->>D: Progress and result
    D-->>B: Draw the ring, then a tick
```

- The engine is `MediaDownloads.kt` on Android, a foreground service with one
  notification that continues with the app closed. On Windows the same rules run
  in Dart while the app is open.
- Three files run at once on the local route and one on the remote route.
- On Wi-Fi the app asks the home address for its server id when it opens, for one
  second at most, and uses it from the first page if the id matches.
- A dropped connection is retried and resumes where it stopped.
- Tapping the ring cancels that one download. Work that was still being prepared
  stops too, so a cancelled title does not come back.
- Only the chosen episodes and their seasons are prepared, not the whole show.
- Item ids must be valid Jellyfin ids and file names are cleaned, so a hostile
  server cannot write outside the download folder.

### Automatic downloads

`AutoSync` runs at start-up, when the connection returns and when an episode
ends. It is off by default and does nothing in incognito mode when an episode
ends. It sends offline watch state first, reads up to 20 Next Up entries from the
last 28 days, and keeps the next episodes (two by default) of each eligible show.
A lock prevents two runs at once.

## Playback

`MediaControlsWrapper` sits between the app and the player engine.

| Behaviour | How it works |
|---|---|
| Audio boost | mpv's volume is cubic, so the boost is applied as a cube root. mpv's limit is raised to 300 |
| Buffering | For HTTP streams, mpv pauses when the buffer is empty and waits for four seconds of video. Local files never pause |
| Opening | mpv settings are sent without waiting for the answer, which froze the screen while a video opened. A failed open is tried again for about a minute, then the player stops and shows an error |
| Scaling | On mobile, mpv uses bilinear scaling and skips dithering and other costly steps |
| Frame timing | On Android, mpv follows the sound and draws each film frame once, not once per screen refresh |
| Decoding | On Android, decoded frames stay on the graphics chip. mpv falls back to copying them, then to the processor, when the format has no hardware decoder |
| Text subtitles | Drawn by Flutter, so they follow the user's style and move above the controls. Bitmap subtitles stay where they are |
| Next episode | Starts as soon as an episode ends |
| Intros, recaps, credits | Skipped after a 5 second countdown; touching the screen cancels it |
| Seek bar preview | `FrameGrabber` runs a second, silent mpv player that reads one small frame at a time. The server's own trickplay images are used when it has them |

`shownSubtitles` picks the one English track the menus list: a separate file first,
then text over bitmap tracks, then regular over hearing-impaired ones. Forced and
signs-only tracks count only when there is no full one. The models keep every
track, because the players match tracks to the video file by position.

`mainAudioIndex` picks the starting audio: English, or Japanese when `isAnime` says so,
never commentary or audio description. A track picked earlier in the show comes first;
the server's default is used when the language is missing. `MediaStreamsModel` applies
it, so streams, transcodes, downloads and every player start the same way.

## Settings sync

Settings are saved on the Jellyfin server as display preferences for the user,
under the id `jellyviewsettings`, with a time stamp.

- After sign-in, the newer copy wins.
- A change is uploaded three seconds after the last edit.
- Device-only fields, such as the download folder, automatic downloads, volume,
  brightness and hardware decoding, are never applied from another device.
- The language chosen for each show is saved the same way.
- The time stamp is kept per account, so two people sharing a device do not
  overwrite each other.

## Get tab

`DelugeApi` is a small HTTP client for the companion dashboard. While the tab is
open it refreshes the queue every five seconds. The tab is hidden when no address
is known or the server is unreachable. [API.md](API.md) lists the endpoints.

Two addresses can be saved. Before a request, the app checks whether the home
address answers within three seconds and remembers the result for a minute. If it
does not answer, requests go to the away address with the Jellyfin sign-in
attached. The route is chosen before a request, never by retrying a failed one,
so nothing is sent twice.

## Updates

`UpdateChecker` reads the latest GitHub releases every 30 minutes, unless the
check is turned off. It compares the numeric part of the version, so two builds
that differ only in a `-beta` suffix count as equal. A file is accepted only
from this repository's release downloads on `github.com`, over HTTPS, and is
checked against the SHA-256 that GitHub lists. Android's installer or the Windows
setup program then takes over.

## Security and privacy

- The dashboard has no login. It is expected to be reachable only on a home
  network or a private Tailscale network. The away address is for a gate in front
  of it that answers one Jellyfin account; the app accepts only HTTPS there.
- The sign-in is attached only to an address that was saved while signed in to the
  same Jellyfin server.
- Opening the Get tab, or liking an item, sends the Jellyfin access token and
  user id to the dashboard, so that it can track liked shows. Use only a
  dashboard you control, over HTTPS.
- The app allows plain HTTP because many home servers use it.
