import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:background_downloader/background_downloader.dart' show FileDownloader, TaskStatus;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/syncing/download_stream.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/util/app_log.dart';

/// Media downloads, fetched straight from the server.
///
/// - Android: JellyView's own download engine (MediaDownloads.kt). It resumes from the last byte after any drop,
///   retries with backoff for as long as it takes, runs a few files at once in queue order (3 on the local route, 1 on
///   the remote one, set here per route) and keeps going with the app closed (a foreground service with one progress
///   notification). Its queue is kept on disk, so nothing is lost when the app is killed.
/// - Desktop: the same rules (slots, resume, retry) in Dart while the app is open; what is left when it closes can be
///   continued with Retry.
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
      ref.listen(clientSettingsProvider.select((value) => value.requireWifi), (_, wifiOnly) async {
        try {
          await _channel.invokeMethod('setWifiOnly', {'wifiOnly': wifiOnly});
        } catch (e) {
          log('Could not change Wi-Fi only for queued downloads', name: 'download', level: 900, error: e);
        }
      });
    }
  }

  /// Files downloading at once: on the slow remote route one at a time finishes the first file soonest.
  static const _localSlots = 3;
  static const _remoteSlots = 1;

  static const _writeBytes = 256 * 1024;

  final Ref ref;
  static const _channel = MethodChannel('jellyview/media_downloads');
  static bool get _android => !kIsWeb && Platform.isAndroid;

  Timer? _timer;
  final _loggedEnd = <String>{}; // item ids whose finish/failure was already logged
  final _loggedWait = <String>{}; // item ids whose current pause was already logged
  final _desktop = <String, _DesktopJob>{}; // desktop downloads in queue order, by item id
  bool _disposed = false;
  final _firstSeen = <String, (DateTime, int)>{}; // item id -> when and at which byte this run saw it receive
  DateTime? _lastFailureCheck;

  /// Counts cancellations, so work that began before one can tell that it is no longer wanted.
  int get moment => _moment;
  int _moment = 0;
  final _cancelledAt = <String, int>{};
  int _allCancelledAt = 0;

  /// Whether any of [ids] was cancelled or removed after [moment]: preparing it must stop, not bring it back.
  bool cancelledSince(int moment, Iterable<String?> ids) =>
      _allCancelledAt > moment || ids.any((id) => (_cancelledAt[id] ?? 0) > moment);

  /// Starts (or restarts) the download of one file. Returns false if it could not be started; the reason is logged.
  Future<bool> start({
    required String itemId,
    required String url,
    required Map<String, String> headers,
    required String path,
    required String title,
    bool wifiOnly = false,
    int estimatedBytes = 0, // for files the server shrinks while sending: it can't tell their real size
  }) async {
    _loggedEnd.remove(itemId);
    final userId = ref.read(userProvider)?.id ?? '';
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
          'estimate': estimatedBytes,
          'userId': userId,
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
        final job = _DesktopJob(itemId, url, headers, path, title, estimatedBytes, userId);
        // There from the start, so a file still waiting its turn when the app closes can be continued too.
        job.part.createSync(recursive: true);
        _desktop[itemId] = job;
        _fillDesktop();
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
    _moment++;
    for (final id in ids) {
      _cancelledAt[id] = _moment;
    }
    try {
      if (_android) await _channel.invokeMethod('remove', {'itemIds': ids});
      final jobs = ids.map(_desktop.remove).nonNulls.toList();
      for (final job in jobs) {
        job.cancelled.complete();
        job.client?.close();
      }
      // Wait until the files are closed: whoever cancels usually deletes the folder next.
      await Future.wait([for (final job in jobs) job.running ?? Future.value()])
          .timeout(const Duration(seconds: 5), onTimeout: () => const []);
      for (final file in [
        for (final job in jobs) ...[job.part, job.tag]
      ]) {
        unawaited(_deleteWhenFree(file));
      }
    } catch (e, st) {
      log('Could not cancel downloads $ids', name: 'download', error: e, stackTrace: st);
    }
    for (final id in ids) {
      _set(id, DownloadStream.empty());
    }
    if (!_android) _fillDesktop();
  }

  /// Another program can still have the file open: tried for a while, unless it is being downloaded again.
  Future<void> _deleteWhenFree(File file) async {
    for (var attempt = 1; attempt <= 10 && file.existsSync(); attempt++) {
      if (attempt > 1 && _desktop.values.any((job) => job.part.path == file.path || job.tag.path == file.path)) return;
      try {
        file.deleteSync();
      } on FileSystemException catch (e) {
        if (attempt == 10) log('Could not delete ${file.path}', name: 'download', error: e);
        await Future.delayed(Duration(seconds: attempt));
      }
    }
  }

  /// Stops everything, also what is still being prepared.
  Future<void> cancelAll() async {
    _allCancelledAt = ++_moment;
    await cancel(_android ? [for (final r in await _rows()) r['itemId'] as String] : _desktop.keys.toList());
  }

  /// Signing out: unfinished downloads from that server stop, and the saved queue forgets its sign-in.
  Future<void> cancelFrom(AccountModel account) async {
    _allCancelledAt = ++_moment;
    if (!_android) {
      return cancel([
        for (final job in _desktop.values)
          if (job.userId == account.id) job.itemId,
      ]);
    }
    final credentials = account.credentials;
    final bases = [credentials.url, credentials.localUrl ?? ''].where((b) => b.isNotEmpty);
    await cancel([
      for (final r in await _rows())
        if (switch (r['userId'] as String? ?? '') {
          '' => bases.any((b) => isOn(r['url'] as String? ?? '', b)), // queued by an older version
          final userId => userId == account.id,
        })
          r['itemId'] as String,
    ]);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    for (final job in _desktop.values) {
      job.client?.close();
    }
  }

  // --- Android ---

  int get _slots => ref.read(localConnectionAvailableProvider) ? _localSlots : _remoteSlots;

  Future<void> _setSlots() => _channel.invokeMethod('setSlots', {'slots': _slots});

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
    if (base.isEmpty) return false;
    if (!_android) return _desktop.values.any((job) => isOn(job.url, base) && (!runningOnly || job.receiving));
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
    if (base.isEmpty) return;
    final credentials = ref.read(userProvider)?.credentials;
    try {
      if (_android) await _setSlots();
      for (final from in [credentials?.localUrl ?? '', credentials?.url ?? '']) {
        if (from.isEmpty || _base(from) == _base(base)) continue;
        // A file already receiving goes on where it is; its next connection uses the new address.
        for (final job in _desktop.values.where((job) => isOn(job.url, from))) {
          job.url = _base(base) + job.url.substring(_base(from).length);
        }
        if (!_android) continue;
        final moved = await _channel.invokeMethod<int>('rebase', {'from': _base(from), 'to': _base(base)}) ?? 0;
        if (moved > 0) log('Moved $moved download(s) to $base (they continue where they were)', name: 'download');
      }
    } catch (e) {
      log('Could not move downloads to $base', name: 'download', level: 900, error: e);
    }
    if (!_android) _fillDesktop();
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

  /// Starts queued files while a slot is free, in the order they were added.
  void _fillDesktop() {
    var free = _slots - _desktop.values.where((job) => job.running != null).length;
    for (final job in _desktop.values.toList()) {
      if (free <= 0) return;
      if (job.running != null) continue;
      free--;
      job.running = _desktopDownload(job).whenComplete(() {
        if (_desktop[job.itemId] == job) _desktop.remove(job.itemId);
        if (!_disposed) _fillDesktop();
      });
    }
  }

  /// Downloads one file, continuing after any drop for as long as it takes (waits 2 s, doubling up to a minute).
  Future<void> _desktopDownload(_DesktopJob job) async {
    bool stopped() => _disposed || _desktop[job.itemId] != job;
    var wait = 2;
    var shortEnd = -1; // where a suspiciously small file of unknown size ended last time
    while (!stopped()) {
      final client = job.client = http.Client();
      final before = job.done;
      try {
        final end = await _receive(job, client);
        if (stopped()) return;
        // Same rule as MediaDownloads.kt: far too small for a shrunk file, unless it ends there twice.
        if (job.total <= 0 && end < job.estimate ~/ 4 && (end - shortEnd).abs() > end ~/ 50) {
          shortEnd = end;
          throw HttpException('ended early at $end bytes');
        }
        await moveIntoPlace(job.part, job.path, cancelled: job.cancelled.future);
        // Cancelled just as it was put in place.
        if (job.cancelled.isCompleted) return unawaited(_deleteWhenFree(File(job.path)));
        if (stopped()) return;
        if (job.tag.existsSync()) await job.tag.delete();
        log('${job.itemId}: download finished (${_mb(end)})', name: 'download');
        _set(job.itemId, DownloadStream.empty().copyWith(id: job.itemId, status: TaskStatus.complete));
        return;
      } catch (e, st) {
        if (stopped()) return;
        // Refused by the server, or the disk is full or read-only: trying again by itself won't help.
        if (e is _Refused || e is FileSystemException) {
          log('${job.itemId}: download of "${job.title}" failed', name: 'download', error: e, stackTrace: st);
          _set(job.itemId, DownloadStream(id: job.itemId, status: TaskStatus.failed));
          return;
        }
        if (job.done > before) wait = 2;
        log('${job.itemId}: paused, trying again in $wait s', name: 'download', level: 900, error: e);
        _set(
            job.itemId,
            DownloadStream(
                id: job.itemId, task: job.itemId, status: TaskStatus.waitingToRetry, progress: job.progress));
        _onNetworkFailure();
        await Future.any([Future.delayed(Duration(seconds: wait)), job.cancelled.future]);
        wait = wait >= 30 ? 60 : wait * 2;
      } finally {
        client.close();
      }
    }
  }

  /// Windows refuses to rename a file another program has open, and a virus scanner or the search index often opens a
  /// new video right as it finishes: so it is tried for about a minute.
  @visibleForTesting
  static Future<void> moveIntoPlace(File part, String target,
      {Duration wait = const Duration(seconds: 1), Future<void>? cancelled}) async {
    var given = false;
    cancelled?.whenComplete(() => given = true);
    for (var attempt = 1; !given; attempt++) {
      try {
        await part.rename(target);
        return;
      } on FileSystemException {
        if (attempt == 10 || !part.existsSync()) rethrow;
        await Future.any([Future.delayed(wait * attempt), if (cancelled != null) cancelled]);
      }
    }
  }

  /// Receives what is missing of the file; returns its size once the server has sent everything.
  Future<int> _receive(_DesktopJob job, http.Client client) async {
    const silence = Duration(seconds: 30);
    await job.part.parent.create(recursive: true);
    // Only a file known to be unchanged is continued: the server compares If-Range with its Last-Modified.
    final modified = job.tag.existsSync() ? (await job.tag.readAsString()).trim() : '';
    var have = modified.isNotEmpty && job.part.existsSync() ? await job.part.length() : 0;
    final request = http.Request('GET', Uri.parse(job.url))
      ..headers.addAll(job.headers)
      ..headers.addAll({if (have > 0) 'Range': 'bytes=$have-', if (have > 0) 'If-Range': modified});
    final response = await client.send(request).timeout(silence);
    final code = response.statusCode;
    if (code == 401 || code == 403 || code == 404) throw _Refused('HTTP $code');
    if (code == 416) {
      if (response.headers['content-range'] == 'bytes */$have') return have; // it was already whole
      await job.tag.delete();
      throw const HttpException('HTTP 416, starting over');
    }
    if (code != 200 && code != 206) throw HttpException('HTTP $code');
    if ((response.headers['content-type'] ?? '').startsWith('text/html')) {
      throw const HttpException('a web page instead of the file');
    }
    if (code == 206) {
      final range = RegExp(r'^bytes (\d+)-\d+/(\d+)$').firstMatch(response.headers['content-range'] ?? '');
      if (range == null || int.parse(range.group(1)!) != have) {
        await job.tag.delete();
        throw const HttpException('unexpected range, starting over');
      }
      job.total = int.parse(range.group(2)!);
    } else {
      have = 0;
      job.total = response.contentLength ?? -1;
      // Emptied first: old bytes must never sit next to the new file's date.
      await job.part.writeAsBytes(const []);
      await job.tag.writeAsString(response.headers['last-modified'] ?? '', flush: true);
    }
    job.done = have;
    void report() => _set(job.itemId,
        DownloadStream(id: job.itemId, task: job.itemId, status: TaskStatus.running, progress: job.progress));
    report();
    final file = await job.part.open(mode: code == 206 ? FileMode.append : FileMode.write);
    final sinceUpdate = Stopwatch()..start();
    // Network chunks are small and every write is a trip to another thread, so they are gathered first.
    final buffer = Uint8List(_writeBytes);
    var held = 0;
    try {
      await for (final chunk in response.stream.timeout(silence)) {
        job.receiving = true;
        if (held + chunk.length > _writeBytes) {
          // Waiting for the disk keeps a fast network from piling up in memory.
          final full = held;
          held = 0;
          await file.writeFrom(buffer, 0, full);
        }
        if (chunk.length >= _writeBytes) {
          await file.writeFrom(chunk);
        } else {
          buffer.setAll(held, chunk);
          held += chunk.length;
        }
        job.done += chunk.length;
        if (sinceUpdate.elapsedMilliseconds > 500) {
          sinceUpdate.reset();
          if (_desktop[job.itemId] == job) report();
        }
      }
    } finally {
      job.receiving = false;
      try {
        // After a drop too: the next try goes on from what is in the file. Not after a cancel: the same file may
        // already be downloading again.
        if (held > 0 && !job.cancelled.isCompleted) await file.writeFrom(buffer, 0, held);
      } finally {
        await file.close(); // Windows can't rename or delete a file that is still open
      }
    }
    if (job.total > 0 && job.done < job.total) throw HttpException('ended at ${job.done} of ${job.total} bytes');
    return job.done;
  }

  /// After a start: files an earlier run didn't finish show as failed, so they can be continued with Retry.
  void showInterrupted(Map<String, String> pathById) {
    if (_android) return;
    pathById.forEach((id, path) {
      if (_desktop.containsKey(id) || File(path).existsSync() || !File('$path.part').existsSync()) return;
      _set(id, DownloadStream(id: id, status: TaskStatus.failed));
    });
  }

  // --- shared ---

  void _set(String itemId, DownloadStream stream) {
    if (_disposed) return;
    final notifier = ref.read(downloadTasksProvider(itemId).notifier);
    // Polled every 2 seconds, changed or not; the provider itself only compares identity.
    if (notifier.state != stream) notifier.state = stream;
    final active = ref.read(activeDownloadTasksProvider);
    final isActive = stream.task != null && !stream.status.isFinalState;
    if (isActive != active.contains(itemId)) {
      ref.read(activeDownloadTasksProvider.notifier).state =
          isActive ? {...active, itemId} : ({...active}..remove(itemId));
    }
  }

  static String _mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
}

class _DesktopJob {
  _DesktopJob(this.itemId, this.url, this.headers, this.path, this.title, this.estimate, this.userId);

  final String itemId;
  String url;
  final Map<String, String> headers;
  final String path;
  final String title;
  final int estimate;
  final String userId;
  final cancelled = Completer<void>();
  Future<void>? running;
  http.Client? client;
  int done = 0;
  int total = -1;

  File get part => File('$path.part');

  /// Last-Modified of the file [part] comes from; without it the download starts over.
  File get tag => File('$path.part.tag');

  /// Data is coming in right now, so its server works.
  bool receiving = false;

  double get progress => switch (total > 0 ? total : estimate) {
        final size when size > 0 => (done / size).clamp(0.0, 1.0),
        _ => -1,
      };
}

/// The server refused the file: retrying won't help until something is changed.
class _Refused extends HttpException {
  _Refused(super.message);
}
