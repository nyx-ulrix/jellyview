import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart' show TaskStatus;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/models/syncing/transcode_download_model.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/sync/media_downloads.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/providers/user_provider.dart';

class _NoRoutes extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
  @override
  Future<void> recheckRoute() async {}
}

class _NoUser extends User {
  @override
  AccountModel? build() => null;
}

/// Serves [bytes] like Jellyfin: honours Range with If-Range, and can cut a reply short.
class _Server {
  late final HttpServer http;
  var bytes = List.generate(200000, (i) => i % 251);
  var date = 'Tue, 01 Dec 2026 10:00:00 GMT';
  int? cutAt;
  bool webPage = false;
  Completer<void>? hold;
  final ranges = <String?>[];
  int open = 0, mostOpen = 0;

  Future<void> start() async {
    http = await HttpServer.bind('127.0.0.1', 0);
    http.listen((request) async {
      final range = request.headers.value('range');
      ranges.add(range);
      mostOpen = mostOpen < ++open ? open : mostOpen;
      try {
        final response = request.response;
        response.headers.set('last-modified', date);
        if (webPage) {
          webPage = false;
          response.headers.contentType = ContentType.html;
          response.write('<html>Sign in to our Wi-Fi</html>');
          return await response.close();
        }
        var from = 0;
        if (range != null && request.headers.value('if-range') == date) {
          from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
          response.statusCode = 206;
          response.headers.set('content-range', 'bytes $from-${bytes.length - 1}/${bytes.length}');
        }
        response.contentLength = bytes.length - from;
        final cut = cutAt;
        if (cut != null) {
          cutAt = null;
          final socket = await response.detachSocket(); // sends the headers, promising the whole file
          socket.add(bytes.sublist(from, cut));
          await socket.flush();
          await Future.delayed(const Duration(milliseconds: 200));
          return socket.destroy();
        }
        await hold?.future;
        response.add(bytes.sublist(from));
        await response.close();
      } catch (_) {
      } finally {
        open--;
      }
    });
  }

  String get url => 'http://127.0.0.1:${http.port}/Videos/x/stream';
}

