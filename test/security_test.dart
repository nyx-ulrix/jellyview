import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/services/local_network_permission.dart';
import 'package:fladder/screens/shared/media/expanding_text.dart';
import 'package:fladder/util/app_log.dart';
import 'package:fladder/util/deep_link_helper.dart';
import 'package:fladder/util/update_checker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('tokens, passwords and queries never reach the log', () {
    const token = '0123456789abcdef0123456789abcdef';
    for (final line in [
      'retry http://h:8096/Videos/1/stream?static=true&ApiKey=$token now',
      'failed /videos/x/master.m3u8?api_key=$token&a=1',
      'Authorization: MediaBrowser Token="$token", Client="JellyView"',
      'Ignoring jellyview://login?authLink=$token',
      '{"password": "$token", "user": "x"}',
      'https://me:$token@host/path',
    ]) {
      expect(withoutSecrets(line), isNot(contains(token)), reason: line);
    }
    expect(withoutSecrets('x- 404 GET http://h:8096/Items/1?a=b end'), 'x- 404 GET http://h:8096/Items/1?... end');
  });

  test('long lines are cut before the search, and a quoted password goes whole', () {
    final watch = Stopwatch()..start();
    expect(withoutSecrets('a' * 200000).length, lessThan(3000));
    expect(watch.elapsedMilliseconds, lessThan(500));
    expect(withoutSecrets('{"password": "two words", "x": 1}'), isNot(contains('words')));
  });

  test('an overview is shown as words only', () {
    expect(
      overviewText('A <b>bold</b> &amp; good<br>tale<div style="background-image:url(file://host/share)">.</div>'
          '<video src="http://x/v.mp4"></video><img src="http://x/i.png"><script>x()</script>'),
      'A bold & good\ntale.',
    );
  });

  test('signing out ends the session on the server', () async {
    HttpOverrides.global = null;
    final calls = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      calls.add('${r.method} ${r.uri.path} ${r.headers.value('authorization')?.contains('Token="T1"')}');
      r.response
        ..statusCode = 204
        ..close();
    });
    final account = AccountModel(
      name: 'a',
      id: 'u1',
      avatar: '',
      lastUsed: DateTime(2026),
      credentials: CredentialsModel.internal(token: 'T1', url: 'http://127.0.0.1:${server.port}', serverId: 's1'),
    );
    SharedPreferences.setMockInitialValues({
      'loginCredentialsKey': [jsonEncode(account)],
    });
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(prefs)]);
    addTearDown(container.dispose);
    await container.read(sharedUtilityProvider).removeAccount(account);
    expect(calls, ['POST /Sessions/Logout true']);
    expect(container.read(sharedUtilityProvider).getAccounts(), isEmpty);
    await server.close(force: true);
  });

  test('the dashboard gets the sign-in only over https and only with a token meant for it', () async {
    HttpOverrides.global = null;
    var calls = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      calls++;
      r.response
        ..write('{}')
        ..close();
    });
    await DelugeApi('http://localhost:${server.port}', token: () => 'T').linkJellyfin('u');
    await DelugeApi('http://127.0.0.1:${server.port}', token: () => '').linkJellyfin('u');
    expect(calls, 0);
    await server.close(force: true);
  });

  test('links only open real item ids', () {
    expect(DeepLinkTarget.parse(Uri.parse('jellyview://details?id=../../Users')), isNull);
    expect(DeepLinkTarget.parse(Uri.parse('jellyview://details?id=0123456789abcdef0123456789abcdef')), isNotNull);
  });

  test('no silent fall back to http outside the home network', () async {
    Future<String?> onlyHttp(String url) async => url.startsWith('http://') ? url : null;
    expect((await probeAndNormalizeUrl('media.example.com', onlyHttp)).url, 'https://media.example.com');
    expect((await probeAndNormalizeUrl('192.168.1.5:8096', onlyHttp)).url, 'http://192.168.1.5:8096');
    expect(isLocalNetworkUrl('http://fdexample.com'), isFalse);
    expect(isLocalNetworkUrl('http://[fd12::1]'), isTrue);
  });

  test('an update that is not the released file is never started', () async {
    final file = File('${(await Directory.systemTemp.createTemp('update')).path}/x.exe')..writeAsStringSync('abc');
    addTearDown(() => file.parent.delete(recursive: true));
    await expectLater(openInstaller(file, null), throwsException);
    await expectLater(openInstaller(file, '00'), throwsException);
    await expectLater(downloadUpdate('https://github.com/other/repo/x.exe', (_, __) {}), throwsFormatException);
  });
}
