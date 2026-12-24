import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:background_downloader/background_downloader.dart' show FileDownloader, TaskStatus;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/models/syncing/download_stream.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/util/app_log.dart';

/// Media downloads, fetched straight from the server.
///
/// - Android: JellyView's own download engine (MediaDownloads.kt). It resumes from the last byte after any drop,
///   retries with backoff for as long as it takes, runs a few files at once in queue order (3 on the local route, 1 on
///   the remote one, set here per route) and keeps going with the app closed (a foreground service with one progress
///   notification). Its queue is kept on disk, so nothing is lost when the app is killed.
/// - Desktop: a plain HTTP stream into the file while the app is open.
///
/// Progress and status land in [downloadTasksProvider] (by item id); every start, finish and failure is logged, with
/// the average speed of each finished download.
final mediaDownloadsProvider = Provider<MediaDownloads>((ref) {
  final downloads = MediaDownloads(ref);
  ref.onDispose(downloads.dispose);
  return downloads;
});

class MediaDownloads {
  MediaDownloads(this.ref) {
    if (_android) {
      unawaited(_retireOldEngine());
      unawaited(_poll()); // show downloads that progressed (or finished) while the app was closed
    }
  }

  /// Files downloading at once: on the slow remote route one at a time finishes the first file soonest.
  static const _localSlots = 3;
  static const _remoteSlots = 1;

  final Ref ref;
  static const _channel = MethodChannel('jellyview/media_downloads');
  static bool get _android => !kIsWeb && Platform.isAndroid;

  Timer? _timer;
  final _loggedEnd = <String>{}; // item ids whose finish/failure was already logged
  final _loggedWait = <String>{}; // item ids whose current pause was already logged
  final _desktop = <String, http.Client>{}; // running desktop downloads, by item id
  final _firstSeen = <String, (DateTime, int)>{}; // item id -> when and at which byte this run saw it receive
  DateTime? _lastFailureCheck;

  /// Starts (or restarts) the download of one file. Returns false if it could not be started; the reason is logged.
  Future<bool> start({
    required String itemId,
    required String url,
    required Map<String, String> headers,
    required String path,
    required String title,
    bool wifiOnly = false,
  }) async {
    _loggedEnd.remove(itemId);
    _set(itemId, DownloadStream(id: itemId, task: itemId, status: TaskStatus.enqueued));
    try {
      if (_android) {
        await _setSlots();
        final res = await _channel.invokeMethod<Map>('enqueue', {
          'itemId': itemId,
          'url': url,
          'headers': headers,
          'path': path, // the engine writes "<path>.part" and renames it when complete
          'title': title,
          'wifiOnly': wifiOnly,
        });
        log(
            res?['kept'] == true
                ? '$itemId: "$title" is already downloading, kept it (no restart)'
                : '$itemId: queued "$title"',
            name: 'download');
        _schedulePolling();
      } else if (_desktop.containsKey(itemId)) {
        log('$itemId: "$title" is already downloading, kept it (no restart)', name: 'download');
      } else {
        unawaited(_desktopDownload(itemId, url, headers, path, title));
      }
      return true;
    } catch (e, st) {
      log('$itemId: could not start "$title"', name: 'download', error: e, stackTrace: st);
      _set(itemId, DownloadStream(id: itemId, status: TaskStatus.failed));
      return false;
    }
  }

  /// Stops downloads (a partial file is removed too). Finished files are left alone.
  Future<void> cancel(Iterable<String> itemIds) async {
    final ids = itemIds.toList();
    if (ids.isEmpty) return;
    try {
      if (_android) await _channel.invokeMethod('remove', {'itemIds': ids});
      for (final id in ids) {
        _desktop.remove(id)?.close();
      }
    } catch (e, st) {
      log('Could not cancel downloads $ids', name: 'download', error: e, stackTrace: st);
    }
    for (final id in ids) {
      _set(id, DownloadStream.empty());
    }
  }

  /// Signing out: unfinished downloads from that server stop, and the saved queue forgets its sign-in.
  Future<void> cancelFrom(CredentialsModel credentials) async {
    if (!_android) return cancel(_desktop.keys.toList());
    final bases = [credentials.url, credentials.localUrl ?? ''].where((b) => b.isNotEmpty);
    await cancel([
      for (final r in await _rows())
        if (bases.any((b) => isOn(r['url'] as String? ?? '', b))) r['itemId'] as String,
    ]);
  }

  void dispose() {
    _timer?.cancel();
    for (final client in _desktop.values) {
      client.close();
    }
  }

  // --- Android ---

  Future<void> _setSlots() => _channel
      .invokeMethod('setSlots', {'slots': ref.read(localConnectionAvailableProvider) ? _localSlots : _remoteSlots});

