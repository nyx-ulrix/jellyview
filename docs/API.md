# Dashboard API

The Get tab talks to a companion media-stack dashboard, a separate project. This
page lists the endpoints that [`DelugeApi`](../lib/providers/deluge_provider.dart)
calls. The dashboard defines the full contract.

## Conventions

- The base address is saved in the app. If none is saved and the Jellyfin server
  is on a Tailscale name, the app uses `wehavedelugeathome` on the same tailnet.
- A second, HTTPS-only address can be saved for use away from home. Calls to it
  carry the Jellyfin sign-in in an `Authorization` header.
- `GET` calls time out after 20 seconds, `POST` calls after 30. Searches of every
  tracker get four minutes.
- `POST` calls send JSON and the header `X-Requested-With: get`. The dashboard
  uses that header as its guard against cross-site requests.
- Any status other than 200 is an error. If the body has an `error` field, the
  app shows it.
- `kind` separates shows from movies, for example `show`.

## Read

| Endpoint | Parameters | Use |
|---|---|---|
| `GET /api/search` | `q` | Find titles |
| `GET /api/queue` | | Current downloads |
| `GET /api/upcoming` | | Episodes airing soon |
| `GET /api/recent` | `n` (8 by default) | Recently added |
| `GET /api/paused` | | Whether the queue is paused |
| `GET /api/estimate` | `kind`, `id`, `scope`, `uhd` | Expected size of a request |
| `GET /api/shows` | | Shows in the library |
| `GET /api/movies` | | Movies in the library |
| `GET /api/sources` | `hash` | Other copies of a download |
| `GET /api/files` | `hash` | Files inside one download |
| `GET /api/schedule` | | Episodes in the next 30 days |
| `GET /api/watchlist` | | Movies that are not out yet |
| `GET /api/library` | | Library totals |
| `GET /api/drive` | | Whether the media drive is connected |
| `GET /api/site` | | Server name; also used to check that home is reachable |
| `GET /api/jobs` | | Searches in progress |
| `GET /api/episodes` | `id` | Episodes of a show |
| `GET /api/packs` | `id` | Full-season packs |
| `GET /api/upload/check` | `name`, `size` | Whether a file can be uploaded |
| `GET /api/upload/status` | | Progress of an import |

## Request and queue

| Endpoint | Body | Use |
|---|---|---|
| `POST /api/get` | `kind`, `id`, `anime`, `scope`, `uhd`, `dub` | Request a title |
| `POST /api/dub` | `kind`, `id`, `on` | Anime: English dub for every episode, or subtitles only |
| `POST /api/missing` | `kind`, `id`, optional `season` | Search for missing episodes |
| `POST /api/item` | `hash`, `action` | Change one download |
| `POST /api/cancel` | `hash` or `group` | Cancel downloads |
| `POST /api/pause` | `on` | Pause or resume everything |
| `POST /api/active` | `n` | Number of downloads at once |
| `POST /api/source` | `hash`, `pick` | Use another copy |
| `POST /api/order` | `keys` | Download order |
| `POST /api/seasons` | `id`, `seasons`, `search` | Choose which seasons download |
| `POST /api/packs/grab` | `id`, `guid`, `indexerId` | Download a season pack |
| `POST /api/watch-download` | `id`, `on` | Download a movie once it is out |
| `POST /api/remount` | | Reconnect the media drive |
| `PUT /api/upload` | `name` in the address, the file as the body | Upload a video or subtitle |
| `POST /api/upload/import` | `id`, `kind`, `item`, optional `episode` | File the upload into the library |

## Library

| Endpoint | Body | Use |
|---|---|---|
| `POST /api/track` | `id`, `on` | Follow a show's new episodes |
| `POST /api/upgrade` | `kind`, `id` | Look for a better copy |
| `POST /api/no-upgrade` | `kind`, `id` | Keep the current copy |
| `POST /api/allow-upgrades` | `kind`, `id` | Allow upgrades again |
| `POST /api/quality` | `kind`, `id`, `uhd` | Switch between 1080p and 4K |
| `POST /api/get4k` | `kind`, `id` | Look for a 4K copy now |
| `POST /api/subtitles` | `kind`, `id` | Look for subtitles |
| `POST /api/delete` | `kind`, `id`, `confirm: "delete"` | Delete from the drive |

## Account link

| Endpoint | Body | Use |
|---|---|---|
| `POST /api/jellyfin-link` | `token`, `userId` | Lets the dashboard read the user's liked shows and track them. Returns the titles in `tracked` |

This call sends a Jellyfin access token. See
[Security and privacy](ARCHITECTURE.md#security-and-privacy).
