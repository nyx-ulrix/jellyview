import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/sync_provider.dart';

/// An episode the user really has: on the device, downloading, or failed (so it can be retried). Older builds wrote rows for every episode
/// of a show without downloading them; those (and their seasons) shouldn't show in Synced items.
bool isRealDownload(WidgetRef ref, SyncedItem item) =>
    item.videoFile.existsSync() ||
    ref.watch(downloadTasksProvider(item.id)
        .select((s) => (s.task != null && !s.status.isFinalState) || s.status == TaskStatus.failed));