  Future<List<Map<String, dynamic>>> _rows() async => (await _channel.invokeMethod<List<dynamic>>('query') ?? [])
      .map((r) => Map<String, dynamic>.from(r as Map))
      .toList();

  /// A server address without the trailing slash.
  static String _base(String url) {
    final normalized = normalizeUrl(url);
    return normalized.endsWith('/') ? normalized.substring(0, normalized.length - 1) : normalized;
  }

  /// Whether [url] is on the server at [base] (`http://x` is not `http://x:8096`).
  static bool isOn(String url, String base) {
    final b = _base(base);
    return b.isNotEmpty && (url == b || url.startsWith('$b/') || url.startsWith('$b?'));
  }

  /// Whether a download is queued or receiving from [base] (only receiving, with [runningOnly]). Paused ones don't
  /// count: they may be paused because that server can't be reached.
  Future<bool> anyFrom(String base, {bool runningOnly = false}) async {
    if (!_android || base.isEmpty) return false;
    try {
      return (await _rows()).any((r) =>
          isOn(r['url'] as String? ?? '', base) &&
          (runningOnly ? r['status'] == 2 : const [1, 2].contains(r['status'])));
    } catch (_) {
      return false;
    }
  }

  /// The route changed to [base]: unfinished downloads on the other address of this server move to it and resume
  /// where they are (nothing restarts), and the number running at once follows the route.
  Future<void> moveTo(String base) async {
    if (!_android || base.isEmpty) return;
    final credentials = ref.read(userProvider)?.credentials;
    try {
      await _setSlots();
      for (final from in [credentials?.localUrl ?? '', credentials?.url ?? '']) {
        if (from.isEmpty || _base(from) == _base(base)) continue;
        final moved = await _channel.invokeMethod<int>('rebase', {'from': _base(from), 'to': _base(base)}) ?? 0;
        if (moved > 0) log('Moved $moved download(s) to $base (they continue where they were)', name: 'download');
      }
    } catch (e) {
      log('Could not move downloads to $base', name: 'download', level: 900, error: e);
    }
  }

  /// A download hit a network error: check the route (at most every 30 s), which may move downloads.
  void _onNetworkFailure() {
    final last = _lastFailureCheck;
    if (last != null && DateTime.now().difference(last) < const Duration(seconds: 30)) return;
    _lastFailureCheck = DateTime.now();
    unawaited(ref.read(connectivityStatusProvider.notifier).recheckRoute());
  }

  void _schedulePolling() {
    _timer ??= Timer.periodic(const Duration(seconds: 2), (_) => _poll());
  }

  Future<void> _poll() async {
    final List<Map<String, dynamic>> rows;
    try {
      rows = await _rows();
    } catch (e, st) {
      log('Could not read download progress', name: 'download', error: e, stackTrace: st);
      return;
    }
    var anyActive = false;
    for (final row in rows) {
      final itemId = row['itemId'] as String?;
      if (itemId == null || itemId.isEmpty) continue;
      final done = (row['done'] as num).toInt();
      final total = (row['total'] as num).toInt();
      final reason = row['reason'] as int;
      final status = switch (row['status'] as int) {
        1 => TaskStatus.enqueued,
        2 => TaskStatus.running,
        4 => reason == 3 ? TaskStatus.paused : TaskStatus.waitingToRetry, // 3 = waiting for Wi-Fi
        8 => TaskStatus.complete,
        _ => TaskStatus.failed,
      };
      if (!status.isFinalState) anyActive = true;
      if (status == TaskStatus.running) _firstSeen.putIfAbsent(itemId, () => (DateTime.now(), done));
      if (row['status'] == 4 && _loggedWait.add(itemId)) {
        log('$itemId: paused: ${_pauseReason(reason)}', name: 'download', level: 900);
        if (reason == 1) _onNetworkFailure();
      } else if (row['status'] != 4) {
        _loggedWait.remove(itemId);
      }
      if (status == TaskStatus.complete) {
        if (_loggedEnd.add(itemId))
          log('$itemId: download finished (${_mb(total)}${_speed(itemId, total)})', name: 'download');
        _set(itemId, DownloadStream.empty().copyWith(id: itemId, status: TaskStatus.complete));
      } else if (status == TaskStatus.failed) {
        if (_loggedEnd.add(itemId)) {
          log('$itemId: download failed: ${_reason(reason)} after ${_mb(done)}', name: 'download', level: 1000);
        }
        _set(itemId, DownloadStream(id: itemId, status: TaskStatus.failed));
      } else {
        _set(itemId, DownloadStream(id: itemId, task: itemId, status: status, progress: total > 0 ? done / total : -1));
      }
    }
    if (!anyActive) {
      _timer?.cancel();
      _timer = null;
    } else {
      _schedulePolling();
    }
  }

