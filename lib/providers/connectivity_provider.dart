import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/sync/media_downloads.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/services/local_network_permission.dart';
import 'package:fladder/util/app_log.dart';

part 'connectivity_provider.g.dart';

enum ConnectionState {
  offline,
  mobile,
  wifi,
  ethernet,
  vpn;

  bool get homeInternet => switch (this) {
        ConnectionState.offline => false,
        ConnectionState.mobile => false,
        ConnectionState.wifi => true,
        ConnectionState.ethernet => true,
        ConnectionState.vpn => true,
      };
}

final offlineStateProvider = Provider<bool>((ref) {
  final isLoggedIn = ref.watch(userProvider.select((value) => value != null));
  return ref.watch(connectivityStatusProvider.select((value) => value == ConnectionState.offline)) && isLoggedIn;
});

final localConnectionAvailableProvider = StateProvider<bool>((ref) => false);

/// Which server address (local or remote) requests and downloads use, and whether the server can be reached.
///
/// Routes are compared only when a download or playback starts ([pickRoute]) or after something failed
/// ([recheckRoute]); never on network changes, at app start or in the background. Network changes only update the
/// connection type, and leaving Wi-Fi/Ethernet drops the local route (it can't be reached from there).
@Riverpod(keepAlive: true)
class ConnectivityStatus extends _$ConnectivityStatus {
  int _probeId = 0;
  Completer<void>? _probeCompleter;
  Future<void>? _picking;
  DateTime? _lastPick;

  @override
  ConnectionState build() {
    // A new Local URL is tried at the next download or playback.
    ref.listen(
      userProvider.select((value) => value?.credentials.localUrl),
      (previous, next) {
        if (previous != next) {
          _lastPick = null;
          _setLocal(false);
        }
      },
    );

    final subscription = Connectivity().onConnectivityChanged.listen(_handleHardwareChange);

    ref.onDispose(() {
      subscription.cancel();
      _probeId++;
      _resolveProbe();
    });

    Future(checkConnectivity);

    return ConnectionState.mobile;
  }

  /// Reads the connection type. Makes no server request, except to see whether the server is back when offline.
  Future<void> checkConnectivity() async => _handleHardwareChange(await Connectivity().checkConnectivity());

  Future<void> waitForProbe() async => _probeCompleter?.future;

