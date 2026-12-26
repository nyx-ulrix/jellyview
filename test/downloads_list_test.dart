import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/service_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/providers/user_provider.dart';

class _Me extends User {
  @override
  AccountModel? build() => AccountModel(
      name: 'me', id: 'me', avatar: '', lastUsed: DateTime(2026), credentials: CredentialsModel.internal());
}

class _Wifi extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

/// Every call to the server just succeeds with nothing.
class _Service implements JellyService {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Api extends JellyApi {
  @override
  JellyService build() => _Service();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the downloads list follows its shows, their files and their episodes', () async {
    final folder = Directory.systemTemp.createTempSync('downloads_list_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => folder.path);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      userProvider.overrideWith(_Me.new),
      connectivityStatusProvider.overrideWith(_Wifi.new),
      jellyApiProvider.overrideWith(_Api.new),
      syncProvider.overrideWith((ref) => SyncNotifier(ref, folder)),
    ]);
    addTearDown(container.dispose);
    final downloads = container.read(syncProvider.notifier);

    SyncedItem item(String id, {String? parent}) {
      final dir = Directory('${folder.path}/$id')..createSync();
      final item = SyncedItem(id: id, userId: 'me', parentId: parent, path: dir.path, userData: const UserData());
      item.dataFile
          .writeAsStringSync(jsonEncode({'Id': id, 'Name': id, 'Type': parent == null ? 'Series' : 'Episode'}));
      return item;
    }

    List<String?> names() => container.read(syncProvider).items.map((e) => e.itemModel?.name).toList();
    Future<void> settle() => Future.delayed(const Duration(milliseconds: 400));

    final show = item('show');
    final episode = item('episode', parent: 'show');
    await settle();
    await downloads.updateItem(show);
    await downloads.updateItem(episode);
    await settle();
    expect(names(), ['show']);

    // A row on the downloads screen reads its episodes again only when its show is a new object.
    var changes = 0;
    container.listen(syncProvider.select((value) => value.items), (_, __) => changes++);
    await downloads.updateItem(item('episode 2', parent: 'show'));
    await settle();
    expect(changes, greaterThan(0));
    expect((await downloads.getNestedChildren(container.read(syncProvider).items.single)).length, 2);

    // Same row, new details on disk.
    show.dataFile.writeAsStringSync(jsonEncode({'Id': 'show', 'Name': 'renamed', 'Type': 'Series'}));
    await downloads.updateItem(episode);
    await settle();
    expect(names(), ['renamed']);

    await downloads.updateItem(show.copyWith(userData: const UserData(isFavourite: true)));
    await settle();
    expect(container.read(syncProvider).items.single.userData?.isFavourite, isTrue);

    await downloads.updateItem(item('another'));
    await settle();
    expect(names(), containsAll(['renamed', 'another']));
  });
}
