import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/models/playback/direct_playback_model.dart';
import 'package:fladder/models/playback/offline_playback_model.dart';
import 'package:fladder/models/syncing/database_item.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/wrappers/media_control_wrapper.dart';
import 'package:fladder/wrappers/players/player_states.dart';

import 'next_episode_at_end_test.dart' show episode;

class _Me extends User {
  @override
  AccountModel? build() => AccountModel(
      name: 'me', id: 'me', avatar: '', lastUsed: DateTime(2026), credentials: CredentialsModel.internal());
}

void main() {
  test('a write to one download does not wake the others, and clearing keeps the database usable', () async {
    final container = ProviderContainer(overrides: [userProvider.overrideWith(_Me.new)]);
    addTearDown(container.dispose);
    late AppDatabase db;
    container.read(Provider((ref) => db = AppDatabase(ref, NativeDatabase.memory())));
    addTearDown(db.close);
    SyncedItem item(String id, {bool unsynced = false}) => SyncedItem(
        id: id,
        userId: 'me',
        path: '${Directory.systemTemp.path}/none-$id',
        videoFileName: '$id.mkv',
        unSyncedData: unsynced);
    await db.insertMultipleEntries([item('a'), item('b')]);
    var seen = 0;
    final watching = db.watchItem('a').listen((_) => seen++);
    addTearDown(watching.cancel);
    await pumpEventQueue();
    expect(seen, 1);
    await db.insertItem(item('b', unsynced: true));
    await pumpEventQueue();
    expect(seen, 1);
    expect((await db.getUnsyncedItems.get()).map((e) => e.id), ['b']);
    expect((await db.getMediaPaths()).keys, containsAll(['a', 'b']));
    await db.clearDatabase();
    await db.insertItem(item('c'));
    expect((await db.getAllItems.get()).map((e) => e.id), ['c']);

    // Prepared under another account, which was switched away from meanwhile.
    final theirs = item('d').copyWith(userId: 'them');
    await db.insertItem(theirs);
    await db.insertMultipleEntries([theirs, item('e')]);
    expect((await db.getAllItems.get()).map((e) => e.id), ['c', 'e']);
  });

  test('a stream that stops halfway is a drop; the end of the video and a downloaded file are not', () {
    final model = DirectPlaybackModel(item: episode(1), media: null, playbackInfo: null);
    PlayerState ended(int minutes) =>
        PlayerState(completed: true, position: Duration(minutes: minutes), duration: const Duration(minutes: 40));
    bool dropped(int minutes) => MediaControlsWrapper.droppedStream(model, ended(minutes), Duration.zero);
    expect(dropped(20), isTrue);
    expect(dropped(39), isFalse);
    expect(dropped(0), isFalse);
    expect(
        MediaControlsWrapper.droppedStream(
            OfflinePlaybackModel(item: episode(1), media: null, syncedItem: SyncedItem(id: 'x', userId: 'me')),
            ended(20),
            Duration.zero),
        isFalse);
  });
}
