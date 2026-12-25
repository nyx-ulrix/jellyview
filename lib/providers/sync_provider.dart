import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide ConnectionState;

import 'package:background_downloader/background_downloader.dart';
import 'package:collection/collection.dart';
import 'package:drift_db_viewer/drift_db_viewer.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/api_result.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/album_model.dart';
import 'package:fladder/models/items/artist_model.dart';
import 'package:fladder/models/items/audio_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/images_models.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/items/movie_model.dart';
import 'package:fladder/models/items/photos_model.dart';
import 'package:fladder/models/items/playlist_model.dart';
import 'package:fladder/models/items/season_model.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/models/syncing/database_item.dart';
import 'package:fladder/models/syncing/download_stream.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/models/syncing/sync_settings_model.dart';
import 'package:fladder/models/syncing/transcode_download_model.dart';
import 'package:fladder/models/syncing/transcode_music_download_model.dart';
import 'package:fladder/models/video_stream_model.dart';
import 'package:fladder/profiles/default_profile.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/service_provider.dart';
import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/sync/media_downloads.dart';
import 'package:fladder/providers/sync/sync_provider_media.dart';
import 'package:fladder/providers/sync/sync_provider_overlay.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/screens/shared/fladder_notification_overlay.dart';
import 'package:fladder/util/app_log.dart';
import 'package:fladder/util/duration_extensions.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/util/string_extensions.dart';

final syncProvider = StateNotifierProvider<SyncNotifier, SyncSettingsModel>((ref) => throw UnimplementedError());

/// Whether downloads also save the episode's subtitle files (Settings > Downloads > Include subtitles).
final downloadSubtitlesProvider =
    StateProvider<bool>((ref) => ref.read(sharedPreferencesProvider).getBool('downloadSubtitles') ?? true);

void setDownloadSubtitles(WidgetRef ref, bool value) {
  ref.read(sharedPreferencesProvider).setBool('downloadSubtitles', value);
  ref.read(downloadSubtitlesProvider.notifier).state = value;
}

final downloadTasksProvider = StateProvider.family<DownloadStream, String?>((ref, id) => DownloadStream.empty());

/// Item ids with a download that is queued or running (the Downloads tab badge).
final activeDownloadTasksProvider = StateProvider<Set<String>>((ref) => {});

const syncPathKey = "syncPathKey";

/// The folder of one downloaded item. [parent] must be a full path: the player can't open a relative one.
Directory syncItemDirectory(Directory? parent, String id) {
  // Jellyfin ids are hex GUIDs; anything else (e.g. "..", "/x") from a hostile server must not escape the folder.
  if (!RegExp(r'^[0-9a-fA-F-]{8,64}$').hasMatch(id)) throw ArgumentError('Unexpected item id: $id');
  if (parent == null || !path.isAbsolute(parent.path)) throw StateError('No downloads folder is set');
  return Directory(path.join(parent.path, id));
}

typedef _RootsVersion = ({List<DatabaseItem> rows, List<String?> files, String? server, Object? config});

class SyncNotifier extends StateNotifier<SyncSettingsModel> {
  SyncNotifier(this.ref, this.mobileDirectory)
      : _db = AppDatabase(ref),
        super(SyncSettingsModel()) {
    _init();
  }

  final Ref ref;
  final AppDatabase _db;
  final Directory mobileDirectory;
  final String subPath = "Synced";

  bool updatingSyncStatus = false;

  StreamSubscription<List<DatabaseItem>>? _subscription;

  /// What the list was last made from; null once anything else has changed the list.
  _RootsVersion? _shown;

  @override
  set state(SyncSettingsModel value) {
    _shown = null;
    super.state = value;
    updateSyncStates();
  }

  Future<void> updateSyncStates() async {
    final lastState = (await _db.getUnsyncedItems.get()).where((item) => item.userData != null).toList();
    if (updatingSyncStatus || lastState.isEmpty) return;
    updatingSyncStatus = true;
    try {
      for (final item in lastState) {
        if (item.userData == null) continue;
        final updatedItem =
            await ref.read(jellyApiProvider).userItemsItemIdUserDataPost(itemId: item.id, body: item.userData);
        if (updatedItem?.isSuccessful == true) {
          final syncedItem = item.copyWith(unSyncedData: false);
          await _db.insertItem(syncedItem);
        } else {
          break;
        }
      }
    } catch (e) {
      // log('Error updating sync states: $e');
    } finally {
      updatingSyncStatus = false;
    }
  }

  void _init() {
    // Start the downloader now: it shows downloads that progressed while the app was closed (and retires the old
    // engine's leftovers) instead of waiting for the first new download.
    ref.read(mediaDownloadsProvider);
    cleanupTemporaryFiles();
    _db.clearStuckSyncing();
    ref.listen(
      userProvider,
      (previous, next) {
        if (previous?.id != next?.id) {
          if (next?.id != null) {
            _initializeQueryStream(id: next!.id);
          }
        }
      },
    );

    ref.listen(connectivityStatusProvider, (_, next) {
      if (next != ConnectionState.offline) {
        updateSyncStates();
      }
    });
    _initializeQueryStream();
  }

  void _initializeQueryStream({String? id}) async {
    final userId = id ?? ref.read(userProvider)?.id;
    _subscription?.cancel();
    state = state.copyWith(items: []);

    if (userId == null) return;

    await cleanUpEmptyDatabaseEntries();

    final queryStream = _db.getRootRows.watch();
    _showRoots(_rootsVersion(await _db.getRootRows.get()));
    ref.read(mediaDownloadsProvider).showInterrupted(await _db.getMediaPaths());

    _subscription = queryStream.listen((rows) {
      // Any write to the table asks again, also one to an episode; reading the shows' files and redrawing the list
      // is only for when something they are made from changed.
      final now = _rootsVersion(rows);
      final shown = _shown;
      if (shown != null && _sameRoots(shown, now)) {
        updateSyncStates();
      } else {
        _showRoots(now);
      }
    });
  }

  void _showRoots(_RootsVersion roots) {
    state = state.copyWith(items: roots.rows.map(_db.databaseConverter).toList());
    _shown = roots;
  }

  /// Everything the items in the list are made from: their rows, their files, the server address and the account's
  /// track preferences.
  _RootsVersion _rootsVersion(List<DatabaseItem> rows) => (
        rows: rows,
        files: [for (final row in rows) SyncedItem.filesVersion(row.path)],
        server: ref.read(serverUrlProvider),
        config: ref.read(userProvider)?.userConfiguration,
      );

  static bool _sameRoots(_RootsVersion a, _RootsVersion b) =>
      a.server == b.server && a.config == b.config && listEquals(a.files, b.files) && listEquals(a.rows, b.rows);

  Future<void> cleanupTemporaryFiles() async {
    // Leftover temp files from the old download engine; downloads now write straight to their final file.
    if (ref.read(activeDownloadTasksProvider).isNotEmpty) return;

    final directories = [
      // On a computer every program shares this one, also others using the same download tool.
      if (Platform.isAndroid || Platform.isIOS) await getTemporaryDirectory(),
      await getApplicationSupportDirectory(),
    ];

    for (final dir in directories) {
      await for (final file in dir.list().handleError((_) {})) {
        final fileName = file.path.split(Platform.pathSeparator).last;
        if (file is! File || !fileName.startsWith('com.bbflight.background_downloader')) continue;
        try {
          await file.delete();
          log('Deleted temporary file: $fileName from ${dir.path}');
        } catch (e) {
          log('Failed to delete file $fileName: $e');
        }
      }
    }
  }

