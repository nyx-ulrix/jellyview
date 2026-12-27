import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/items/movie_model.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/incognito_mode_provider.dart';
import 'package:fladder/providers/jellyfin_websocket_provider.dart';
import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/util/app_log.dart';

/// Delete watched downloads from this device (watched here or on another one) + keep the next N episodes of in-progress shows downloaded.
final autoSyncProvider = Provider<AutoSync>((ref) {
  final autoSync = AutoSync(ref);
  ref.listen(connectivityStatusProvider, (previous, next) {
    if (previous == ConnectionState.offline && next != ConnectionState.offline) autoSync.catchUp();
  });
  // The server says so when something is watched on another device.
  ref.listen(jellyfinWebSocketProvider, (_, next) {
    switch (next.valueOrNull) {
      case JellyfinUserDataChanged change
          when change.isForUser(ref.read(userProvider)?.id) && change.items.any((e) => e.played == true):
      case JellyfinWebSocketReconnected _:
        autoSync.deleteWatchedSoon();
      default:
    }
  });
  ref.onDispose(autoSync.dispose);
  // At start-up too (covers what was watched on another device meanwhile).
  Future(autoSync.catchUp);
  return autoSync;
});

class AutoSync {
  AutoSync(this.ref);

  final Ref ref;
  bool _running = false;
  bool _deleting = false;
  Timer? _deleteSoon;

  void dispose() => _deleteSoon?.cancel();

  Future<void> catchUp() async {
    await deleteWatched();
    await downloadNextEpisodes();
  }

  /// Marking a season as watched sends many messages: one look after the last of them.
  void deleteWatchedSoon() {
    _deleteSoon?.cancel();
    _deleteSoon = Timer(const Duration(seconds: 3), deleteWatched);
  }

  /// Asks the server which downloads were watched, on any device, and deletes those from this device only.
  Future<void> deleteWatched() async {
    if (kIsWeb || _deleting || !ref.read(clientSettingsProvider).autoDeleteWatched) return;
    final userId = ref.read(userProvider)?.id;
    if (userId == null || ref.read(connectivityStatusProvider) == ConnectionState.offline) return;
    _deleting = true;
    try {
      final sync = ref.read(syncProvider.notifier);
      final files = {
        for (final MapEntry(key: id, value: path) in (await sync.mediaPaths()).entries)
          if (File(path).existsSync()) id: File(path),
      };
      final ids = files.keys.toList();
      for (var i = 0; i < ids.length; i += 100) {
        final response = await ref.read(jellyApiProvider).api.usersUserIdItemsGet(
              userId: userId,
              ids: ids.skip(i).take(100).toList(),
              enableUserData: true,
              enableImages: false,
            );
        // Another account was chosen meanwhile.
        if (ref.read(userProvider)?.id != userId) return;
        for (final dto in response.body?.items ?? const <BaseItemDto>[]) {
          final file = files[dto.id];
          if (file == null || (dto.type != BaseItemKind.episode && dto.type != BaseItemKind.movie)) continue;
          final data = dto.userData;
          final synced = await sync.getSyncedItem(dto.id);
          if (data?.played == null || synced == null || !file.existsSync()) continue;
          // Downloaded before this was noted: the dates tell. They can't once it is noted, as ticking something
          // as watched keeps the date it was last played.
          if (synced.isRewatch == null) {
            final since = data!.lastPlayedDate?.isAfter(file.lastModifiedSync()) ?? false;
            await synced.rewatchFile.writeAsString('${data.played! && !since}');
          }
          if (data!.played! && (data.playbackPositionTicks ?? 0) == 0) await _delete(dto.id!);
        }
      }
    } catch (e) {
      log('Could not check for watched downloads', name: 'sync', level: 900, error: e);
    } finally {
      _deleting = false;
    }
  }

  Future<void> _delete(String id, {bool stopped = false}) async {
    // Never the one on screen.
    if (!stopped && ref.read(playBackModel)?.item.id == id) return;
    final sync = ref.read(syncProvider.notifier);
    final synced = await sync.getSyncedItem(id);
    if (synced == null || !synced.videoFile.existsSync() || synced.isRewatch == true) return;
    try {
      await sync.removeWatched(synced);
      log('$id: watched, deleted from this device', name: 'sync');
    } catch (e) {
      log('$id: could not delete the watched download', name: 'sync', level: 900, error: e);
    }
  }

  Future<void> onPlaybackStopped(ItemBaseModel item, Duration position, Duration? total) async {
    if ((item is! EpisodeModel && item is! MovieModel) || ref.read(incognitoModeProvider)) return;
    // A zero length (stopped while loading) must not count as "watched": fall back to the runtime.
    final length = (total != null && total > Duration.zero) ? total : (item.overview.runTime ?? Duration.zero);
    if (length <= Duration.zero) return;
    final played = UserData.isPlayed(position, length) ?? false;
    if (!played) return;

    if (ref.read(clientSettingsProvider).autoDeleteWatched) await _delete(item.id, stopped: true);
    if (item is EpisodeModel) await downloadNextEpisodes(alsoSeriesId: item.parentBaseModel.id);
  }

  /// Tops up only shows that already have downloads (plus [alsoSeriesId], the show just watched), so
  /// switching this on never pulls every show in Next Up.
  Future<void> downloadNextEpisodes({String? alsoSeriesId}) async {
    final settings = ref.read(clientSettingsProvider);
    if (kIsWeb || _running || !settings.autoDownloadNextEpisodes) return;
    if (!(ref.read(userProvider)?.canDownload ?? false)) return;
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) return;

    _running = true;
    try {
      final api = ref.read(jellyApiProvider);
      final sync = ref.read(syncProvider.notifier);
      // Push offline watch state first so Next Up doesn't hand back episodes we just finished.
      await sync.updateSyncStates();
      final nextUp = (await api.showsNextUpGet(
            limit: 20,
            enableUserData: true,
            nextUpDateCutoff: DateTime.now().subtract(const Duration(days: 28)),
          ))
              .body
              ?.items ??
          [];

      for (final next in nextUp) {
        if (next.seriesId == null) continue;
        if (next.seriesId != alsoSeriesId && await sync.getSyncedItem(next.seriesId) == null) continue;
        final episodes =
            (await api.showsSeriesIdEpisodesGet(seriesId: next.seriesId, isMissing: false, enableUserData: true))
                    .body
                    ?.items ??
                [];
        final start = episodes.indexWhere((e) => e.id == next.id);
        if (start < 0) continue;

        final missing = <String>{};
        for (final ep in episodes.skip(start).take(settings.autoDownloadEpisodeCount)) {
          // Watched (possibly offline, not yet synced to the server): never re-download what was just deleted.
          if (ep.userData?.played == true) continue;
          final synced = await sync.getSyncedItem(ep.id);
          if (synced?.userData?.played == true) continue;
          final downloading = ref.read(downloadTasksProvider(ep.id)).task != null;
          if (!downloading && (synced == null || !await synced.videoFile.exists())) missing.add(ep.id!);
        }
        if (missing.isEmpty) continue;

        final episode = ItemBaseModel.fromBaseDto(next, ref);
        if (episode is! EpisodeModel) continue;
        await sync.syncSeries(episode.parentBaseModel, episodeIds: missing);
      }
    } catch (e) {
      log('Auto download failed: $e');
    } finally {
      _running = false;
    }
  }
}