  /// Picks the faster route for a download or playback of [itemId] that is about to start: tests the local server
  /// (if it answers as this server) and the remote one by fetching up to 4 MB of the file, and uses the faster.
  /// While a download is running from the local server the route stays local without testing; a batch (a season)
  /// is tested once.
  Future<void> pickRoute(String itemId, {bool audio = false}) {
    final last = _lastPick;
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 1)) return Future.value();
    return _picking ??= _pickRoute(itemId, audio).whenComplete(() => _picking = null);
  }

  Future<void> _pickRoute(String itemId, bool audio) async {
    try {
      final user = ref.read(userProvider);
      final localUrl = normalizeUrl(user?.credentials.localUrl ?? '');
      final remoteUrl = normalizeUrl(user?.credentials.url ?? '');
      if (user == null || localUrl.isEmpty) return;

      final downloads = ref.read(mediaDownloadsProvider);
      if (!_onLan(await Connectivity().checkConnectivity())) {
        _setLocal(false);
        return;
      }
      if (await downloads.anyFrom(localUrl)) {
        _setLocal(true);
        log('Route: staying on the local server, a download is using it', name: 'route');
        return;
      }

      final path = [audio ? 'Audio' : 'Videos', itemId, 'stream'];
      final headers = user.credentials.header(ref);
      var local = 0.0;
      if ((await fetchSystemInfoDynamic(localUrl))?.id == user.credentials.serverId) {
        local = await _measure(localUrl, path, headers);
      }
      _lastPick = DateTime.now();
      if (local == 0) {
        // Local doesn't answer: remote is the only choice, no need to time it.
        log('Route: remote (the local server did not answer)', name: 'route');
        _setLocal(false);
        unawaited(downloads.moveTo(remoteUrl));
        return;
      }
      final remote = remoteUrl.isEmpty ? 0.0 : await _measure(remoteUrl, path, headers);
      final useLocal = local >= remote;
      log('Route: ${useLocal ? 'local' : 'remote'} (local ${_mbit(local)}, remote ${_mbit(remote)})', name: 'route');
      _setLocal(useLocal);
      // Not awaited: a pick never waits on moving downloads.
      unawaited(downloads.moveTo(useLocal ? localUrl : remoteUrl));
    } catch (e, st) {
      log('Route: could not pick a route', name: 'route', level: 900, error: e, stackTrace: st);
    }
  }

  /// After a request or a download failed: uses the local server if it answers, else the remote one, else goes
  /// offline. Downloads that can move (see [MediaDownloads.moveTo]) follow a changed route.
  Future<void> recheckRoute() async {
    final results = await Connectivity().checkConnectivity();
    final hardware = _parseHardwareState(results);
    if (hardware == ConnectionState.offline) return _handleHardwareChange(results);
    return _runProbe((id) => _probeReachability(id, hardware));
  }

  void _handleHardwareChange(List<ConnectivityResult> results) {
    final hardware = _parseHardwareState(results);
    // Off Wi-Fi/Ethernet the local server can't be reached: drop it without testing (a request to it would only hang).
    if (!_onLan(results)) {
      _setLocal(false);
      _lastPick = null;
    }
    if (hardware == ConnectionState.offline) {
      _probeId++;
      _resolveProbe();
      state = ConnectionState.offline;
    } else if (state == ConnectionState.offline) {
      _runProbe((id) => _probeReachability(id, hardware));
    } else {
      state = hardware;
    }
  }

  Future<void> _runProbe(Future<void> Function(int id) probe) async {
    final id = ++_probeId;
    _probeCompleter ??= Completer<void>();
    try {
      await probe(id);
    } finally {
      if (_probeId == id) _resolveProbe();
    }
  }

  Future<void> _probeReachability(int id, ConnectionState candidateState) async {
    final user = ref.read(userProvider);
    if (user == null) return;
    final wasLocal = ref.read(localConnectionAvailableProvider);
    final localUrl = normalizeUrl(user.credentials.localUrl ?? '');
    final remoteUrl = normalizeUrl(user.credentials.url);

    bool? useLocal;
    if (localUrl.isNotEmpty) {
      // A download actively receiving from the local server proves it works: stay.
      if (await ref.read(mediaDownloadsProvider).anyFrom(localUrl, runningOnly: true)) {
        useLocal = true;
      } else if (await checkLocalNetworkPermission() == LocalNetworkPermissionStatus.granted) {
        final localConnection = await fetchSystemInfoDynamic(localUrl);
        if (_probeId != id) return;
        if (localConnection?.id == user.credentials.serverId) useLocal = true;
      }
    }
    if (useLocal == null && remoteUrl.isNotEmpty) {
      final checkServer = await fetchSystemInfoDynamic(remoteUrl);
      if (_probeId != id) return;
      if (checkServer != null) useLocal = false;
    }
    if (_probeId != id) return;

    if (useLocal == null) {
      _setLocal(false);
      state = ConnectionState.offline;
      return;
    }
    _setLocal(useLocal);
    state = candidateState;
    if (useLocal != wasLocal) {
      log('Route: ${useLocal ? 'local' : 'remote'} server after a failure', name: 'route', level: 900);
    }
    // Downloads still on the other (failed) route follow, also when the route was already dropped on leaving Wi-Fi.
    // Moves skip downloads already on this route, so this is a no-op when nothing needs to move.
    unawaited(ref.read(mediaDownloadsProvider).moveTo(useLocal ? localUrl : remoteUrl));
  }

  void _setLocal(bool isLocal) => ref.read(localConnectionAvailableProvider.notifier).state = isLocal;

  void _resolveProbe() {
    if (!(_probeCompleter?.isCompleted ?? true)) {
      _probeCompleter?.complete();
    }
    _probeCompleter = null;
  }

  static bool _onLan(List<ConnectivityResult> results) =>
      results.contains(ConnectivityResult.wifi) || results.contains(ConnectivityResult.ethernet);

  ConnectionState _parseHardwareState(List<ConnectivityResult> results) {
    if (results.contains(ConnectivityResult.vpn)) return ConnectionState.vpn;
    if (results.contains(ConnectivityResult.ethernet)) return ConnectionState.ethernet;
    if (results.contains(ConnectivityResult.wifi)) return ConnectionState.wifi;
    if (results.contains(ConnectivityResult.mobile)) return ConnectionState.mobile;
    return ConnectionState.offline;
  }

  /// Bytes per second fetching up to 4 MB of [path] from [base] within 3 s (connecting included); 0 if it fails.
  static Future<double> _measure(String base, List<String> path, Map<String, String> headers) async {
    final uri = buildServerUriFromBase(base, pathSegments: path, queryParameters: {'Static': 'true'});
    if (uri == null) return 0;
    final client = http.Client();
    final watch = Stopwatch()..start();
    var bytes = 0;
    try {
      await () async {
        final response = await client.send(http.Request('GET', uri)
          ..headers.addAll({...headers, 'Range': 'bytes=0-${4 * 1024 * 1024 - 1}'}));
        if (response.statusCode >= 300) return;
        await for (final chunk in response.stream) {
          bytes += chunk.length;
          if (bytes >= 4 * 1024 * 1024) break;
        }
      }()
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // Timed out or dropped: what arrived so far still gives the speed.
    } finally {
      client.close();
    }
    final seconds = watch.elapsedMicroseconds / 1e6;
    return bytes == 0 ? 0 : bytes / seconds;
  }

  static String _mbit(double bytesPerSecond) => '${(bytesPerSecond * 8 / 1e6).toStringAsFixed(1)} Mbit/s';
}

Future<PublicSystemInfo?> fetchSystemInfoDynamic(String baseUrl) async {
  if (baseUrl.isEmpty) return null;
  try {
    final uri = buildServerUriFromBase(baseUrl, pathSegments: const ['System', 'Info', 'Public']);
    if (uri == null) return null;

    final response = await http.get(uri).timeout(const Duration(seconds: 2));

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return PublicSystemInfo.fromJson(jsonDecode(response.body));
    }
    return null;
  } catch (e) {
    log(e.toString());
    return null;
  }
}
