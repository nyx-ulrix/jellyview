import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/playback/offline_playback_model.dart';
import 'package:fladder/models/settings/client_settings_model.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/incognito_mode_provider.dart';
import 'package:fladder/providers/service_provider.dart';
import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/sync/auto_sync_provider.dart';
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

final _requests = <http.Request>[];
final _items = <Map<String, dynamic>>[];

class _Service implements JellyService {
  @override
  final JellyfinOpenApi api = JellyfinOpenApi.create(
    baseUrl: Uri.parse('http://server'),
    httpClient: MockClient((request) async {
      _requests.add(request);
      return http.Response(jsonEncode({'Items': _items}), 200, headers: {'content-type': 'application/json'});
    }),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Api extends JellyApi {
  @override
  JellyService build() => _Service();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('downloads watched on any device leave this device, and only this device', () async {
    final folder = Directory.systemTemp.createTempSync('delete_watched_test');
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
    final downloaded = DateTime.utc(2026, 12, 20);

    Future<File> download(String id, String type, {String? parent}) async {
      final dir = Directory('${folder.path}/$id')..createSync();
      final item = SyncedItem(
          id: id, userId: 'me', parentId: parent, path: dir.path, videoFileName: '$id.mkv', userData: const UserData());
      item.dataFile.writeAsStringSync(jsonEncode({'Id': id, 'Name': id, 'Type': type}));
      if (type != 'Series') {
        item.videoFile
          ..writeAsStringSync('video')
          ..setLastModifiedSync(downloaded);
      }
      await downloads.updateItem(item);
      return item.videoFile;
    }

    void server(String id, String type, {required bool played, int day = 21, int position = 0}) => _items.add({
          'Id': id,
          'Type': type,
          'UserData': {
            'ItemId': id,
            'Key': id,
            'Played': played,
            'PlaybackPositionTicks': position,
            'LastPlayedDate': DateTime.utc(2026, 12, day).toIso8601String(),
          },
        });

    await download('show', 'Series');
    final watched = await download('watched', 'Episode', parent: 'show');
    final halfway = await download('halfway', 'Episode', parent: 'show');
    final again = await download('again', 'Episode', parent: 'show');
    final rewatching = await download('rewatching', 'Episode', parent: 'show');
    final unknown = await download('unknown', 'Episode', parent: 'show');
    final movie = await download('movie', 'Movie');
    server('watched', 'Episode', played: true);
    server('halfway', 'Episode', played: false, position: 5);
    server('again', 'Episode', played: true, day: 10); // seen before it was downloaded
    server('rewatching', 'Episode', played: true, position: 5);
    server('movie', 'Movie', played: true);
    await Future.delayed(const Duration(milliseconds: 400));
    final auto = container.read(Provider(AutoSync.new));

    // On unless switched off, also where the old default (off) was saved. Off: nothing is even asked.
    Map<String, dynamic> saved() => jsonDecode(jsonEncode(container.read(clientSettingsProvider).toJson()));
    final before = saved()
      ..remove('deleteWatchedDownloads')
      ..['autoDeleteWatched'] = false;
    expect(ClientSettingsModel.fromJson(before).autoDeleteWatched, isTrue);
    expect(container.read(clientSettingsProvider).autoDeleteWatched, isTrue);
    container.read(clientSettingsProvider.notifier).update((c) => c.copyWith(autoDeleteWatched: false));
    expect(ClientSettingsModel.fromJson(saved()).autoDeleteWatched, isFalse);
    await auto.deleteWatched();
    expect(_requests, isEmpty);
    expect(watched.existsSync(), isTrue);

    container.read(clientSettingsProvider.notifier).update((c) => c.copyWith(autoDeleteWatched: true));
    await auto.deleteWatched();
    expect(watched.existsSync(), isFalse);
    expect(movie.existsSync(), isFalse);
    expect(await downloads.getSyncedItem('movie'), isNull);
    for (final kept in [halfway, again, rewatching, unknown]) {
      expect(kept.existsSync(), isTrue, reason: kept.path);
    }

    // Ticked as watched elsewhere, which keeps the old date: it was downloaded unwatched, so it goes.
    (_items.firstWhere((e) => e['Id'] == 'halfway')['UserData'] as Map)
      ..['Played'] = true
      ..['PlaybackPositionTicks'] = 0
      ..['LastPlayedDate'] = DateTime.utc(2026, 12, 10).toIso8601String();
    await auto.deleteWatched();
    expect(halfway.existsSync(), isFalse);

    // Downloaded to watch again: kept, also after watching it again.
    (_items.firstWhere((e) => e['Id'] == 'again')['UserData'] as Map)['LastPlayedDate'] =
        DateTime.utc(2026, 12, 25).toIso8601String();
    await auto.deleteWatched();
    expect(again.existsSync(), isTrue);

    // Stopped halfway: a rewatch stays marked as watched and only its place moves; anything else is unwatched.
    container.read(incognitoModeProvider.notifier).state = false; // on in debug builds
    final ref = container.read(Provider((ref) => ref));
    Future<UserData?> stopHalfway(String id) async {
      final synced = (await downloads.getSyncedItem(id))!;
      final item = synced.itemModel!.copyWith(userData: const UserData(played: true));
      await OfflinePlaybackModel(syncedItem: synced, item: item, media: null)
          .playbackStopped(const Duration(minutes: 30), const Duration(hours: 1), ref);
      return (await downloads.getSyncedItem(id))?.userData;
    }

    final rewatched = await stopHalfway('again');
    expect(rewatched?.played, isTrue);
    expect(rewatched?.playBackPosition, const Duration(minutes: 30));
    expect((await stopHalfway('unknown'))?.played, isFalse);
    await auto.deleteWatched();
    expect(again.existsSync(), isTrue);

    // The server was only read, never changed.
    expect(_requests, isNotEmpty);
    expect(_requests.map((r) => r.method).toSet(), {'GET'});
  });
}
