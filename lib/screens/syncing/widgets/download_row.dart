import 'package:flutter/material.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/images_models.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/models/syncing/download_stream.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/screens/shared/default_alert_dialog.dart';
import 'package:fladder/util/fladder_image.dart';
import 'package:fladder/util/humanize_duration.dart';
import 'package:fladder/util/item_base_model/play_item_helpers.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/util/size_formatting.dart';
import 'package:fladder/widgets/shared/app_icon.dart';

/// One row of the Downloads list, in the style of a streaming app's downloads page: 16:9 artwork, the title,
/// one quiet detail line ("2h 16m · 2.1 GB"), a thin bar while downloading and a single status icon.
/// [episodes] are a show's downloaded (or downloading) episodes; empty for a movie or an episode row.
class DownloadRow extends ConsumerWidget {
  final SyncedItem item;
  final List<SyncedItem> episodes;
  final bool isContainer;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  const DownloadRow({
    required this.item,
    required this.onTap,
    this.episodes = const [],
    this.isContainer = false,
    this.selected = false,
    this.onLongPress,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final model = item.itemModel;
    final stream = _combinedStream(ref);
    final hasFile = !isContainer && item.videoFile.existsSync();
    final busy = stream.task != null && !stream.status.isFinalState;
    final progress = stream.progress.clamp(0.0, 1.0);

    final title = switch (model) {
      EpisodeModel e => '${e.episode}. ${e.name}',
      _ => model?.detailedName(context.localized) ?? model?.name ?? '',
    };
    final size = isContainer ? episodes.fold<int>(0, (sum, e) => sum + (e.fileSize ?? 0)) : (item.fileSize ?? 0);
    final details = [
      if (isContainer)
        '${episodes.length} ${model is SeriesModel ? 'episode' : 'item'}${episodes.length == 1 ? '' : 's'}',
      if (!isContainer) model?.overview.runTime.humanize,
      if (size > 0) size.byteFormat,
    ].nonNulls.join(' · ');
    final failed = !isContainer && !hasFile && stream.status == TaskStatus.failed;
    final statusLine = failed
        ? 'Download failed'
        : !busy
            ? details
            : switch (stream.status) {
                TaskStatus.running => 'Downloading · ${(progress * 100).round()}%',
                // Downloads only pause on their own: Wi-Fi-only with no Wi-Fi, or no connection.
                TaskStatus.paused => 'Waiting for Wi-Fi · ${(progress * 100).round()}%',
                TaskStatus.waitingToRetry => 'Waiting for network',
                _ => 'Queued',
              };

    return Material(
      color: selected ? scheme.primaryContainer.withValues(alpha: 0.35) : Colors.transparent,
      borderRadius: BorderRadius.circular(4),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Row(
            spacing: 14,
            children: [
              SizedBox(
                width: MediaQuery.sizeOf(context).width < 600 ? 136 : 188,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        FladderImage(image: _artwork(item), fit: BoxFit.cover),
                        if (hasFile)
                          Center(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.45),
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white70),
                              ),
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: AppIcon(AppGlyph.play, color: Colors.white, size: 18),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                    if (statusLine.isNotEmpty)
                      Text(statusLine,
                          style: text.bodySmall?.copyWith(color: failed ? scheme.error : scheme.onSurfaceVariant)),
                    if (busy && !isContainer)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          minHeight: 3,
                          value: stream.status == TaskStatus.running ? progress : null,
                          backgroundColor: scheme.onSurface.withValues(alpha: 0.12),
                        ),
                      ),
                  ],
                ),
              ),
              if (isContainer)
                Icon(IconsaxPlusLinear.arrow_right_3, color: scheme.onSurfaceVariant)
              else if (failed)
                IconButton(
                  tooltip: 'Retry download',
                  onPressed: () => ref.read(syncProvider.notifier).syncSyncedItem(context, item),
                  icon: AppIcon(AppGlyph.retry, color: scheme.error),
                )
              else
                IconButton(
                  tooltip: busy ? 'Cancel download' : 'Download options',
                  onPressed: () => busy
                      ? confirmCancelDownload(context, ref, item)
                      : showDownloadOptions(context, ref, item, stream),
                  icon: _StatusIcon(hasFile: hasFile, stream: stream),
                ),
            ],
          ),
        ),
      ),
    );
  }

  DownloadStream _combinedStream(WidgetRef ref) {
    if (!isContainer) return ref.watch(downloadTasksProvider(item.id));
    // A show: "busy" if any of its episodes is, progress averaged over the busy ones.
    final streams = episodes.map((e) => ref.watch(downloadTasksProvider(e.id))).where((s) => s.task != null).toList();
    if (streams.isEmpty) return DownloadStream.empty();
    final avg = streams.fold<double>(0, (sum, s) => sum + s.progress.clamp(0.0, 1.0)) / streams.length;
    return streams.first.copyWith(
        progress: avg, status: streams.any((s) => s.status == TaskStatus.running) ? TaskStatus.running : null);
  }

  static ImageData? _artwork(SyncedItem item) {
    final images = item.images;
    return switch (item.itemModel) {
      EpisodeModel _ => images?.primary ?? images?.backDrop?.firstOrNull,
      _ => images?.backDrop?.firstOrNull ?? images?.primary,
    };
  }
}

