import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/sync/sync_provider_helpers.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/screens/shared/default_alert_dialog.dart';
import 'package:fladder/screens/syncing/show_downloads_screen.dart';
import 'package:fladder/screens/syncing/sync_widgets.dart';
import 'package:fladder/screens/syncing/widgets/download_row.dart';
import 'package:fladder/screens/syncing/widgets/sync_status_overlay.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/item_base_model/play_item_helpers.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/widgets/shared/app_icon.dart';

class SyncListItem extends ConsumerWidget {
  final SyncedItem syncedItem;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Ctrl+click starts picking downloads.
  final VoidCallback? onControlTap;
  const SyncListItem({
    this.selected = false,
    this.onTap,
    this.onLongPress,
    this.onControlTap,
    required this.syncedItem,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final baseItem = syncedItem.itemModel;
    final isShow = baseItem is SeriesModel;
    final isContainer = isDownloadContainer(baseItem);
    final nestedAsync = isContainer ? ref.watch(syncedNestedChildrenProvider(syncedItem)) : null;
    final nested = nestedAsync?.valueOrNull ?? <SyncedItem>[];
    final episodes = nested.where((e) => !isDownloadContainer(e.itemModel) && isRealDownload(ref, e)).toList();
    // A show with nothing downloaded or downloading (e.g. its last episode was deleted) isn't listed.
    if (isShow && nestedAsync?.hasValue == true && episodes.isEmpty) return const SizedBox.shrink();

    void open() {
      if (isContainer) {
        openDownloads(context, ref, syncedItem);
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
        await confirmDeleteDownload(context, ref, syncedItem);
        return false;
      },
      child: SyncStatusOverlay(
        syncedItem: syncedItem,
        child: DownloadRow(
          item: syncedItem,
          episodes: episodes,
          isContainer: isContainer,
          selected: selected,
          onTap: () =>
              HardwareKeyboard.instance.isControlPressed && onControlTap != null ? onControlTap!() : (onTap ?? open)(),
          onLongPress: onLongPress ?? () => openDownloads(context, ref, syncedItem),
        ),
      ),
    );
  }
}

/// Asks, then deletes [item] with everything downloaded under it. True once it is gone.
Future<bool> confirmDeleteDownload(BuildContext context, WidgetRef ref, SyncedItem item) async {
  final model = item.itemModel;
  if (model?.type == FladderItemType.playlist) return await _showPlaylistDeleteDialog(context, ref, item) ?? false;
  var confirmed = false;
  await showDefaultAlertDialog(
    context,
    context.localized.deleteItem(model?.detailedName(context.localized) ?? ''),
    context.localized.syncDeletePopupPermanent,
    (context) {
      confirmed = true;
      Navigator.of(context).pop();
    },
    context.localized.delete,
    (context) => Navigator.of(context).pop(),
    context.localized.cancel,
  );
  if (!confirmed || !context.mounted) return false;
  return ref.read(syncProvider.notifier).removeSync(context, item);
}

/// Shows a three-button dialog for deleting a synced playlist.
///
/// The user can cancel, keep linked tracks (delete only the playlist entry),
/// or remove linked tracks alongside the playlist entry.
Future<bool?> _showPlaylistDeleteDialog(
  BuildContext context,
  WidgetRef ref,
  SyncedItem item,
) {
  return showDialog<bool>(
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
              Navigator.of(dialogContext).pop(true);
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
              Navigator.of(dialogContext).pop(true);
              ref.read(syncProvider.notifier).removePlaylistSync(context, item, removeLinkedItems: true);
            },
            child: Text(localized.syncPlaylistRemoveTracks),
          ),
        ],
      );
    },
  );
}
