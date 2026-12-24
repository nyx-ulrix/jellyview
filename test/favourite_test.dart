import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/models/syncing/sync_settings_model.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/providers/user_provider.dart';

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() {
    ref.listen(userProvider, (_, __) {}); // like the real one
    return ConnectionState.wifi;
  }

  @override
  Future<void> recheckRoute() async {}
}

class _NoDownloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoDownloads() : super(SyncSettingsModel());

  @override
  Future<void> updateFavoriteItem(String? itemId, {required bool isFavorite, bool responseSuccessful = false}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(HttpServer, List<String>)> serve(String id) async {
    HttpOverrides.global = null;
    final calls = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      calls.add('${r.method} ${r.uri.path}');
      r.response
        ..headers.contentType = ContentType.json
        ..write(r.uri.path == '/System/Info/Public'
            ? '{"Id":"$id"}'
            : '{"IsFavorite":${r.method == 'POST'},"PlayCount":0,"PlaybackPositionTicks":0,"Played":false,"Key":"k","ItemId":"i1"}')
        ..close();
    });
    addTearDown(() => server.close(force: true));
    return (server, calls);
  }

  Future<ProviderContainer> app() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      connectivityStatusProvider.overrideWith(_Online.new),
      syncProvider.overrideWith((ref) => _NoDownloads()),
    ]);
    addTearDown(container.dispose);
    return container;
  }

  AccountModel account(String url, {String? local}) => AccountModel(
        name: 'a',
        id: 'u1',
        avatar: '',
        lastUsed: DateTime(2026),
        credentials: CredentialsModel.internal(token: 'T1', url: url, localUrl: local, serverId: 's1'),
      );

  test('the heart is saved on the server, both ways', () async {
    final (server, calls) = await serve('s1');
    final container = await app();
    final user = container.read(userProvider.notifier)..loginUser(account('http://127.0.0.1:${server.port}'));
    expect((await user.setAsFavorite(true, 'i1'))?.body?.isFavourite, isTrue);
    expect((await user.setAsFavorite(false, 'i1'))?.body?.isFavourite, isFalse);
    expect(calls, containsAllInOrder(['POST /UserFavoriteItems/i1', 'DELETE /UserFavoriteItems/i1']));
  });

  test('a heart the server does not take gives nothing back, so nothing fills in', () async {
    final container = await app();
    final user = container.read(userProvider.notifier)..loginUser(account('http://127.0.0.1:1'));
    expect(await user.setAsFavorite(true, 'i1'), isNull);
  });

  test('signing out tries the home address only when it is the same server', () async {
    for (final (id, asked) in [('s1', true), ('other', false)]) {
      final (home, calls) = await serve(id);
      final container = await app();
      final user = container.read(userProvider.notifier);
      final out = user.forceLogoutUser(account('http://127.0.0.1:1', local: 'http://127.0.0.1:${home.port}'));
      await (asked ? out : expectLater(out, throwsA(anything)));
      expect(calls.contains('POST /Sessions/Logout'), asked);
    }
  });
}