  late final JellyService api = ref.read(jellyApiProvider);

  String? get _savePath => !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)
      ? ref.read(clientSettingsProvider.select((value) => value.syncPath))
      : mobileDirectory.path;

  String? get savePath => _savePath;

  Directory get mainDirectory => Directory(path.joinAll([_savePath ?? "", subPath]));

  Directory? get saveDirectory {
    try {
      if (kIsWeb) return null;
      final userId = ref.read(userProvider)?.id ?? 'UnknownUser';
      if (!RegExp(r'^[0-9a-zA-Z-]{1,64}$').hasMatch(userId)) throw ArgumentError('Unexpected user id');
      final directory = _savePath != null ? Directory(path.joinAll([_savePath ?? "", subPath, userId])) : null;
      directory?.createSync(recursive: true);
      if (directory?.existsSync() == true) {
        final noMedia = File(path.joinAll([directory?.path ?? "", ".nomedia"]));
        noMedia.writeAsString('');
        noMedia.createSync();
      }
      return directory;
    } catch (e) {
      log('Error accessing save directory: ${e.toString()}');
      return null;
    }
  }

  String? get syncPath => saveDirectory?.path;

  Future<int> get directorySize async {
    if (saveDirectory == null) return 0;
    var files = await saveDirectory!.list(recursive: true).toList();
    var dirSize = files.fold(0, (int sum, file) => sum + file.statSync().size);
    return dirSize;
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> refresh() async => state = state.copyWith(items: await _db.getRootItems.get());

  Future<List<SyncedItem>> getNestedChildren(SyncedItem? item) async {
    if (item == null) return [];
    if (item.itemModel?.type == FladderItemType.playlist) {
      return _getPlaylistChildrenFromOverlay(item);
    }
    return _db.getNestedChildrenRecursive(item.id);
  }

  Future<List<SyncedItem>> getChildren(String parentId) async => await _db.getChildren(parentId).get();

  Future<List<SyncedItem>> getChildrenForItem(SyncedItem item) async {
    if (item.itemModel?.type == FladderItemType.playlist) {
      return _getPlaylistChildrenFromOverlay(item);
    }
    return getChildren(item.id);
  }

  Future<List<SyncedItem>> _getPlaylistChildrenFromOverlay(SyncedItem item) async {
    final childIds = await item.getPlaylistChildIdsAsync();
    if (childIds.isEmpty) return [];

    final children = await Future.wait(childIds.map(getSyncedItem));
    return children.whereType<SyncedItem>().where((child) => child.itemModel is AudioModel).toList();
  }

  Future<List<SyncedItem>> getSiblings(SyncedItem syncedItem) async {
    if (syncedItem.parentId == null) return [];
    return getChildren(syncedItem.parentId!);
  }

  Future<SyncedItem?> getSyncedItem(String? id) async {
    if (id == null) return null;
    return await _db.getItem(id).getSingleOrNull();
  }

  /// True if any profile on this device has a download with this id (works before sign-in has loaded).
  Future<bool> isKnownDownload(String id) => _db.hasItemForAnyUser(id);

  Stream<SyncedItem?> watchItem(String id) => _db.watchItem(id);

  Future<SyncedItem?> getParentItem(String id) async => await _db.getParent(id).getSingleOrNull();

  Future<SyncedItem> refreshSyncItem(SyncedItem item) async {
    List<SyncedItem> itemsToSync = await getNestedChildren(item);

    itemsToSync = [item, ...itemsToSync];

    SyncedItem parentItem = item;

    List<SyncedItem> newItems = [];

    for (var i = 0; i < itemsToSync.length; i++) {
      final itemToSync = itemsToSync[i];
      final itemResponse = await api.usersUserIdItemsItemIdGetBaseItem(
        itemId: itemToSync.id,
      );

      final itemModel = ItemBaseModel.fromBaseDto(itemResponse.bodyOrThrow, ref);

      final syncedParent = await _db.getItem(itemToSync.parentId ?? "").getSingleOrNull();

      SyncedItem newSyncedItem = await _syncItemData(syncedParent, itemModel, itemResponse.bodyOrThrow);

      final updatedItem = itemToSync.copyWith(
        itemModel: newSyncedItem.createItemModel(ref),
        sortName: newSyncedItem.sortName,
        syncing: false,
        fImages: newSyncedItem.fImages,
        userData: UserData.determineLastUserData([item.userData, newSyncedItem.userData]),
      );

      newItems.add(updatedItem);

      if (itemToSync.id == parentItem.id) {
        parentItem = updatedItem;
      }
    }

    await _db.insertMultipleEntries(newItems);

    return parentItem;
  }

  Future<void> addSyncItem(BuildContext? context, ItemBaseModel item) async {
    try {
      if (context == null) return;

      if (saveDirectory == null) {
        String? selectedDirectory =
            await FilePicker.getDirectoryPath(dialogTitle: context.localized.syncSelectDownloadsFolder);
        // Closing the folder picker gives null: without a folder, files would land wherever the app was started from.
        if (selectedDirectory == null || selectedDirectory.isEmpty) {
          if (context.mounted) FladderSnack.show(context.localized.syncNoFolderSetup, context: context);
          return;
        }
        await ref.read(clientSettingsProvider.notifier).setSyncPath(selectedDirectory);
      }

      if (context.mounted) {
        FladderSnack.show(context.localized.syncAddItemForSyncing(item.detailedName(context.localized) ?? "Unknown"),
            context: context);
      }
      final newSync = switch (item) {
        EpisodeModel episode => await syncSeries(item.parentBaseModel, episode: episode),
        SeasonModel season => await syncSeries(item.parentBaseModel, season: season),
        SeriesModel series => await syncSeries(series),
        MovieModel movie => await syncMovie(movie),
        AudioModel audio => await syncAudio(audio),
        AlbumModel album => await syncAlbum(album),
        ArtistModel artist => await syncArtist(artist),
        PlaylistModel playlist => await syncPlaylist(playlist),
        PhotoModel photo => await syncPhotoAlbum(photo.albumId ?? photo.parentId, photo: photo),
        PhotoAlbumModel album => await syncPhotoAlbum(album.id),
        _ => null
      };
      if (context.mounted) {
        FladderSnack.show(
            newSync != null
                ? context.localized.startedSyncingItem(item.detailedName(context.localized) ?? "Unknown")
                : context.localized.unableToSyncItem(item.detailedName(context.localized) ?? "Unknown"),
            context: context);
      }

      return;
    } catch (e, st) {
      log('Error adding sync item ${item.id}', name: 'sync', error: e, stackTrace: st);
      if (context?.mounted == true) {
        FladderSnack.show(context!.localized.somethingWentWrong, context: context);
      }
    }
  }

  void viewDatabase(BuildContext context) =>
      Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (context) => DriftDbViewer(_db)));

  Future<bool> removeSync(BuildContext context, SyncedItem? item) async {
    try {
      if (item == null) return false;

      final nestedChildren = await getNestedChildren(item);

      state = state.copyWith(
          items: state.items
              .map(
                (e) => e.copyWith(markedForDelete: e.id == item.id ? true : false),
              )
              .toList());

      await ref.read(mediaDownloadsProvider).cancel([item.id, ...nestedChildren.map((e) => e.id)]);

      await _db.deleteAllItems([...nestedChildren, item]);

      for (var i = 0; i < nestedChildren.length; i++) {
        final element = nestedChildren[i];
        if (await element.directory.exists()) {
          await element.directory.delete(recursive: true);
        }
      }

      if (await item.directory.exists()) {
        await item.directory.delete(recursive: true);
      }

      return true;
    } catch (e) {
      log('Error deleting synced item ${e.toString()}');
      state = state.copyWith(items: state.items.map((e) => e.copyWith(markedForDelete: false)).toList());
      FladderSnack.show(context.localized.syncRemoveUnableToDeleteItem, context: context);
      return false;
    }
  }

  Future<bool> removePlaylistSync(
    BuildContext context,
    SyncedItem item, {
    required bool removeLinkedItems,
  }) async {
    try {
      state = state.copyWith(
          items: state.items.map((e) => e.copyWith(markedForDelete: e.id == item.id ? true : false)).toList());

      await ref.read(mediaDownloadsProvider).cancel([item.id]);

      if (removeLinkedItems) {
        final linkedIds = await item.getPlaylistChildIdsAsync();
        final removedTracks = <SyncedItem>[];
        for (final id in linkedIds) {
          final linkedItem = await getSyncedItem(id);
          if (linkedItem == null) continue;
          if (linkedItem.itemModel is AudioModel) {
            removedTracks.add(linkedItem);
          }
          await _deleteSyncedItemAndFiles(linkedItem);
        }

        await _cleanupOrphanedMusicParents(removedTracks);
      }

      await _deleteSyncedItemAndFiles(item);

      return true;
    } catch (e) {
      log('Error deleting synced playlist ${e.toString()}');
      state = state.copyWith(items: state.items.map((e) => e.copyWith(markedForDelete: false)).toList());
      FladderSnack.show(context.localized.syncRemoveUnableToDeleteItem, context: context);
      return false;
    }
  }

  Future<void> _deleteSyncedItemAndFiles(SyncedItem item) async {
    await ref.read(mediaDownloadsProvider).cancel([item.id]);
    await _db.deleteAllItems([item]);
    if (await item.directory.exists()) {
      await item.directory.delete(recursive: true);
    }
  }

  Future<bool> _hasSyncedAudioDescendants(String parentId) async {
    final queue = <SyncedItem>[...await getChildren(parentId)];

    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      if (current.itemModel is AudioModel) return true;
      queue.addAll(await getChildren(current.id));
    }

    return false;
  }

  Future<void> _cleanupOrphanedMusicParents(Iterable<SyncedItem> removedTracks) async {
    final candidateAlbumIds = <String>{};
    final candidateArtistIds = <String>{};

    for (final removedTrack in removedTracks) {
      final parentId = removedTrack.parentId;
      if (parentId == null) continue;

      final parent = await getSyncedItem(parentId);
      if (parent == null) continue;

      switch (parent.itemModel?.type) {
        case FladderItemType.musicAlbum:
          candidateAlbumIds.add(parent.id);
          if (parent.parentId != null) {
            candidateArtistIds.add(parent.parentId!);
          }
          break;
        case FladderItemType.musicArtist:
          candidateArtistIds.add(parent.id);
          break;
        default:
          break;
      }
    }

    for (final albumId in candidateAlbumIds) {
      final album = await getSyncedItem(albumId);
      if (album == null || album.itemModel?.type != FladderItemType.musicAlbum) continue;

      final hasTracks = await _hasSyncedAudioDescendants(album.id);
      if (hasTracks) continue;

      if (album.parentId != null) {
        candidateArtistIds.add(album.parentId!);
      }

      await _deleteSyncedItemAndFiles(album);
    }

    for (final artistId in candidateArtistIds) {
      final artist = await getSyncedItem(artistId);
      if (artist == null || artist.itemModel?.type != FladderItemType.musicArtist) continue;

      final hasTracks = await _hasSyncedAudioDescendants(artist.id);
      if (hasTracks) continue;

      await _deleteSyncedItemAndFiles(artist);
    }
  }

  Future<int> updateItem(SyncedItem item) async {
    SyncedItem syncedItem = item;
    try {
      await ref.read(jellyApiProvider).userItemsItemIdUserDataPost(itemId: syncedItem.id, body: syncedItem.userData);
    } catch (e) {
      log('Error updating item: ${syncedItem.id}');
      syncedItem = syncedItem.copyWith(unSyncedData: true);
    }
    return _db.insertItem(syncedItem);
  }

  Future<void> syncSyncedItem(
    BuildContext context,
    SyncedItem syncedItem, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final model = syncedItem.itemModel;

    switch (model) {
      case AudioModel audio:
        await syncAudio(audio, musicTranscodeModel: musicTranscodeModel);
        return;
      case AlbumModel album:
        await syncAlbum(album, musicTranscodeModel: musicTranscodeModel);
        return;
      case ArtistModel artist:
        await syncArtist(artist, musicTranscodeModel: musicTranscodeModel);
        return;
      case PhotoAlbumModel album:
        await syncPhotoAlbum(album.id);
        return;
      case PhotoModel _:
        await syncPhotoFile(syncedItem);
        return;
      default:
        await syncFile(
          syncedItem,
          false,
          transcodeModel: transcodeModel,
          musicTranscodeModel: musicTranscodeModel,
        );
        return;
    }
  }

  Future<SyncedItem> deleteFullSyncFiles(SyncedItem syncedItem, String? task) async {
    final itemType = syncedItem.itemModel?.type;

    if (itemType == FladderItemType.audio) {
      await _deleteSyncedItemAndFiles(syncedItem);
      ref.read(downloadTasksProvider(syncedItem.id).notifier).update((state) => DownloadStream.empty());
      await _cleanupOrphanedMusicParents([syncedItem]);
      cleanupTemporaryFiles();
      refresh();
      return syncedItem;
    }

    if (itemType == FladderItemType.musicAlbum) {
      final nestedChildren = await getNestedChildren(syncedItem);
      final removedTracks = nestedChildren.where((element) => element.itemModel is AudioModel).toList();

      for (var i = 0; i < nestedChildren.length; i++) {
        final child = nestedChildren[i];
        await ref.read(mediaDownloadsProvider).cancel([child.id]);
        ref.read(downloadTasksProvider(child.id).notifier).update((state) => DownloadStream.empty());
      }

      await ref.read(mediaDownloadsProvider).cancel([syncedItem.id]);
      ref.read(downloadTasksProvider(syncedItem.id).notifier).update((state) => DownloadStream.empty());

      await _db.deleteAllItems([...nestedChildren, syncedItem]);

      if (await syncedItem.directory.exists()) {
        await syncedItem.directory.delete(recursive: true);
      }

      await _cleanupOrphanedMusicParents(removedTracks);

      cleanupTemporaryFiles();
      refresh();
      return syncedItem;
    }

    // First, and without asking the server anything: it may be the reason for cancelling.
    await ref.read(mediaDownloadsProvider).cancel([syncedItem.id]);
    await syncedItem.deleteDatFiles(ref);

    syncedItem = syncedItem.copyWith(
      transcodeDownloadModel: null,
    );
    await _db.insertItem(syncedItem);
    refresh();
    return syncedItem;
  }

  Future<bool?> syncFile(
    SyncedItem syncItem,
    bool skipDownload, {
    TranscodeDownloadModel? transcodeModel,
    TranscodeMusicDownloadModel? musicTranscodeModel,
    Future<void>? enqueueAfter,
    void Function()? onQueued,
  }) async {
    final downloads = ref.read(mediaDownloadsProvider);
    final begun = downloads.moment;
    // Cancelled or removed since: going on would bring back files and records that were just removed.
    // The show counts too: 'Stop all' on it names only the show and the episodes already queued.
    final showId = syncItem.parentId == null ? null : (await getSyncedItem(syncItem.parentId))?.parentId;
    bool cancelled() =>
        syncItem.userId != ref.read(userProvider)?.id ||
        downloads.cancelledSince(begun, [syncItem.id, syncItem.parentId, showId]);
    if (cancelled()) return false;

    if (!skipDownload && syncItem.videoFile.existsSync()) {
      log('${syncItem.id}: already on device (${syncItem.videoFile.path}), not downloading', name: 'sync');
      return true;
    }

    final globalTranscodeModel = ref.read(clientSettingsProvider.select((value) => value.transcodeDownloadModel));
    final globalMusicTranscodeModel =
        ref.read(clientSettingsProvider.select((value) => value.transcodeMusicDownloadModel));

    final effectiveTranscodeModel = transcodeModel ?? globalTranscodeModel;
    final effectiveMusicTranscodeModel = musicTranscodeModel ?? globalMusicTranscodeModel;

    final userId = ref.read(userProvider)?.id;
    final item = syncItem.createItemModel(ref);
    if (item == null) {
      log('${syncItem.id}: saved item data unreadable', name: 'sync', level: 900);
      return null;
    }
    final isAudioItem = item is AudioModel;
    // The faster route (local or remote) is picked as a download starts, before any request for it.
    if (!skipDownload) await ref.read(connectivityStatusProvider.notifier).pickRoute(syncItem.id, audio: isAudioItem);
    // Read before anything is rewritten; the size saved with a shrunk file is what it was shrunk to, not the original's.
    final wasShrunk = syncItem.isTranscoded;
    final streamModel = item.streamModel;
    final source = streamModel?.videoStreams.firstOrNull;
    final transcodeEnabled = isAudioItem
        ? effectiveMusicTranscodeModel.enabled
        // Already as small as asked for: the server's own file is quicker and can be resumed.
        : effectiveTranscodeModel.enabled &&
            (wasShrunk || !effectiveTranscodeModel.fits(source?.height, source?.bitRate));
    final maxBitrate =
        isAudioItem ? effectiveMusicTranscodeModel.maxBitrate.bitRate : effectiveTranscodeModel.maxBitrate.bitRate;
    final deviceProfile = isAudioItem
        ? (effectiveMusicTranscodeModel.enabled
            ? effectiveMusicTranscodeModel.deviceProfile
            : ref.read(videoProfileProvider))
        : (transcodeEnabled ? effectiveTranscodeModel.deviceProfile : ref.read(videoProfileProvider));

    final playbackResponse = await FladderSnack.showResponse(
      api
          .itemsItemIdPlaybackInfoPost(
            itemId: syncItem.id,
            body: PlaybackInfoDto(
              userId: userId,
              enableDirectPlay: !transcodeEnabled,
              enableDirectStream: !transcodeEnabled,
              enableTranscoding: true,
              autoOpenLiveStream: true,
              maxStreamingBitrate: transcodeEnabled ? maxBitrate : null,
              deviceProfile: deviceProfile,
              mediaSourceId: streamModel?.currentVersionStream?.id,
              audioStreamIndex: streamModel?.defaultAudioStreamIndex,
              subtitleStreamIndex: streamModel?.defaultSubStreamIndex,
            ),
          )
          .apiResult,
    );

    final playbackData = playbackResponse.data;
    if (playbackData == null) {
      log('${syncItem.id}: no playback info from server', name: 'sync', level: 900);
      return null;
    }

    if (cancelled()) return false;

    // Android's DownloadManager can only write to the app's external folder; items queued by older builds live in
    // internal storage. Move such an item (its small data/artwork files) before downloading into it.
    final base = saveDirectory;
    if (!kIsWeb && Platform.isAndroid && base != null && !path.isWithin(mainDirectory.path, syncItem.directory.path)) {
      final moved = Directory(path.join(base.path, syncItem.id));
      await moved.create(recursive: true);
      if (syncItem.directory.existsSync()) {
        for (final f in syncItem.directory.listSync().whereType<File>()) {
          await f.copy(path.join(moved.path, path.basename(f.path)));
        }
      }
      log('${syncItem.id}: moved to ${moved.path} so the system can download into it', name: 'sync');
      syncItem = syncItem.copyWith(path: moved.path);
      await _db.insertItem(syncItem);
    }

    final directory = await Directory(syncItem.directory.path).create(recursive: true);

    syncItem = syncItem.copyWith(
      videoFileName: transcodeEnabled
          ? syncItem.videoFileName?.replaceAll(
              path.extension(syncItem.videoFileName ?? ""),
              isAudioItem
                  ? effectiveMusicTranscodeModel.container.extension
                  : effectiveTranscodeModel.container.extension,
            )
          : syncItem.videoFileName,
      transcodeDownloadModel: isAudioItem ? null : effectiveTranscodeModel,
    );
    await _db.insertItem(syncItem);

    final user = ref.read(userProvider);

    if (user == null) return null;

    final mediaSource = playbackData.mediaSources?.firstOrNull;

    String downloadUrl;
    if ((mediaSource?.supportsDirectStream ?? false) || (mediaSource?.supportsDirectPlay ?? false)) {
      final directOptions = {
        'Static': 'true',
        'mediaSourceId': mediaSource!.id,
      };
      downloadUrl = buildServerUrl(
        ref,
        pathSegments: [isAudioItem ? 'Audio' : 'Videos', mediaSource.id!, 'stream'],
        queryParameters: directOptions,
      );
      log('Using direct stream URL: $downloadUrl');
    } else if (mediaSource != null &&
        (mediaSource.supportsTranscoding ?? false) &&
        mediaSource.transcodingUrl != null) {
      // A list of pieces, not one file: saved, it would only look like the video.
      if (mediaSource.transcodingUrl!.contains('.m3u8')) {
        log('${syncItem.id}: the server does not offer this as one file', name: 'sync', level: 1000);
        if (!skipDownload) {
          ref.read(downloadTasksProvider(syncItem.id).notifier).state =
              DownloadStream(id: syncItem.id, status: TaskStatus.failed);
        }
        return null;
      }
      downloadUrl = buildServerUrl(ref, relativeUrl: mediaSource.transcodingUrl);
      // The bitrate alone doesn't guarantee the chosen resolution; tell the server the height too.
      if (transcodeEnabled && !isAudioItem) {
        final uri = Uri.parse(downloadUrl);
        downloadUrl = uri.replace(queryParameters: {
          ...uri.queryParameters,
          'maxHeight': '${effectiveTranscodeModel.maxHeight.value}',
        }).toString();
      }
      log('Using transcode URL: $downloadUrl');
    } else {
      log('${syncItem.id}: server offers no direct or transcode download', name: 'sync', level: 900);
      return null;
    }

    // The media file is queued first; subtitles, previews and chapter images are fetched while it downloads, so a
    // season's extras never hold back its first episode.
    bool? started;
    try {
      // No cancel first: an item already downloading is kept as is (its progress isn't thrown away).
      if (!skipDownload) {
        final curlHeaders = {
          ...user.credentials.header(ref),
          if (transcodeEnabled)
            ...(isAudioItem
                ? effectiveMusicTranscodeModel.curlHeaders(item.overview.runTime ?? Duration.zero, item: item)
                : effectiveTranscodeModel.curlHeaders(item.overview.runTime ?? Duration.zero, item: item)),
        };

        // Mark it queued straight away (the button reacts instantly), then hand it over in episode order.
        ref.read(downloadTasksProvider(syncItem.id).notifier).state =
            DownloadStream(id: syncItem.id, task: syncItem.id, status: TaskStatus.enqueued);
        await enqueueAfter;
        // Cancelled while it waited for its turn: don't start it after all.
        if (cancelled()) {
          ref.read(downloadTasksProvider(syncItem.id).notifier).state = DownloadStream.empty();
          onQueued?.call();
          return false;
        }
        started = await downloads.start(
          itemId: syncItem.id,
          url: downloadUrl,
          headers: Map<String, String>.from(curlHeaders),
          path: path.join(syncItem.directory.path, syncItem.videoFileName ?? syncItem.id),
          title: item.name,
          wifiOnly: ref.read(clientSettingsProvider.select((value) => value.requireWifi)),
          estimatedBytes: transcodeEnabled && !isAudioItem
              ? effectiveTranscodeModel.calculatedContentLength(item.overview.runTime ?? Duration.zero)
              : 0,
        );
        onQueued?.call(); // the next episode may queue now, without waiting for this one's extras
      }
    } catch (e, st) {
      log('${syncItem.id}: could not queue download', name: 'sync', error: e, stackTrace: st);
      return null;
    }

    final newState = VideoStream.fromPlayBackInfo(playbackData, ref)?.copyWith();
    final subtitles = isAudioItem || !ref.read(downloadSubtitlesProvider)
        ? <SubStreamModel>[]
        : await saveExternalSubtitles(newState?.mediaStreamsModel?.subStreams, syncItem);

    final trickPlayFile = isAudioItem ? null : await saveTrickPlayData(item, directory);
    final mediaSegments = isAudioItem ? null : (await api.mediaSegmentsGet(id: syncItem.id))?.body;

    final chapters = cancelled() ? null : await saveChapterImages(item.overview.chapters, directory);
    if (cancelled()) {
      await _discardLeftovers(syncItem);
      return false;
    }

    syncItem = syncItem.copyWith(
      fChapters: chapters ?? [],
      subtitles: subtitles,
      fTrickPlayModel: trickPlayFile,
      mediaSegments: mediaSegments,
    );

    if (isAudioItem) {
      await writeMusicOverlayFile(syncItem, effectiveMusicTranscodeModel);
      await _saveSyncedLyrics(syncItem);
    } else {
      // What the file is, not what the setting says: one that already fitted was left as it was.
      final shrunk = skipDownload ? wasShrunk : transcodeEnabled;
      await writeOverlayFile(syncItem, effectiveTranscodeModel.copyWith(enabled: shrunk), subtitles);
    }

    await _db.insertItem(syncItem);

    return started;
  }

  /// Details saved for a title after it was removed; a title that still has its record keeps everything, whoever's
  /// it is: signing out in the middle also ends up here.
  Future<void> _discardLeftovers(SyncedItem item) async {
    try {
      if (await isKnownDownload(item.id) || !await item.directory.exists()) return;
      await item.directory.delete(recursive: true);
    } catch (e) {
      log('${item.id}: could not remove what was saved after cancelling', name: 'sync', level: 900, error: e);
    }
  }

  /// Queues [itemId]'s download again (one left unfinished by an older download engine).
  Future<void> requeue(String itemId) async {
    final item = await getSyncedItem(itemId);
    if (item == null) return;
    await syncFile(item, false, transcodeModel: item.transcodeDownloadModel);
  }

  Future<void> removeAllSyncedData() async {
    await ref.read(mediaDownloadsProvider).cancelAll();
    if (await mainDirectory.exists()) {
      await mainDirectory.delete(recursive: true);
    }
    await _db.clearDatabase();
    state = state.copyWith(items: []);
  }

  Future<void> updatePlaybackPosition({String? itemId, required Duration position}) async {
    if (itemId == null) return;

    final syncedItem = await _db.getItem(itemId).getSingleOrNull();
    if (syncedItem == null) return;

    final item = syncedItem.itemModel;
    if (item == null) return;

    final progress = position.inMilliseconds / (item.overview.runTime?.inMilliseconds ?? 0) * 100;

    final updatedItem = syncedItem.copyWith(
      userData: syncedItem.userData?.copyWith(
        playbackPositionTicks: position.toRuntimeTicks,
        progress: progress,
        played: UserData.isPlayed(position, item.overview.runTime ?? Duration.zero),
      ),
    );
    await _db.insertItem(updatedItem);
  }

  Future<void> updatePlayedItem(String? itemId,
      {DateTime? datePlayed, required bool played, bool responseSuccessful = false}) async {
    if (itemId == null) return;

    final syncedItem = _db.getItem(itemId).getSingleOrNull();
    syncedItem.then((item) async {
      if (item == null) return;
      final updatedUserData = item.userData?.copyWith(
        played: played,
        playbackPositionTicks: 0,
        progress: 0.0,
        lastPlayed: datePlayed ?? DateTime.now().toUtc(),
      );
      SyncedItem updatedItem = item.copyWith(userData: updatedUserData, unSyncedData: !responseSuccessful);

      List<SyncedItem> children = [];
      final shouldUpdateChildren = {FladderItemType.series, FladderItemType.season}.contains(item.itemModel?.type);
      if (shouldUpdateChildren) {
        // Update child items with the same played status, jellyfin server does this was well
        // when marking a series or season as played
        children = (await getNestedChildren(item))
            .map((e) => e.copyWith(
                  userData: e.userData?.copyWith(
                    played: played,
                    playbackPositionTicks: 0,
                    progress: 0.0,
                  ),
                ))
            .toList();
      }
      await _db.insertMultipleEntries([updatedItem, ...children]);
    });
  }

  Future<void> updateFavoriteItem(String? itemId, {required bool isFavorite, bool responseSuccessful = false}) async {
    if (itemId == null) return;

    final syncedItem = _db.getItem(itemId).getSingleOrNull();
    syncedItem.then((item) async {
      if (item == null) return;
      final updatedUserData = item.userData?.copyWith(isFavourite: isFavorite);
      final updatedItem = item.copyWith(userData: updatedUserData, unSyncedData: !responseSuccessful);
      await _db.insertItem(updatedItem);
    });
  }

  Future<void> _saveSyncedLyrics(SyncedItem syncItem) async {
    try {
      final response = await api.audioItemIdLyricsGet(itemId: syncItem.id);
      final lyrics = response.body;
      if (lyrics == null) {
        if (syncItem.lyricsFile.existsSync()) {
          await syncItem.lyricsFile.delete();
        }
        return;
      }

      await syncItem.lyricsFile.writeAsString(jsonEncode(lyrics.toJson()));
    } catch (e) {
      log('Error saving lyrics for item ${syncItem.id}: ${e.toString()}');
    }
  }

  /// Removes database entries whose sync folder no longer exists on disk.
  Future<void> cleanUpEmptyDatabaseEntries() async {
    try {
      if (kIsWeb) return;
      if (!mainDirectory.existsSync()) return;
      final folders = await _db.getFolders();
      final missing = [
        for (final MapEntry(key: id, value: folder) in folders.entries)
          if (!Directory(folder).existsSync()) id,
      ];
      if (missing.isEmpty) return;
      await _db.deleteIds(missing);
    } catch (e) {
      log('Error cleaning up empty database entries: ${e.toString()}');
    }
  }
}