class _StatusIcon extends StatelessWidget {
  final bool hasFile;
  final DownloadStream stream;
  const _StatusIcon({required this.hasFile, required this.stream});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (hasFile) return AppIcon(AppGlyph.check, color: scheme.secondary);
    if (stream.task == null || stream.status.isFinalState) {
      return stream.status == TaskStatus.failed
          ? Icon(IconsaxPlusLinear.danger, color: scheme.error)
          : AppIcon(AppGlyph.download, color: scheme.onSurfaceVariant);
    }
    final running = stream.status == TaskStatus.running;
    return SizedBox.square(
      dimension: 26,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CircularProgressIndicator(
            strokeWidth: 2.5,
            value: running ? stream.progress.clamp(0.0, 1.0) : (stream.status == TaskStatus.paused ? 0 : null),
            backgroundColor: scheme.onSurface.withValues(alpha: 0.12),
          ),
          AppIcon(stream.status == TaskStatus.paused ? AppGlyph.pause : AppGlyph.download,
              size: 12, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

Future<void> _removeDownload(BuildContext context, WidgetRef ref, SyncedItem item) async {
  final sync = ref.read(syncProvider.notifier);
  if (item.parentId == null) {
    await sync.removeSync(context, item);
  } else {
    await sync.deleteFullSyncFiles(item, ref.read(downloadTasksProvider(item.id)).task);
  }
}

/// Asks, then stops this one download; the rest of the season keeps going.
Future<void> confirmCancelDownload(BuildContext context, WidgetRef ref, SyncedItem item) => showDefaultAlertDialog(
      context,
      'Cancel this download?',
      item.itemModel?.detailedName(context.localized) ?? item.itemModel?.name,
      (dialogContext) async {
        Navigator.of(dialogContext).pop();
        // It may have finished while the question was open: keep a finished file.
        if (item.videoFile.existsSync() || !context.mounted) return;
        await _removeDownload(context, ref, item);
      },
      'Cancel download',
      (dialogContext) => Navigator.of(dialogContext).pop(),
      'Keep downloading',
    );

/// Options for one downloaded (or downloading) title: play, details, cancel or delete.
Future<void> showDownloadOptions(BuildContext context, WidgetRef ref, SyncedItem item, DownloadStream stream) {
  final model = item.itemModel;
  final hasFile = item.videoFile.existsSync();
  final task = stream.task;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              model?.detailedName(context.localized) ?? model?.name ?? '',
              style: Theme.of(sheetContext).textTheme.titleMedium,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (hasFile)
            ListTile(
              autofocus: true,
              leading: const AppIcon(AppGlyph.play),
              title: const Text('Play'),
              onTap: () {
                Navigator.pop(sheetContext);
                model.play(context, ref);
              },
            ),
          // Not on the device and not downloading (stopped, failed, or cleared): start it again.
          if (!hasFile && (task == null || stream.status.isFinalState))
            ListTile(
              autofocus: true,
              leading: const AppIcon(AppGlyph.download),
              title: Text(stream.status == TaskStatus.failed ? 'Retry download' : 'Download'),
              onTap: () {
                Navigator.pop(sheetContext);
                ref.read(syncProvider.notifier).syncSyncedItem(context, item);
              },
            ),
          ListTile(
            leading: const Icon(IconsaxPlusLinear.info_circle),
            title: const Text('Details'),
            onTap: () {
              Navigator.pop(sheetContext);
              model?.navigateTo(context);
            },
          ),
          ListTile(
            leading: AppIcon(AppGlyph.trash, color: Theme.of(sheetContext).colorScheme.error),
            title: Text(hasFile ? 'Delete download' : 'Cancel download'),
            onTap: () async {
              Navigator.pop(sheetContext);
              await _removeDownload(context, ref, item);
            },
          ),
        ],
      ),
    ),
  );
}
