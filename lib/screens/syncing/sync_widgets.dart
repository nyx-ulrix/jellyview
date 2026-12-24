import 'package:flutter/material.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/items/album_model.dart';
import 'package:fladder/models/items/artist_model.dart';
import 'package:fladder/models/items/audio_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/photos_model.dart';
import 'package:fladder/models/items/playlist_model.dart';
import 'package:fladder/models/items/season_model.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/models/syncing/download_stream.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/sync/sync_provider_helpers.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/widgets/shared/app_icon.dart';

class SyncLabel extends ConsumerWidget {
  final String? label;
  final TaskStatus status;
  const SyncLabel({this.label, required this.status, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Plain, quiet text (no coloured pill); only a failure stands out.
    return Text(
      label ?? status.name(context),
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: status == TaskStatus.failed
                ? Theme.of(context).colorScheme.error
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
    );
  }
}

class SyncProgressBar extends ConsumerWidget {
  final SyncedItem item;
  final DownloadStream task;
  const SyncProgressBar({required this.item, required this.task, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloadStatus = task.status;
    final downloadProgress = task.progress;
    final downloadSpeed = task.downloadSpeed;
    final downloadTask = task.task;

    if (!task.hasDownload) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IgnorePointer(
          child: Row(
            spacing: 8,
            children: [
              Text(downloadStatus.name(context)),
              if (downloadSpeed.isNotEmpty) Opacity(opacity: 0.45, child: Text("($downloadSpeed)")),
            ],
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Flexible(
              child: IgnorePointer(
                child: TweenAnimationBuilder(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                  tween: Tween<double>(
                    begin: 0,
                    end: downloadProgress.clamp(0.0, 1.0),
                  ),
                  builder: (context, value, child) => LinearProgressIndicator(
                    minHeight: 8,
                    value: value,
                    color: downloadStatus.color(context),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ),
            // Queued downloads have no progress yet (-1): no "-100%".
            if (downloadProgress >= 0)
              Text(
                "${(downloadProgress * 100).toStringAsFixed(0)}%",
                style: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.75)),
              ),
            // One control: stop. (Downloads have no pause; the system retries on its own after network drops.)
            if (downloadTask != null && !downloadStatus.isFinalState)
              IconButton(
                tooltip: 'Cancel download',
                onPressed: () => ref.read(syncProvider.notifier).deleteFullSyncFiles(item, downloadTask),
                icon: const AppIcon(AppGlyph.stop),
              ),
          ],
        ),
        const SizedBox(width: 6),
      ],
    );
  }
}

/// An episode the user really has: on the device or downloading. Older builds wrote rows for every episode
/// of a show without downloading them; those (and their seasons) shouldn't show in Synced items.
bool isRealDownload(WidgetRef ref, SyncedItem item) =>
    item.videoFile.existsSync() ||
    ref.watch(downloadTasksProvider(item.id).select((s) => s.task != null && !s.status.isFinalState));

/// Seasons in [nested] that have at least one real download.
bool seasonHasDownloads(WidgetRef ref, SyncedItem season, List<SyncedItem> nested) =>
    nested.any((e) => e.parentId == season.id && isRealDownload(ref, e));

class SyncSubtitle extends ConsumerWidget {
  final SyncedItem syncItem;
  final List<SyncedItem> children;
  const SyncSubtitle({
    required this.syncItem,
    this.children = const [],
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final baseItem = syncItem.itemModel;
    final syncStatus = ref
        .watch(syncDownloadStatusProvider(syncItem, children).select((value) => value?.status ?? TaskStatus.notFound));
    return Material(
      color: Colors.transparent,
      textStyle: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: syncStatus == TaskStatus.failed
              ? Theme.of(context).colorScheme.error
              : Theme.of(context).colorScheme.onSurfaceVariant),
      child: Padding(
        padding: EdgeInsets.zero,
        child: switch (baseItem) {
          SeasonModel _ => Builder(
              builder: (context) {
                final episodes = children.where((e) => e.itemModel is EpisodeModel && isRealDownload(ref, e)).length;
                return Text(
                  [
                    "${context.localized.episode(2)}: $episodes | ${context.localized.syncStatusSynced}: ${children.where((element) => element.videoFile.existsSync()).length}"
                  ].join('\n'),
                );
              },
            ),
          SeriesModel _ => Builder(
              builder: (context) {
                // Only seasons with an episode actually downloaded or downloading.
                final seasons =
                    children.where((s) => s.itemModel is SeasonModel && seasonHasDownloads(ref, s, children)).length;
                final episodes = children.where((e) => e.itemModel is EpisodeModel && isRealDownload(ref, e)).length;
                return Text(
                  [
                    "${context.localized.season(2)}: $seasons",
                    "${context.localized.episode(2)}: $episodes | ${context.localized.syncStatusSynced}: ${children.where((element) => element.videoFile.existsSync()).length}"
                  ].join('\n'),
                );
              },
            ),
          ArtistModel _ => Builder(
              builder: (context) {
                final itemBaseModels = children.map((e) => e.itemModel);
                final albums = itemBaseModels.whereType<AlbumModel>().length;
                final tracks = itemBaseModels.whereType<AudioModel>().length;
                final syncedTracks = children
                    .where((element) => element.itemModel is AudioModel && element.videoFile.existsSync())
                    .length;
                return Text(
                  [
                    '${context.localized.musicAlbum(2)}: $albums',
                    '${context.localized.audio(2)}: $tracks | ${context.localized.syncStatusSynced}: $syncedTracks',
                  ].join('\n'),
                );
              },
            ),
          AlbumModel _ => Builder(
              builder: (context) {
                final tracks = children.where((element) => element.itemModel is AudioModel).length;
                final syncedTracks = children
                    .where((element) => element.itemModel is AudioModel && element.videoFile.existsSync())
                    .length;
                return Text(
                  '${context.localized.audio(2)}: $tracks | ${context.localized.syncStatusSynced}: $syncedTracks',
                );
              },
            ),
          PlaylistModel _ => Builder(
              builder: (context) {
                final totalTracks = children.where((element) => element.itemModel is AudioModel).length;
                final syncedTracks = children
                    .where((element) => element.itemModel is AudioModel && element.videoFile.existsSync())
                    .length;
                return Text(
                  '${context.localized.audio(2)}: $totalTracks | ${context.localized.syncStatusSynced}: $syncedTracks',
                );
              },
            ),
          PhotoAlbumModel _ => Builder(
              builder: (context) {
                final photos = children.where((element) => element.itemModel is PhotoModel).toList();
                final syncedPhotos = photos.where((element) => element.videoFile.existsSync()).length;
                return Text(
                  '${context.localized.mediaTypePhoto(2)}: ${photos.length} | ${context.localized.syncStatusSynced}: $syncedPhotos',
                );
              },
            ),
          _ => Text(syncStatus.name(context)),
        },
      ),
    );
  }
}
