import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/season_model.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/sync/sync_provider_helpers.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/screens/syncing/sync_widgets.dart';
import 'package:fladder/screens/syncing/widgets/download_row.dart';
import 'package:fladder/util/item_base_model/play_item_helpers.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/widgets/shared/app_icon.dart';

/// A show's downloads, grouped by season: only seasons and episodes that are on the device or downloading.
/// Tapping an episode plays it (or opens its options while it is still downloading).
Future<void> openShowDownloads(BuildContext context, SyncedItem show) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ShowDownloadsScreen(show: show)),
    );

class ShowDownloadsScreen extends ConsumerWidget {
  final SyncedItem show;
  const ShowDownloadsScreen({required this.show, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nested = ref.watch(syncedNestedChildrenProvider(show)).valueOrNull ?? [];
    final episodes = nested.where((e) => e.itemModel is EpisodeModel && isRealDownload(ref, e)).toList();
    final seasons = nested.where((s) => s.itemModel is SeasonModel && seasonHasDownloads(ref, s, nested)).toList();
    final model = show.itemModel;

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop()},
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(title: Text(model?.name ?? '')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
            children: [
              for (final season in seasons) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
                  child: Text(season.itemModel?.name ?? '', style: Theme.of(context).textTheme.titleMedium),
                ),
                for (final episode in episodes.where((e) => e.parentId == season.id))
                  Consumer(builder: (context, ref, _) {
                    return DownloadRow(
                      item: episode,
                      onTap: () => episode.videoFile.existsSync()
                          ? episode.itemModel.play(context, ref)
                          : showDownloadOptions(context, ref, episode, ref.read(downloadTasksProvider(episode.id))),
                    );
                  }),
              ],
              if (episodes.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Text('Nothing downloaded from this show', textAlign: TextAlign.center),
                ),
              const SizedBox(height: 16),
              Center(
                child: OutlinedButton.icon(
                  onPressed: () => model?.navigateTo(context),
                  icon: const AppIcon(AppGlyph.download, size: 18),
                  label: Text('Download more ${context.localized.episode(2).toLowerCase()}'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