extension SyncNotifierHelpers on SyncNotifier {
  Future<SyncedItem> createSyncItem(BaseItemDto response, {SyncedItem? parent}) async {
    final ItemBaseModel item = ItemBaseModel.fromBaseDto(response, ref);

    final existingSyncedItem = await getSyncedItem(item.id);

    if (existingSyncedItem != null) return existingSyncedItem;

    SyncedItem syncItem = await _syncItemData(parent, item, response);

    if (parent == null) {
      await _db.insertItem(syncItem);
    }

    return syncItem.copyWith(
      fileSize: response.mediaSources?.firstOrNull?.size ?? 0,
      syncing: false,
      videoFileName: response.path?.universalBasename.sanitizedFileName ?? "",
    );
  }

  Future<SyncedItem> _syncItemData(SyncedItem? parent, ItemBaseModel item, BaseItemDto response) async {
    final Directory? parentDirectory = parent?.directory;
    // Whoever's folder it goes into, even if someone else signs in meanwhile.
    final userId = parent?.userId ?? ref.read(userProvider)?.id ?? '';

    final directory = syncItemDirectory(parentDirectory ?? saveDirectory, item.id);

    await directory.create(recursive: true);

    File dataFile = File(path.joinAll([directory.path, 'data.json']));
    await dataFile.writeAsString(jsonEncode(response.toJson()));
    final imageData = switch (item) {
      AudioModel _ => _audioImageDataFromParent(parent: parent, directory: directory),
      PhotoModel photo => await saveImageData(photo.thumbnail, directory),
      _ => await saveImageData(item.images, directory),
    };

    SyncedItem syncItem = SyncedItem(
      syncing: true,
      id: item.id,
      parentId: parent?.id,
      sortName: response.sortName,
      fImages: imageData,
      userId: userId,
      path: directory.path,
      userData: item.userData,
    );
    return syncItem;
  }