void main() {
  if (Platform.isAndroid) return;
  late _Server server;
  late Directory folder;
  late ProviderContainer container;
  late MediaDownloads downloads;

  setUp(() async {
    server = _Server();
    await server.start();
    folder = Directory.systemTemp.createTempSync('media_downloads_test');
    container = ProviderContainer(overrides: [
      connectivityStatusProvider.overrideWith(_NoRoutes.new),
      userProvider.overrideWith(_NoUser.new),
    ]);
    downloads = container.read(mediaDownloadsProvider);
  });
  tearDown(() async {
    container.dispose();
    await server.http.close(force: true);
    await Future.delayed(const Duration(milliseconds: 100));
    folder.deleteSync(recursive: true);
  });

  File file(String id) => File('${folder.path}/$id.mkv');
  Future<void> start(String id) =>
      downloads.start(itemId: id, url: server.url, headers: const {}, path: file(id).path, title: id);
  TaskStatus status(String id) => container.read(downloadTasksProvider(id)).status;
  Future<void> until(bool Function() done) async {
    final end = DateTime.now().add(const Duration(seconds: 15));
    while (!done()) {
      if (DateTime.now().isAfter(end)) fail('took too long');
      await Future.delayed(const Duration(milliseconds: 20));
    }
  }

  test('a dropped download goes on from the last byte', () async {
    server.cutAt = 90000;
    await start('a');
    await until(() => status('a') == TaskStatus.complete);
    expect(server.ranges, [null, 'bytes=90000-']);
    expect(file('a').readAsBytesSync(), server.bytes);
    expect(folder.listSync().length, 1, reason: 'no leftovers next to the finished file');
  });

  test('a file bigger than the write buffer drops in the middle of one and still ends up whole', () async {
    server.bytes = List.generate(700001, (i) => (i * 31) % 251);
    server.cutAt = 400003;
    await start('a');
    await until(() => status('a') == TaskStatus.complete);
    expect(server.ranges, [null, 'bytes=400003-']);
    expect(file('a').readAsBytesSync(), server.bytes);
  });

  test('a file replaced on the server starts over instead of being joined', () async {
    server.cutAt = 90000;
    await start('a');
    await until(() => status('a') == TaskStatus.waitingToRetry);
    server.bytes = List.generate(210000, (i) => 7);
    server.date = 'Wed, 02 Dec 2026 10:00:00 GMT';
    await until(() => status('a') == TaskStatus.complete);
    expect(file('a').readAsBytesSync(), server.bytes);
  });

  test('a Wi-Fi sign-in page is never saved as the video', () async {
    server.webPage = true;
    await start('a');
    await until(() => status('a') == TaskStatus.complete);
    expect(file('a').readAsBytesSync(), server.bytes);
  });

  test('files wait for a slot: one at a time away from home, three at home', () async {
    server.hold = Completer();
    for (final id in ['a', 'b', 'c', 'd', 'e']) {
      await start(id);
    }
    await Future.delayed(const Duration(milliseconds: 300));
    expect(server.open, 1);
    container.read(localConnectionAvailableProvider.notifier).state = true;
    server.hold!.complete();
    await until(() => ['a', 'b', 'c', 'd', 'e'].every((id) => file(id).existsSync()));
    expect(server.mostOpen, lessThanOrEqualTo(3));
  });

  test('cancelling removes the partial file and frees the slot', () async {
    server.hold = Completer();
    await start('a');
    await start('b');
    await until(() => server.open == 1);
    final before = downloads.moment;
    await downloads.cancel(['a']);
    expect(file('a').existsSync() || File('${file('a').path}.part').existsSync(), isFalse);
    expect(downloads.cancelledSince(before, ['a', null]), isTrue);
    expect(downloads.cancelledSince(before, ['b', null]), isFalse);
    expect(downloads.cancelledSince(downloads.moment, ['a']), isFalse, reason: 'added again afterwards');
    server.hold!.complete();
    await until(() => file('b').existsSync());
    await downloads.cancelAll();
    expect(downloads.cancelledSince(before, ['anything']), isTrue);
  });

  test('a file that cannot be put in place yet is left alone once cancelled', () async {
    final part = File('${folder.path}/x.mkv.part')..writeAsStringSync('video');
    final target = '${folder.path}/later/x.mkv'; // its folder is missing, so every rename fails
    final cancelled = Completer<void>();
    final moving = MediaDownloads.moveIntoPlace(part, target, cancelled: cancelled.future);
    await Future.delayed(const Duration(milliseconds: 100));
    cancelled.complete();
    await moving.timeout(const Duration(milliseconds: 500));
    Directory('${folder.path}/later').createSync();
    await Future.delayed(const Duration(milliseconds: 1500));
    expect(File(target).existsSync(), isFalse);
  });

  test('signing out stops only that account\'s downloads', () async {
    server.hold = Completer();
    await start('a'); // nobody is signed in here, so it belongs to no account
    await downloads.cancelFrom(AccountModel(
      name: 'other',
      id: 'other',
      avatar: '',
      lastUsed: DateTime(2026),
      credentials: CredentialsModel.internal(url: 'http://127.0.0.1:${server.http.port}'),
    ));
    expect(status('a').isFinalState, isFalse);
    server.hold!.complete();
    await until(() => file('a').existsSync());
  });

  test('what an earlier run left unfinished can be retried', () {
    File('${file('a').path}.part').createSync();
    file('b').createSync();
    downloads.showInterrupted({'a': file('a').path, 'b': file('b').path, 'c': file('c').path});
    expect(status('a'), TaskStatus.failed);
    expect(status('b'), TaskStatus.notFound);
    expect(status('c'), TaskStatus.notFound);
  });

  test('a video already within the chosen size is not shrunk', () {
    final p720 = DownloadQuality.p720.model;
    expect(p720.fits(720, 3000000), isTrue);
    expect(p720.fits(1080, 3000000), isFalse);
    expect(p720.fits(720, 9000000), isFalse);
    expect(p720.fits(720, null), isFalse);
  });
}
