import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/screens/deluge/library_tools.dart';

Map<String, dynamic> ep(int s, int e) => {'id': s * 100 + e, 's': s, 'e': e};

final show = <String, dynamic>{
  'id': 7,
  'runtime': 60,
  'size': 20e9,
  'have': 10,
  'haveOn': 10,
  'airedOn': 14,
  'lowres': 3,
  'below4k': 5,
  'queued': 2,
  'seasons': [
    {'n': 1, 'have': 10, 'aired': 10, 'on': true, 'missing': <int>[], 'queued': 0},
    {
      'n': 2,
      'have': 0,
      'aired': 4,
      'on': true,
      'missing': [1, 2, 3, 4],
      'queued': 2
    },
    {
      'n': 3,
      'have': 5,
      'aired': 8,
      'on': false,
      'missing': [1, 2, 7],
      'queued': 0
    },
  ],
};

void main() {
  test('guessEpisode reads the episode out of a file name', () {
    final eps = [ep(1, 1), ep(1, 5), ep(2, 5), ep(2, 14), ep(0, 14)];
    int? id(String name) => guessEpisode(name, eps)?['id'] as int?;
    expect(id('Show.S02E05.1080p.mkv'), 205);
    expect(id('show s2 e5.srt'), 205);
    expect(id('Show S1 - 05.mkv'), 105);
    expect(id('Show 2x14.mp4'), 214);
    expect(id('Show - 14.mkv'), 214, reason: 'specials are not counted');
    expect(id('Show - 05.mkv'), null, reason: 'two seasons have an episode 5');
    expect(id('Show.S09E09.mkv'), null);
    expect(id('Show 1080p.mkv'), null);
  });

  test('size estimate matches the dashboard', () {
    SizeEstimate of(String what, {int? season}) => libEstimate('show', show, what, season: season);
    expect(of('missing').total, 4 * 2e9, reason: 'what its files really weigh');
    expect(of('missing', season: 2).count, 4);
    expect(of('upgrade').total, closeTo(3 * 2.7e9, 1));
    expect(of('upgrade4k').total, closeTo(5 * 2.7e9 * 2.5, 1));
    expect(libEstimate('show', {...show, 'have': 0, 'size': 0, 'runtime': 0}, 'missing').each, closeTo(1.35e9, 1));
    expect(libEstimate('movie', {'runtime': 0}, 'missing').total, closeTo(7.2e9, 1));
    // English dub: episodes that are here without English audio are fetched again.
    final undubbed = {...show, 'dub': false, 'dubNeed': 5};
    final missing = libEstimate('show', undubbed, 'missing').count;
    expect(libEstimate('show', undubbed, 'dub').count, missing + 5);
    expect(libEstimate('show', {...undubbed, 'dub': true}, 'missing').count, missing + 5);
    expect(libEstimate('movie', {'runtime': 10}, 'upgrade4k').total, closeTo(5e9, 1));
    expect(seasonsEstimate(show, {2, 3}).count, 7);
  });

  test('wording', () {
    expect(ranges('E', [1, 2, 3, 7]), 'E01–E03, E07');
    expect(missingText(show), 'S02 all 4');
    expect(gb(1.5e12), '1.50 TB');
    expect(fileSize(40e3), '40 KB');
    expect(plural(1, 'episode'), '1 episode');
  });

  test('jobOf prefers a started search, then what is downloading anyway', () {
    final jobs = {
      'show:7:missing:2': {'state': 'failed', 'text': 'Nothing found'}
    };
    expect(jobOf(jobs, 'show', show, 'missing', 2)?['state'], 'failed');
    expect(jobOf(jobs, 'show', show, 'missing')?['text'], 'Downloading 2');
    expect(jobOf({}, 'show', show, 'missing', 1), null);
    expect(jobOf({}, 'show', show, 'upgrade'), null);
  });

  group('DelugeApi.upload', () {
    late HttpServer server;
    late DelugeApi api;
    const chunk = 64 * 1024, chunks = 320; // 20 MB
    Stream<List<int>> bytes() => Stream.fromIterable(Iterable.generate(chunks, (_) => List.filled(chunk, 1)));

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      api = DelugeApi('http://127.0.0.1:${server.port}');
    });
    tearDown(() => server.close(force: true));

    test('streams the file and reports progress', () async {
      var got = 0;
      late HttpRequest seen;
      server.listen((req) async {
        seen = req;
        await for (final part in req) {
          got += part.length;
        }
        req.response.write('{"id": "abc", "type": "mkv"}');
        await req.response.close();
      });
      final progress = <double>[];
      final res = await api.upload('My file.mkv', chunk * chunks, bytes(), onProgress: progress.add);
      expect(res['id'], 'abc');
      expect(got, chunk * chunks);
      expect(seen.method, 'PUT');
      expect(seen.uri.queryParameters['name'], 'My file.mkv');
      expect(seen.headers.value('X-Requested-With'), 'get');
      expect(seen.contentLength, chunk * chunks);
      expect(progress.length, chunks);
      expect(progress.last, 1);
    });

    // Like server.py: answers without reading the rest, then closes the connection.
    test('a refusal before the end fails instead of hanging', () async {
      await server.close(force: true);
      final raw = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      raw.listen((socket) {
        late StreamSubscription sub;
        sub = socket.listen((_) async {
          await sub.cancel();
          const body = '{"error": "Not really .mkv."}';
          socket.write('HTTP/1.0 400 Bad Request\r\nContent-Length: ${body.length}\r\n\r\n$body');
          try {
            await socket.flush();
            await socket.close();
          } on SocketException catch (_) {} // the app may have hung up first
          socket.destroy();
        }, onError: (_) {});
        socket.done.ignore();
      });
      Object? error;
      try {
        await DelugeApi('http://127.0.0.1:${raw.port}')
            .upload('a.mkv', chunk * chunks, bytes())
            .timeout(const Duration(seconds: 20));
      } catch (e) {
        error = e;
      }
      expect(error, isNotNull);
      expect(error, isNot(isA<TimeoutException>()));
      await raw.close();
    });

    test('ending the byte stream stops the upload', () async {
      server.listen((req) => req.drain<void>().catchError((_) {}));
      var sent = 0;
      final stopping = bytes().map((part) => ++sent > 5 ? throw const FormatException('stop') : part);
      await expectLater(api.upload('a.mkv', chunk * chunks, stopping).timeout(const Duration(seconds: 20)),
          throwsA(isNot(isA<TimeoutException>())));
    });
  });
}