  ImagesData? _audioImageDataFromParent({required SyncedItem? parent, required Directory directory}) {
    final parentImages = parent?.fImages;
    final parentDirectory = parent?.directory;

    if (parentImages == null || parentDirectory == null) return null;

    ImageData? rebasePath(ImageData? image) {
      final imagePath = image?.path;
      if (imagePath == null || imagePath.isEmpty) return null;

      final absoluteParentPath = path.join(parentDirectory.path, imagePath);
      final relativePath = path.relative(absoluteParentPath, from: directory.path);

      return image?.copyWith(path: relativePath);
    }

    return parentImages.copyWith(
      primary: () => rebasePath(parentImages.primary),
      logo: () => rebasePath(parentImages.logo),
      backDrop: () => (parentImages.backDrop ?? []).map((image) => rebasePath(image)).whereType<ImageData>().toList(),
    );
  }

  Future<SyncedItem?> syncMovie(
    ItemBaseModel item, {
    bool skipDownload = false,
    TranscodeDownloadModel? transcodeModel,
  }) async {
    final response = await api.usersUserIdItemsItemIdGetBaseItem(
      itemId: item.id,
    );

    final itemBaseModel = response.body;
    if (itemBaseModel == null) {
      log('Movie ${item.id}: no item details from server (${response.statusCode})', name: 'sync', level: 900);
      return null;
    }

    SyncedItem syncItem = await createSyncItem(itemBaseModel);

    if (!syncItem.directory.existsSync()) {
      log('Movie ${item.id}: download folder missing: ${syncItem.directory.path}', name: 'sync', level: 900);
      return null;
    }

    await _db.insertItem(syncItem);

    await syncFile(syncItem, skipDownload, transcodeModel: transcodeModel);

    return syncItem;
  }