  /// ", 42.0 Mbit/s over 3 min" for a download this run watched receive; empty otherwise.
  String _speed(String itemId, int total) {
    final seen = _firstSeen.remove(itemId);
    if (seen == null) return '';
    final seconds = DateTime.now().difference(seen.$1).inMilliseconds / 1000;
    if (seconds <= 0) return '';
    final mbit = (total - seen.$2) * 8 / seconds / 1e6;
    return ', ${mbit.toStringAsFixed(1)} Mbit/s over ${(seconds / 60).toStringAsFixed(1)} min';
  }

  /// Downloads left by older builds: Android's DownloadManager ones (stopped by the engine, finished ones kept) and
  /// background_downloader ones. The engine hands back the unfinished items, which are queued again here.
  Future<void> _retireOldEngine() async {
    try {
      final unfinished = await _channel.invokeMethod<List<dynamic>>('takeMigrated') ?? [];
      for (final id in unfinished.cast<String>()) {
        log('$id: moving from Android\'s downloader to JellyView\'s (starts again)', name: 'download', level: 900);
        unawaited(ref.read(syncProvider.notifier).requeue(id));
      }
    } catch (e) {
      log('Could not take over old downloads', name: 'download', level: 900, error: e);
    }
    try {
      final old = FileDownloader();
      final ids = await old.allTaskIds(allGroups: true);
      final records = await old.database.allRecords();
      if (ids.isEmpty && records.isEmpty) return;
      await old.cancelTasksWithIds(ids);
      await old.database.deleteAllRecords();
      log('Stopped ${ids.length} downloads left in the old download engine', name: 'download', level: 900);
    } catch (e) {
      log('Could not clear the old download engine', name: 'download', level: 900, error: e);
    }
  }

  static String _pauseReason(int code) => switch (code) {
        1 => 'retrying after a network error',
        2 => 'waiting for a network connection',
        3 => 'waiting for Wi-Fi ("Download over Wi-Fi only" is on)',
        _ => 'paused ($code)',
      };

  static String _reason(int code) => switch (code) {
        1001 => 'could not save the finished file',
        1006 => 'not enough storage space',
        401 || 403 => 'server refused the download (HTTP $code, sign-in expired?)',
        404 => 'file not found on the server (HTTP 404)',
        >= 400 && < 600 => 'server error (HTTP $code)',
        _ => 'unknown error ($code)',
      };

  // --- Desktop ---

  Future<void> _desktopDownload(
      String itemId, String url, Map<String, String> headers, String path, String title) async {
    final client = http.Client();
    _desktop[itemId] = client;
    final part = File('$path.part');
    IOSink? sink;
    try {
      final response = await client.send(http.Request('GET', Uri.parse(url))..headers.addAll(headers));
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
      final total = response.contentLength ?? 0;
      await part.parent.create(recursive: true);
      sink = part.openWrite();
      var done = 0;
      var lastUpdate = DateTime.now();
      await for (final chunk in response.stream) {
        sink.add(chunk);
        done += chunk.length;
        if (DateTime.now().difference(lastUpdate) > const Duration(milliseconds: 500)) {
          lastUpdate = DateTime.now();
          _set(
              itemId,
              DownloadStream(
                  id: itemId, task: itemId, status: TaskStatus.running, progress: total > 0 ? done / total : -1));
        }
      }
      await sink.close();
      await part.rename(path);
      log('$itemId: download finished (${_mb(done)})', name: 'download');
      _set(itemId, DownloadStream.empty().copyWith(id: itemId, status: TaskStatus.complete));
    } catch (e, st) {
      final cancelled = _desktop[itemId] != client;
      try {
        await sink?.close(); // Windows can't delete a file that is still open
        if (part.existsSync()) await part.delete();
      } catch (e) {
        log('$itemId: could not remove the partial file', name: 'download', level: 900, error: e);
      }
      if (!cancelled) {
        log('$itemId: download of "$title" failed', name: 'download', error: e, stackTrace: st);
        _set(itemId, DownloadStream(id: itemId, status: TaskStatus.failed));
      }
    } finally {
      if (_desktop[itemId] == client) _desktop.remove(itemId);
      client.close();
    }
  }

  // --- shared ---

  void _set(String itemId, DownloadStream stream) {
    ref.read(downloadTasksProvider(itemId).notifier).state = stream;
    final active = ref.read(activeDownloadTasksProvider);
    final isActive = stream.task != null && !stream.status.isFinalState;
    if (isActive != active.contains(itemId)) {
      ref.read(activeDownloadTasksProvider.notifier).state =
          isActive ? {...active, itemId} : ({...active}..remove(itemId));
    }
  }

  static String _mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
}
