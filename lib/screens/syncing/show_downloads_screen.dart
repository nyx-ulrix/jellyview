import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/album_model.dart';
import 'package:fladder/models/items/artist_model.dart';
import 'package:fladder/models/items/photos_model.dart';
import 'package:fladder/models/items/playlist_model.dart';
import 'package:fladder/models/items/season_model.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/sync/sync_provider_helpers.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/screens/syncing/sync_list_item.dart';
import 'package:fladder/screens/syncing/sync_widgets.dart';
import 'package:fladder/screens/syncing/widgets/download_row.dart';
import 'package:fladder/screens/syncing/widgets/sync_options_button.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/item_base_model/play_item_helpers.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/util/refresh_state.dart';
import 'package:fladder/util/size_formatting.dart';
import 'package:fladder/widgets/shared/app_icon.dart';
import 'package:fladder/widgets/shared/pull_to_refresh.dart';

/// Titles made of other downloads: they have no file of their own.
bool isDownloadContainer(ItemBaseModel? model) =>
    model is SeriesModel ||
    model is SeasonModel ||
    model is AlbumModel ||
    model is ArtistModel ||
    model is PlaylistModel ||
    model is PhotoAlbumModel;

/// Opens the download page of the title [item] belongs to: the show for an episode or season, the album for a track.
Future<void> openDownloads(BuildContext context, WidgetRef ref, SyncedItem item) async {
  final sync = ref.read(syncProvider.notifier);
  var root = item;
  while (root.parentId != null && root.itemModel is! AlbumModel) {
    final parent = await sync.getSyncedItem(root.parentId);
    if (parent == null) break;
    root = parent;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ShowDownloadsScreen(show: root)));
  if (context.mounted) await context.refreshData();
}

/// Everything downloaded or downloading from one title (a show, movie, album, playlist...), grouped by season or album.
/// Tapping a row plays it, or opens its options while it is still downloading.
class ShowDownloadsScreen extends ConsumerWidget {
  final SyncedItem show;
  const ShowDownloadsScreen({required this.show, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = show.itemModel;
    final nested = ref.watch(syncedNestedChildrenProvider(show)).valueOrNull ?? <SyncedItem>[];
    final files = [
      if (!isDownloadContainer(model)) show,
      ...nested.where((e) => !isDownloadContainer(e.itemModel) && isRealDownload(ref, e)),
    ];
    final groups =
        nested.where((g) => isDownloadContainer(g.itemModel) && files.any((e) => e.parentId == g.id)).toList();
    final grouped = groups.map((g) => g.id).toSet();
    final size = files.fold<int>(0, (sum, e) => sum + (e.fileSize ?? 0));

    Widget row(SyncedItem item) => DownloadRow(
          key: ValueKey(item.id),
          item: item,
          onTap: () {
            if (!item.videoFile.existsSync()) {
              showDownloadOptions(context, ref, item, ref.read(downloadTasksProvider(item.id)));
            } else if (item.itemModel is PhotoModel) {
              item.itemModel?.navigateTo(context);
            } else {
              item.itemModel.play(context, ref);
            }
          },
        );

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop()},
      child: Focus(
        autofocus: true,
        child: PullToRefresh(
          refreshOnStart: false,
          onRefresh: () async {
            await ref.read(syncProvider.notifier).refreshSyncItem(show);
            ref.invalidate(syncedNestedChildrenProvider(show));
          },
          child: (context) => Padding(
            padding: EdgeInsetsDirectional.only(start: AdaptiveLayout.of(context).sideBarWidth),
            child: Scaffold(
              appBar: AppBar(
                title: Text(model?.name ?? '', overflow: TextOverflow.ellipsis),
                actions: [
                  IconButton(
                    tooltip: 'Delete everything from ${model?.name ?? 'this title'}',
                    onPressed: () async {
                      final deleted = await confirmDeleteDownload(context, ref, show);
                      if (deleted && context.mounted) Navigator.of(context).pop();
                    },
                    icon: const AppIcon(AppGlyph.trash),
                  ),
                  SyncOptionsButton(syncedItem: show, children: nested),
                ],
              ),
              body: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24) + MediaQuery.paddingOf(context).copyWith(top: 0),
                children: [
                  if (files.length > 1 || size > 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                      child: Text(
                        [
                          '${files.length} ${files.length == 1 ? 'download' : 'downloads'}',
                          if (size > 0) size.byteFormat,
                        ].nonNulls.join(' · '),
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ...files.where((e) => !grouped.contains(e.parentId)).map(row),
                  for (final group in groups) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 0, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(group.itemModel?.name ?? '', style: Theme.of(context).textTheme.titleMedium),
                          ),
                          SyncOptionsButton(
                            syncedItem: group,
                            children: nested.where((e) => e.parentId == group.id).toList(),
                          ),
                        ],
                      ),
                    ),
                    ...files.where((e) => e.parentId == group.id).map(row),
                  ],
                  if (files.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Text('Nothing downloaded from this title', textAlign: TextAlign.center),
                    ),
                  if (model is SeriesModel)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Center(
                        child: OutlinedButton.icon(
                          onPressed: () => model.navigateTo(context),
                          icon: const AppIcon(AppGlyph.download, size: 18),
                          label: Text('Download more ${context.localized.episode(2).toLowerCase()}'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
