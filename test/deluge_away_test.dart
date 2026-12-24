import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/providers/deluge_provider.dart';

void main() {
  late HttpServer home, away;
  late List<String> homeLog, awayLog;

  Future<HttpServer> serve(List<String> log) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      log.add('${r.method} ${r.uri.path} ${r.headers.value('authorization') ?? '-'}');
      await r.drain<void>();
      r.response
        ..write(jsonEncode({'ok': true}))
        ..close();
    });
    return server;
  }

  setUp(() async {
    home = await serve(homeLog = []);
    away = await serve(awayLog = []);
  });
  tearDown(() async {
    await home.close(force: true);
    await away.close(force: true);
  });

  DelugeApi api() =>
      DelugeApi('http://127.0.0.1:${home.port}', away: 'http://127.0.0.1:${away.port}', token: () => 'T');

  test('at home nothing goes to the gate and no token is sent', () async {
    await api().post('/api/pause', {'on': true});
    expect(homeLog, ['GET /api/site -', 'POST /api/pause -']);
    expect(awayLog, isEmpty);
  });

  test('away: the request goes to the gate once, with the token', () async {
    final a = api();
    await home.close(force: true);
    await a.post('/api/pause', {'on': true});
    await a.upload('a.srt', 3, Stream.value([1, 2, 3]));
    expect(awayLog, ['POST /api/pause MediaBrowser Token="T"', 'PUT /api/upload MediaBrowser Token="T"']);
  });

  test('liked shows: the gate never gets a sign-in saved for the home address only', () async {
    final (homePort, awayPort) = (home.port, away.port);
    DelugeApi link(String gateToken) => DelugeApi('http://127.0.0.1:$homePort',
        away: 'http://127.0.0.1:$awayPort', token: () => gateToken, homeToken: () => 'HOME');
    await link('').linkJellyfin('u');
    expect(homeLog, ['GET /api/site -', 'POST /api/jellyfin-link -']);
    await home.close(force: true);
    await link('').linkJellyfin('u');
    expect(awayLog, isEmpty);
    await link('GATE').linkJellyfin('u');
    expect(awayLog, ['POST /api/jellyfin-link MediaBrowser Token="GATE"']);
  });

  test('without a gate address nothing changes', () async {
    await DelugeApi('http://127.0.0.1:${home.port}', token: () => 'T').get('/api/queue');
    expect(homeLog, ['GET /api/queue -']);
  });

  test('the token is only ever sent over https', () {
    expect(isSafeAwayUrl('https://gate.example.net'), isTrue);
    expect(isSafeAwayUrl('http://gate.example.net'), isFalse);
    expect(isSafeAwayUrl('https://user@gate.example.net'), isFalse);
    expect(isSafeAwayUrl('gate.example.net'), isFalse);
  });
}
