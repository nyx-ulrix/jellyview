# Decision records

Choices made in this fork. Fladder's own design is documented
[upstream](https://github.com/DonutWare/Fladder).

## 1. Fork Fladder

**Context.** A Jellyfin client needs sign-in, browsing, transcoding, subtitles,
watch state and offline storage before any new idea can be tried.

**Decision.** Start from Fladder's GPL-3.0 source. Change the application id,
name and signing key, and keep the internal Dart package name.

**Consequences.** Every Fladder feature is available from the start. The code was
imported without upstream's Git history, so its later fixes have to be merged by
hand. JellyView installs beside Fladder instead of replacing it.

## 2. Own download engine

**Context.** Downloads first waited in a queue inside the app, and stopped when
Android closed it. They were then handed to Android's scheduler, which decided by
itself how many ran and when.

**Decision.** On Android a foreground service written for JellyView does the
downloading. It keeps its queue on disk, resumes from the last byte and retries.
Windows follows the same rules in Dart.

**Consequences.** Downloads finish with the app closed, in the order they were
added. There are two implementations to keep in step, and on Windows the app has
to stay open.

## 3. Store settings on the Jellyfin server

**Context.** The same person uses a phone and a tablet and wants the same
settings on both.

**Decision.** Save settings in the user's display preferences on the Jellyfin
server. The newest copy wins. Fields that depend on the device stay local.

**Consequences.** There is no extra service or account. Two devices edited while
offline are not merged: the later change replaces the earlier one. A new
device-only setting must be added to the `_deviceOnly` list.

## 4. Top up only shows already downloaded

**Context.** Next Up can list many shows. Downloading from all of them would fill
the device.

**Decision.** Automatic downloads cover only shows that already have a download,
plus the show that was just watched. Both automatic options are off by default.

**Consequences.** Storage use stays predictable. A new show needs one episode
watched or downloaded first.

## 5. Pause when the buffer runs dry

**Context.** On slow links the player showed a few frames at a time as data
arrived.

**Decision.** Streams pause when the buffer is empty and resume by themselves
after four seconds of video have loaded. Downloaded files are exempt.

**Consequences.** The viewer sees one clear pause instead of stutter.

## 6. Hide advanced settings

**Context.** Fladder has many options for codecs, buffers and layout.

**Decision.** Keep them, but show them only after **Show advanced settings** is
turned on. A Customize page gathers the common choices with a live preview.

**Consequences.** Everyday settings are short. Someone following a Fladder guide
may need to turn the switch on first.

## 7. Track liked shows on the server

**Context.** New episodes of liked shows should be fetched even when the app is
closed.

**Decision.** The app sends the Jellyfin token to the dashboard, and the
dashboard checks liked shows on its own schedule.

**Consequences.** Tracking does not depend on the phone. The dashboard holds a
Jellyfin credential, so it must be a server the user controls.

## 8. Reach the dashboard from outside through a gate

**Context.** The Get tab should work away from home without Tailscale, but the
dashboard has no login and must not be open to the public.

**Decision.** The app can save a second, HTTPS-only address. It is used when the
home address does not answer, and carries the Jellyfin sign-in. The gate behind it
is part of the dashboard project and answers only one account.

**Consequences.** Nothing changes at home. The sign-in is sent to that address, so
it must belong to the user.
