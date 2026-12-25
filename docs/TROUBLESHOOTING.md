# Troubleshooting

| Problem | Likely cause | What to do |
|---|---|---|
| The app opens on Downloads | The server did not answer | Check the network, and Tailscale if you use it |
| The Get tab is missing | No dashboard address is known, or the server is offline | Connect first. The address is worked out only for servers on a `.ts.net` name |
| The Get tab shows an error | The dashboard cannot be reached | Check that Tailscale is on or that an away address is saved, tap **Retry**, or correct it with **Address** |
| No update is offered | The check ignores changes in the `-beta` part, and may be turned off | Get the latest file from the Releases page |
| Windows warns about the installer | It is not code-signed | Choose **More info**, then **Run anyway** |
| "App not installed" when updating | The new APK is signed with another key | Install a build from the same source. Uninstalling first removes your downloads |
| Downloads do not start | The account may not be allowed to download | Ask the Jellyfin administrator to allow downloads for your user |
| Only one or three downloads run at once | Three run on the local route, one on the remote route | This is expected; the rest wait their turn |
| Downloads stopped on Windows | They run only while the app is open | Open the app and tap **Retry** |
| Next episodes do not download | The option is off, or the show has no downloads yet | Turn it on in **Settings → Downloads** and download one episode |
| Playback pauses now and then | The connection is slower than the video | Wait for it to resume, choose a lower quality, or download the episode |
| No subtitle was chosen | No track matches the preferred language | Pick one in the player. Some files have no language tag |
| Bitmap subtitles ignore my style | DVD and Blu-ray subtitles are images | Choose a text track if the file has one |
| A setting changed by itself | Another device on the same account changed it | Settings follow the account. The newest change wins |
| An option from a Fladder guide is missing | Advanced settings are hidden | Turn on **Show advanced settings** at the bottom of Settings |

## Build problems

| Problem | What to do |
|---|---|
| Errors about missing `*.g.dart` members | Run `dart run build_runner build` |
| Flutter reports an SDK mismatch | Use the version in [`.fvmrc`](../.fvmrc) |