  Future<SyncedItem?> syncAudio(
    AudioModel item, {
    bool skipDownload = false,
    SyncedItem? parent,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final existingSyncedItem = await getSyncedItem(item.id);
    if (existingSyncedItem != null && existingSyncedItem.videoFile.existsSync()) {
      return existingSyncedItem;
    }

    final response = await api.usersUserIdItemsItemIdGetBaseItem(
      itemId: item.id,
    );

    final itemBaseModel = response.body;
    if (itemBaseModel == null) return null;

    SyncedItem? albumParent = parent;
    if (albumParent == null && itemBaseModel.albumId != null) {
      final albumResponse = await api.usersUserIdItemsItemIdGetBaseItem(
        itemId: itemBaseModel.albumId!,
      );
      if (albumResponse.body != null) {
        SyncedItem? artistItem;
        if (albumResponse.body!.parentId != null) {
          final artistResponse = await api.usersUserIdItemsItemIdGetBaseItem(
            itemId: albumResponse.body!.parentId!,
          );
          if (artistResponse.body != null) {
            artistItem = await createSyncItem(artistResponse.bodyOrThrow);
            await _db.insertItem(artistItem);
          }
        }
        final albumItem = await createSyncItem(albumResponse.bodyOrThrow, parent: artistItem);
        await _db.insertItem(albumItem);
        albumParent = albumItem;
      }
    }

    SyncedItem syncItem = await createSyncItem(itemBaseModel, parent: albumParent);

    if (!syncItem.directory.existsSync()) return null;

    await _db.insertItem(syncItem);

    await syncFile(syncItem, skipDownload, musicTranscodeModel: musicTranscodeModel);

    return syncItem;
  }

  Future<SyncedItem?> syncAlbum(
    AlbumModel item, {
    bool skipDownload = false,
    SyncedItem? parent,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final response = await api.usersUserIdItemsItemIdGetBaseItem(
      itemId: item.id,
    );

    final itemBaseModel = response.body;
    if (itemBaseModel == null) return null;

    SyncedItem? artistItem = parent;
    if (artistItem == null && itemBaseModel.parentId != null) {
      final artistResponse = await api.usersUserIdItemsItemIdGetBaseItem(
        itemId: itemBaseModel.parentId!,
      );
      if (artistResponse.body != null) {
        artistItem = await createSyncItem(artistResponse.bodyOrThrow);
        await _db.insertItem(artistItem);
      }
    }

    final albumItem = await createSyncItem(itemBaseModel, parent: artistItem);
    if (!albumItem.directory.existsSync()) return null;

    final tracksResponse = await api.itemsGet(
      parentId: item.id,
      includeItemTypes: [BaseItemKind.audio],
      recursive: false,
      enableUserData: true,
      fields: [
        ItemFields.mediastreams,
        ItemFields.mediasources,
        ItemFields.overview,
        ItemFields.path,
        ItemFields.parentid,
        ItemFields.sortname,
      ],
    );

    final tracks = tracksResponse.body?.items ?? [];

    final Map<String, SyncedItem> newItems = {albumItem.id: albumItem};
    final Map<String, SyncedItem> itemsToDownload = {};

    for (var i = 0; i < tracks.length; i++) {
      final track = tracks[i];
      final trackDto = await api.usersUserIdItemsItemIdGetBaseItem(itemId: track.id);
      if (trackDto.body == null) continue;
      final syncedTrack = await createSyncItem(trackDto.bodyOrThrow, parent: albumItem);
      newItems[syncedTrack.id] = syncedTrack;
      if (!await syncedTrack.videoFile.exists()) {
        itemsToDownload[syncedTrack.id] = syncedTrack;
      }
    }

    await _db.insertMultipleEntries(newItems.values.toList());

    if (!skipDownload) {
      for (var i = 0; i < itemsToDownload.length; i++) {
        final track = itemsToDownload.values.elementAt(i);
        syncFile(track, false, musicTranscodeModel: musicTranscodeModel);
      }
    }

    return albumItem;
  }

  Future<SyncedItem?> syncArtist(
    ArtistModel item, {
    bool skipDownload = false,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final response = await api.usersUserIdItemsItemIdGetBaseItem(
      itemId: item.id,
    );

    final itemBaseModel = response.body;
    if (itemBaseModel == null) return null;

    final artistItem = await createSyncItem(itemBaseModel);
    if (!artistItem.directory.existsSync()) return null;

    final albumsResponse = await api.itemsGet(
      parentId: item.id,
      includeItemTypes: [BaseItemKind.musicalbum],
      recursive: false,
      enableUserData: true,
      fields: [
        ItemFields.mediastreams,
        ItemFields.mediasources,
        ItemFields.overview,
        ItemFields.path,
        ItemFields.parentid,
        ItemFields.sortname,
      ],
    );

    final albums = albumsResponse.body?.items ?? [];

    final Map<String, SyncedItem> newItems = {artistItem.id: artistItem};
    final Map<String, SyncedItem> itemsToDownload = {};

    for (var i = 0; i < albums.length; i++) {
      final album = albums[i];
      final albumDto = await api.usersUserIdItemsItemIdGetBaseItem(itemId: album.id);
      if (albumDto.body == null) continue;
      final syncedAlbum = await createSyncItem(albumDto.bodyOrThrow, parent: artistItem);
      newItems[syncedAlbum.id] = syncedAlbum;

      final tracksResponse = await api.itemsGet(
        parentId: album.id,
        includeItemTypes: [BaseItemKind.audio],
        recursive: false,
        enableUserData: true,
        fields: [
          ItemFields.mediastreams,
          ItemFields.mediasources,
          ItemFields.overview,
          ItemFields.path,
          ItemFields.parentid,
          ItemFields.sortname,
        ],
      );

      final tracks = tracksResponse.body?.items ?? [];

      for (var j = 0; j < tracks.length; j++) {
        final track = tracks[j];
        final trackDto = await api.usersUserIdItemsItemIdGetBaseItem(itemId: track.id);
        if (trackDto.body == null) continue;
        final syncedTrack = await createSyncItem(trackDto.bodyOrThrow, parent: syncedAlbum);
        newItems[syncedTrack.id] = syncedTrack;
        if (!await syncedTrack.videoFile.exists()) {
          itemsToDownload[syncedTrack.id] = syncedTrack;
        }
      }
    }

    await _db.insertMultipleEntries(newItems.values.toList());

    if (!skipDownload) {
      for (var i = 0; i < itemsToDownload.length; i++) {
        final track = itemsToDownload.values.elementAt(i);
        syncFile(track, false, musicTranscodeModel: musicTranscodeModel);
      }
    }

    return artistItem;
  }

  Future<SyncedItem?> syncPlaylist(
    PlaylistModel item, {
    bool skipDownload = false,
    TranscodeMusicDownloadModel? musicTranscodeModel,
  }) async {
    final response = await api.usersUserIdItemsItemIdGetBaseItem(
      itemId: item.id,
    );

    final itemBaseModel = response.body;
    if (itemBaseModel == null) return null;

    final playlistItem = await createSyncItem(itemBaseModel);
    if (!playlistItem.directory.existsSync()) return null;

    await _db.insertItem(playlistItem);

    final tracksResponse = await api.playlistsPlaylistIdItemsGet(
      playlistId: item.id,
      enableUserData: true,
      fields: [
        ItemFields.mediastreams,
        ItemFields.mediasources,
        ItemFields.overview,
        ItemFields.path,
        ItemFields.parentid,
        ItemFields.sortname,
      ],
    );

    final playlistTracks = tracksResponse.body?.items.whereType<AudioModel>().toList() ?? [];

    final childIds = playlistTracks.map((e) => e.id).whereType<String>().toList();

    for (final track in playlistTracks) {
      await syncAudio(track, skipDownload: skipDownload, musicTranscodeModel: musicTranscodeModel);
    }

    await writePlaylistChildrenOverlay(playlistItem, childIds);

    return playlistItem;
  }

  Future<SyncedItem?> syncSeries(
    SeriesModel item, {
    SeasonModel? season,
    EpisodeModel? episode,
    Set<String>? episodeIds,
    TranscodeDownloadModel? transcodeModel,
  }) async {
    final downloads = ref.read(mediaDownloadsProvider);
    final begun = downloads.moment;
    // Another account signed in meanwhile: nothing of this one's may end up under it.
    final owner = ref.read(userProvider)?.id;
    bool cancelled(Iterable<String?> ids) =>
        ref.read(userProvider)?.id != owner || downloads.cancelledSince(begun, ids);

    final response = await api.usersUserIdItemsItemIdGetBaseItem(
      itemId: item.id,
    );

    if (cancelled([item.id])) return null;

    List<SyncedItem> newItems = [];

    SyncedItem seriesItem = await createSyncItem(response.bodyOrThrow);
    newItems.add(seriesItem);
    if (!seriesItem.directory.existsSync()) return null;

    final seasonsResponse = await api.showsSeriesIdSeasonsGet(
      seriesId: item.id,
      isMissing: false,
      enableUserData: true,
      fields: [
        ItemFields.mediastreams,
        ItemFields.mediasources,
        ItemFields.overview,
        ItemFields.mediasourcecount,
        ItemFields.airtime,
        ItemFields.datecreated,
        ItemFields.datelastmediaadded,
        ItemFields.datelastrefreshed,
        ItemFields.sortname,
        ItemFields.seasonuserdata,
        ItemFields.externalurls,
        ItemFields.genres,
        ItemFields.parentid,
        ItemFields.path,
        ItemFields.chapters,
        ItemFields.trickplay,
      ],
    );

    // Downloading one episode (or a few) only prepares those episodes and their seasons; preparing every
    // episode of a long show first (details + artwork for each) made the download button hang for ages.
    final wholeShow = episode == null && season == null && (episodeIds == null || episodeIds.isEmpty);
    final wanted = {if (episode != null) episode.id, ...?episodeIds};
    final seasons = (seasonsResponse.body?.items ?? [])
        .where((s) =>
            wholeShow ||
            s.id == season?.id ||
            (episode != null && s.indexNumber == episode.season) ||
            episodeIds != null)
        .toList();

    // Each season is queued as soon as it is prepared, in number order: S1E1, S1E2, ... S2E1.
    int order(SyncedItem e) => switch (e.itemModel) {
          EpisodeModel ep => ep.season * 10000 + ep.episode,
          _ => 0,
        };
    Future<void> previous = Future.value();

    /// Saves what was prepared so far; whatever happened, nothing stays marked "syncing".
    Future<void> saveNew() async {
      final wantedStill = [
        for (final entry in newItems)
          if (!cancelled([seriesItem.id, entry.parentId, entry.id])) entry.copyWith(syncing: false),
      ];
      newItems = [];
      await _db.insertMultipleEntries(wantedStill);
    }

    try {
      for (var i = 0; i < seasons.length; i++) {
        if (cancelled([seriesItem.id])) break;
        final newSeason = seasons[i];
        final itemsToDownload = <SyncedItem>[];
        final episodesResponse = await api.showsSeriesIdEpisodesGet(
          isMissing: false,
          enableUserData: true,
          fields: [
            ItemFields.mediastreams,
            ItemFields.mediasources,
            ItemFields.overview,
            ItemFields.mediasourcecount,
            ItemFields.airtime,
            ItemFields.datecreated,
            ItemFields.datelastmediaadded,
            ItemFields.datelastrefreshed,
            ItemFields.sortname,
            ItemFields.seasonuserdata,
            ItemFields.externalurls,
            ItemFields.genres,
            ItemFields.parentid,
            ItemFields.path,
            ItemFields.chapters,
            ItemFields.trickplay,
          ],
          seasonId: newSeason.id,
          seriesId: seriesItem.id,
        );

        final episodes = episodesResponse.body?.items
                ?.where((ep) =>
                    ep.seasonId == newSeason.id && (wholeShow || newSeason.id == season?.id || wanted.contains(ep.id)))
                .toList() ??
            [];
        // Only seasons something was picked from get a row: no empty seasons in Synced items.
        if (episodes.isEmpty && !wholeShow && newSeason.id != season?.id) continue;
        final syncedSeason = await createSyncItem(newSeason, parent: seriesItem);
        newItems.add(syncedSeason);

        final episodeResults = await Future.wait(
          episodes.map((ep) async {
            final newEpisode = await createSyncItem(ep, parent: syncedSeason);
            return (ep, newEpisode);
          }),
        );

        for (final (ep, newEpisode) in episodeResults) {
          newItems.add(newEpisode);
          if (episode?.id == ep.id ||
              // The whole show's download button downloads every episode too, not just sets the show up.
              (wholeShow || newSeason.id == season?.id || episodeIds?.contains(ep.id) == true) &&
                  !await newEpisode.videoFile.exists()) {
            itemsToDownload.add(newEpisode);
          }
        }

        await saveNew();
        itemsToDownload.sort((a, b) => order(a).compareTo(order(b)));
        for (final item in itemsToDownload) {
          if (cancelled([seriesItem.id, item.parentId, item.id])) continue;
          final queued = Completer<void>();
          void done() {
            if (!queued.isCompleted) queued.complete();
          }

          //No need to await file sync happens in the background
          syncFile(item, false, transcodeModel: transcodeModel, enqueueAfter: previous, onQueued: done)
              .whenComplete(done);
          previous = queued.future;
        }
      }
    } finally {
      await saveNew();
    }

    if (cancelled([seriesItem.id])) await _discardLeftovers(seriesItem);

    return seriesItem;
  }

  Future<SyncedItem?> syncPhotoAlbum(String? albumId, {PhotoModel? photo}) async {
    if (albumId == null || albumId.isEmpty) return null;

    final albumResponse = await api.usersUserIdItemsItemIdGetBaseItem(itemId: albumId);
    final albumDto = albumResponse.body;
    if (albumDto == null) return null;

    final albumSyncItem = await createSyncItem(albumDto);
    if (!albumSyncItem.directory.existsSync()) return null;

    final List<String> photoIds;
    if (photo != null) {
      photoIds = [photo.id];
    } else {
      final childrenResponse = await api.itemsGet(
        parentId: albumId,
        includeItemTypes: [
          BaseItemKind.photo,
          BaseItemKind.video,
        ],
        recursive: true,
      );
      photoIds = childrenResponse.body?.items.whereType<PhotoModel>().map((e) => e.id).toList() ?? [];
    }

    final Map<String, SyncedItem> newItems = {albumSyncItem.id: albumSyncItem};
    final Map<String, SyncedItem> itemsToDownload = {};

    for (final photoId in photoIds) {
      final photoResponse = await api.usersUserIdItemsItemIdGetBaseItem(itemId: photoId);
      final photoDto = photoResponse.body;
      if (photoDto == null) continue;
      final photoSyncItem = _withPhotoFileName(await createSyncItem(photoDto, parent: albumSyncItem), photoDto);
      newItems[photoSyncItem.id] = photoSyncItem;
      if (!await photoSyncItem.videoFile.exists()) {
        itemsToDownload[photoSyncItem.id] = photoSyncItem;
      }
    }

    await _db.insertMultipleEntries(newItems.values.toList());

    for (final photoItem in itemsToDownload.values) {
      syncPhotoFile(photoItem);
    }

    return albumSyncItem;
  }

  SyncedItem _withPhotoFileName(SyncedItem item, BaseItemDto dto) {
    if (item.videoFileName?.isNotEmpty == true) return item;
    final container = dto.container?.split(',').firstOrNull?.trim();
    final extension = RegExp(r'^[a-zA-Z0-9]{1,5}$').hasMatch(container ?? '')
        ? container!
        : (dto.type == BaseItemKind.video ? 'mp4' : 'jpg');
    return item.copyWith(videoFileName: '${item.id}.$extension');
  }

  Future<bool?> syncPhotoFile(SyncedItem photoItem) async {
    if (photoItem.videoFile.existsSync()) return true;

    final user = ref.read(userProvider);
    if (user == null || user.id != photoItem.userId) return null;

    final fileName = photoItem.videoFileName;
    if (fileName == null || fileName.isEmpty) return null;

    try {
      await photoItem.directory.create(recursive: true);

      return await ref.read(mediaDownloadsProvider).start(
            itemId: photoItem.id,
            url: buildServerUrl(ref, pathSegments: ['Items', photoItem.id, 'Download']),
            headers: Map<String, String>.from(user.credentials.header(ref)),
            path: path.join(photoItem.directory.path, fileName),
            title: fileName,
            wifiOnly: ref.read(clientSettingsProvider.select((value) => value.requireWifi)),
          );
    } catch (e) {
      log('Error syncing photo ${photoItem.id}: ${e.toString()}');
      return null;
    }
  }
}
