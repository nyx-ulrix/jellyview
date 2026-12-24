import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/sync/sync_provider_helpers.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/screens/shared/default_alert_dialog.dart';
import 'package:fladder/screens/syncing/show_downloads_screen.dart';
import 'package:fladder/screens/syncing/sync_item_details.dart';
import 'package:fladder/screens/syncing/sync_widgets.dart';
import 'package:fladder/screens/syncing/widgets/download_row.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/item_base_model/play_item_helpers.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/widgets/shared/app_icon.dart';

class SyncListItem extends ConsumerWidget {
  final SyncedItem syncedItem;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  const SyncListItem({
    this.selected = false,
    this.onTap,
    this.onLongPress,
    required this.syncedItem,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final baseItem = syncedItem.itemModel;
    final isShow = baseItem is SeriesModel;
    final nestedAsync = isShow ? ref.watch(syncedNestedChildrenProvider(syncedItem)) : null;
    final nested = nestedAsync?.valueOrNull ?? <SyncedItem>[];
    final episodes = nested.where((e) => e.itemModel is EpisodeModel && isRealDownload(ref, e)).toList();
    // A show with nothing downloaded or downloading (e.g. its last episode was deleted) isn't listed.
    if (isShow && nestedAsync?.hasValue == true && episodes.isEmpty) return const SizedBox.shrink();

    void open() {
      if (isShow) {
        openShowDownloads(context, syncedItem);
      } else if (syncedItem.videoFile.existsSync()) {
        baseItem.play(context, ref);
      } else {
        showDownloadOptions(context, ref, syncedItem, ref.read(downloadTasksProvider(syncedItem.id)));
      }
    }

    return Dismissible(
      key: Key(syncedItem.id),
      background: Container(
        color: Theme.of(context).colorScheme.errorContainer,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.all(16),
        child: const AppIcon(AppGlyph.trash),
      ),
      direction: DismissDirection.startToEnd,
      confirmDismiss: (direction) async {
        if (baseItem?.type == FladderItemType.playlist) {
          await _showPlaylistDeleteDialog(context, ref, syncedItem);
        } else {
          await showDefaultAlertDialog(
              context,
              context.localized.deleteItem(baseItem?.detailedName(context.localized) ?? ""),
              context.localized.syncDeletePopupPermanent,
              (context) async {
                ref.read(syncProvider.notifier).removeSync(context, syncedItem);
                Navigator.of(context).pop();
                return true;
              },
              context.localized.delete,
              (context) async {
                Navigator.of(context).pop();
              },
              context.localized.cancel);
        }
        return false;
      },
      child: DownloadRow(
        item: syncedItem,
        episodes: episodes,
        isContainer: isShow,
        selected: selected,
        onTap: onTap ?? open,
        onLongPress: onLongPress ?? () => showSyncItemDetails(context, syncedItem, ref),
      ),
    );
  }
}

/// Shows a three-button dialog for deleting a synced playlist.
///
/// The user can cancel, keep linked tracks (delete only the playlist entry),
/// or remove linked tracks alongside the playlist entry.
Future<void> _showPlaylistDeleteDialog(
  BuildContext context,
  WidgetRef ref,
  SyncedItem item,
) {
  return showDialog(
    context: context,
    builder: (dialogContext) {
      final localized = context.localized;
      return AlertDialog(
        title: Text(localized.syncPlaylistDeleteTitle),
        content: Text(localized.syncPlaylistDeleteContent),
        actions: [
          Consumer(
            builder: (context, ref, _) => ElevatedButton(
              autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(localized.cancel),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              ref.read(syncProvider.notifier).removePlaylistSync(context, item, removeLinkedItems: false);
            },
            child: Text(localized.syncPlaylistKeepTracks),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.errorContainer,
              foregroundColor: Theme.of(context).colorScheme.onErrorContainer,
            ),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              ref.read(syncProvider.notifier).removePlaylistSync(context, item, removeLinkedItems: true);
            },
            child: Text(localized.syncPlaylistRemoveTracks),
          ),
        ],
      );
    },
  );
}
