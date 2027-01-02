# User guide

## Install and sign in

1. Get the latest version from [Releases](../../../releases): the `.apk` for
   Android, or the `Setup.exe` for Windows.
2. Open it. Allow installs when Android asks. If Windows warns you, choose **More
   info**, then **Run anyway**; the installer is not code-signed.
3. Enter your Jellyfin server address and sign in.

You need your own Jellyfin server. JellyView does not provide any media.

## Watch

Home shows a banner and rows such as Continue watching and Next up. A title in
Continue watching is left out of Recently added. When you have nothing in progress,
next up or liked, the banner shows the newest titles instead.

On Windows, the pop-up player's bottom-right button switches transparency on and off.
Right-click it to choose how see-through the window is.

| Gesture in the player | Action |
|---|---|
| Swipe up or down at the edges | Brightness and volume |
| Swipe across | Seek; the full width is 90 seconds |
| Press and hold | 2x speed |
| Back arrow | Leave the player |

The next episode starts by itself. Intros, recaps and credits skip themselves
after 5 seconds; touch the screen to keep watching. Hover over or drag the seek bar
to see the picture at that point.

Movies and shows start with English audio, anime with Japanese. A video without that
language starts with the server's default track. Anime is anything in a folder named
"anime", with "Anime" as a genre or tag, or animation made in Japan.

Pick another audio language, or turn subtitles off, in one episode and the rest of
the show follows, on all your devices.

Each gesture can be turned off in the player settings. Audio boost is there too.
Subtitle delay is in the player's subtitle controls and changes in steps of
250 ms.

**Subtitles.** The menu lists only Off and one track named "English": the best full
English one the video has. Tracks in other languages are hidden. If a video has no
English subtitles, tracks without a language tag are listed as "Unknown".

## Download

- Tap the button beside an episode. A spinning ring means it is preparing, a
  filling ring shows progress, and a tick means it is ready.
- On a show page you can download the unwatched episodes of a season.
- Long-press to select several episodes or downloads.
- Tap a filling ring to cancel that download.
- On Android you can close the app and downloads continue, with one notification.
  On Windows, keep the app open.

Options in **Settings → Downloads**:

| Option | Default |
|---|---|
| Delete watched downloads | On |
| Download the next episodes automatically | Off |
| How many episodes to keep | 2 |
| Include subtitles | On |

**Delete watched downloads** removes an episode or movie from this device once it
is watched to the end, here or on another device. The server keeps its copy.
Something you had already watched when you downloaded it counts as a rewatch and
stays until you delete it yourself. Watching it again keeps it marked as watched and
only moves the place you resume from.

When the server cannot be reached, the app opens Downloads so you can keep
watching.

## Get tab

This tab needs the companion media-stack dashboard. If your Jellyfin server uses
a Tailscale name, JellyView works out the dashboard address and shows the tab. You
can change the address with the settings icon in the tab.

To use the tab away from home without Tailscale, enter your own server's public
address under **Away, without Tailscale**. It must start with `https://`, and your
Jellyfin sign-in is sent to it.

- **Search** for a title, pick the episodes and quality, then choose **Get**.
- **English dub** appears when **Anime** is on. Every episode then needs English audio: ones you already have
  without it are replaced, and ones with no dubbed release yet wait for it. For anime you already have, it is
  also in the **⋮** menu of **Manage library**.
- **Queue:** pause, reorder or cancel downloads, or choose another copy.
- **Coming up:** episodes that air soon.
- **Manage library:** track shows, change quality, find subtitles or delete.
  Deleting removes the files from the server's drive and cannot be undone.

Shows you like in Jellyfin are tracked automatically by the dashboard. The app
sends it your Jellyfin sign-in token for this, so use only a dashboard you
control.

## Settings

- **Customize** changes colours, poster size and subtitles with a live preview.
- **Show advanced settings** reveals codec, buffer and layout options.
- Settings follow your Jellyfin account to your other devices. The download
  folder, automatic downloads, volume and hardware options stay on each device.

## Update

When a new release is available, JellyView asks when you open it. Choose
**Download and install**; your settings and downloads are kept. You can also
check in **Settings → About**.
