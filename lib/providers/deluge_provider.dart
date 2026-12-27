import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/user_provider.dart';

/// Client for the "We have Deluge at home" dashboard (nyx-ulrix/media-stack, app/server.py).
/// At home or on Tailscale the server has no login, so requests there carry no credentials. Away from both, they go
/// to its locked gate, which answers only the owner's Jellyfin account: that one gets the Jellyfin token.
/// The token only ever goes over https, to an address saved while signed in to the same Jellyfin server.
const _urlKey = 'delugeUrl';
const _awayUrlKey = 'delugeAwayUrl';
const _savedForKey = 'delugeSavedForServer';
const _awaySavedForKey = 'delugeAwaySavedForServer';

/// Dashboard address. Defaults to the same tailnet as the Jellyfin server
/// (`jellyfin.<tailnet>.ts.net` -> `wehavedelugeathome.<tailnet>.ts.net`); can be overridden in the Get tab.
final delugeUrlProvider = StateProvider<String>((ref) {
  final saved = ref.read(sharedPreferencesProvider).getString(_urlKey);
  if (saved != null && saved.isNotEmpty) return saved;
  final server = Uri.tryParse(ref.read(userProvider)?.credentials.url ?? '');
  final host = server?.host ?? '';
  if (host.endsWith('.ts.net')) return 'https://wehavedelugeathome.${host.split('.').skip(1).join('.')}';
  return '';
});

void saveDelugeUrl(WidgetRef ref, String url) {
  final clean = url.trim().replaceAll(RegExp(r'/+$'), '');
  ref.read(sharedPreferencesProvider)
    ..setString(_urlKey, clean)
    ..setString(_savedForKey, ref.read(userProvider)?.credentials.serverId ?? '');
  ref.read(delugeUrlProvider.notifier).state = clean;
}

/// Address of the locked gate, used only when [delugeUrlProvider] can't be reached. Empty = off.
final delugeAwayUrlProvider =
    StateProvider<String>((ref) => ref.read(sharedPreferencesProvider).getString(_awayUrlKey) ?? '');

/// Returns false, saving nothing, unless [url] is empty or https: the sign-in token is sent to it.
bool saveDelugeAwayUrl(WidgetRef ref, String url) {
  final clean = url.trim().replaceAll(RegExp(r'/+$'), '');
  if (clean.isNotEmpty && !isSafeAwayUrl(clean)) return false;
  ref.read(sharedPreferencesProvider)
    ..setString(_awayUrlKey, clean)
    ..setString(_awaySavedForKey, ref.read(userProvider)?.credentials.serverId ?? '');
  ref.read(delugeAwayUrlProvider.notifier).state = clean;
  return true;
}

/// https only (plain http just for this device itself, in tests).
bool isSafeAwayUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return false;
  return uri.scheme == 'https' || (uri.scheme == 'http' && uri.host == '127.0.0.1');
}

final delugeApiProvider = Provider<DelugeApi>((ref) => DelugeApi(
      ref.watch(delugeUrlProvider),
      away: ref.watch(delugeAwayUrlProvider),
      token: () => _tokenFor(ref, _awaySavedForKey),
      homeToken: () => _tokenFor(ref, _savedForKey),
    ));

/// One for all requests, so they share a connection. Never closed: idle connections close by themselves, and closing it
/// when an address changes would cut off a request that is still running.
final _client = http.Client();

/// The sign-in token, or nothing when that dashboard address was guessed or saved for another Jellyfin server.
String _tokenFor(Ref ref, String savedForKey) {
  final credentials = ref.read(userProvider)?.credentials;
  final savedFor = ref.read(sharedPreferencesProvider).getString(savedForKey) ?? '';
  return credentials != null && savedFor.isNotEmpty && savedFor == credentials.serverId ? credentials.token : '';
}

class DelugeApi {
  DelugeApi(this.base, {this.away = '', this.token, String Function()? homeToken}) : homeToken = homeToken ?? token;
  final String base;
  final String away;

  /// The sign-in for [away] and for [base]: each is given only for the server that address was saved for.
  final String Function()? token, homeToken;

  bool _useAway = false;
  DateTime? _routeUntil;
  Future<void>? _choosing;

  /// Picks home or away before a request instead of retrying after a failed one, so nothing is ever sent twice.
  Future<void> _chooseRoute() async {
    if (away.isEmpty || !isSafeAwayUrl(away)) return;
    final until = _routeUntil;
    if (until != null && until.isAfter(DateTime.now())) return;
    final choosing = _choosing ??= _probeHome().whenComplete(() => _choosing = null);
    // The away route works anywhere: carry on with it while it is checked again. Home may just have been left.
    if (until == null || !_useAway) await choosing;
  }

  Future<void> _probeHome() async {
    try {
      final res = await _client.get(_uri('/api/site', null, base)).timeout(const Duration(seconds: 3));
      _useAway = res.statusCode != 200;
    } catch (_) {
      _useAway = true;
    }
    _routeUntil = DateTime.now().add(const Duration(minutes: 1));
  }

  /// A failed connection usually means the network changed: check the route again next time.
  Future<T> _send<T>(Future<T> Function(Map<String, String> auth) request) async {
    await _chooseRoute();
    final t = _useAway ? token?.call() ?? '' : '';
    try {
      return await request({if (t.isNotEmpty) 'Authorization': 'MediaBrowser Token="$t"'});
    } on http.ClientException {
      _routeUntil = null;
      rethrow;
    } on TimeoutException {
      _routeUntil = null;
      rethrow;
    }
  }

  /// Searching every tracker can take a minute or two.
  static const _trackerSearch = Duration(minutes: 4);

  Uri _uri(String path, [Map<String, String>? query, String? server]) {
    final uri = Uri.parse(server ?? (_useAway ? away : base));
    if (uri.scheme != 'https' && uri.scheme != 'http')
      throw const FormatException('Set the media server address first.');
    return uri.replace(path: path, queryParameters: query);
  }

  Future<dynamic> get(String path, [Map<String, String>? query, Duration timeout = const Duration(seconds: 20)]) async {
    final res = await _send((auth) => _client.get(_uri(path, query), headers: auth).timeout(timeout));
    return _decode(res);
  }

  /// POSTs need this header plus JSON; the server rejects anything else (its CSRF guard).
  Future<dynamic> post(String path, Map<String, dynamic> body, [Duration timeout = const Duration(seconds: 30)]) async {
    return _decode(await _send((auth) => _post(auth, path, body, timeout)));
  }

  Future<http.Response> _post(
          Map<String, String> auth, String path, Map<String, dynamic> body, Duration timeout) =>
      _client
          .post(_uri(path),
              headers: {...auth, 'X-Requested-With': 'get', 'Content-Type': 'application/json'}, body: jsonEncode(body))
          .timeout(timeout);

  dynamic _decode(http.Response res) {
    final data = res.body.isEmpty ? null : jsonDecode(res.body);
    if (res.statusCode == 404 && _useAway) {
      throw Exception('The media server refused this account. Sign in with the account it was set up for.');
    }
    if (res.statusCode != 200) {
      throw Exception(data is Map && data['error'] != null ? data['error'] : 'Server error ${res.statusCode}');
    }
    return data;
  }

  Future<List<Map<String, dynamic>>> search(String q) async =>
      List<Map<String, dynamic>>.from(await get('/api/search', {'q': q}) as List);

  Future<List<Map<String, dynamic>>> queue() async => List<Map<String, dynamic>>.from(await get('/api/queue') as List);

  Future<List<Map<String, dynamic>>> upcoming() async =>
      List<Map<String, dynamic>>.from(await get('/api/upcoming') as List);

  Future<List<Map<String, dynamic>>> recent([int n = 8]) async =>
      List<Map<String, dynamic>>.from(await get('/api/recent', {'n': '$n'}) as List);

  Future<Map<String, dynamic>> pauseState() async => Map<String, dynamic>.from(await get('/api/paused') as Map);

  /// [seasons] is used when [scope] is 'pick'.
  Future<Map<String, dynamic>> estimate(String kind, int id, String scope, bool uhd,
          {bool dub = false, List<int>? seasons}) async =>
      Map<String, dynamic>.from(await get('/api/estimate', {
        'kind': kind,
        'id': '$id',
        'scope': scope,
        'uhd': uhd ? '1' : '0',
        'dub': dub ? '1' : '0',
        if (seasons != null) 'seasons': seasons.join(','),
      }) as Map);

  Future<Map<String, dynamic>> request(String kind, int id,
          {required bool anime,
          String? scope,
          bool uhd = false,
          bool dub = false,
          bool watch = false,
          List<int>? seasons}) async =>
      Map<String, dynamic>.from(await post('/api/get', {
        'kind': kind,
        'id': id,
        'anime': anime,
        'scope': scope,
        'uhd': uhd,
        'dub': dub,
        'watch': watch,
        if (seasons != null) 'seasons': seasons,
      }) as Map);

  /// Search now for a movie, or a show's aired episodes that aren't downloaded (optionally one season).
  Future<Map<String, dynamic>> missing(String kind, int id, {int? season}) async => Map<String, dynamic>.from(
      await post('/api/missing', {'kind': kind, 'id': id, if (season != null) 'season': season}) as Map);

  // ---- Library management (the dashboard's Library page) ----
  Future<List<Map<String, dynamic>>> shows() async => List<Map<String, dynamic>>.from(await get('/api/shows') as List);

  Future<List<Map<String, dynamic>>> movies() async =>
      List<Map<String, dynamic>>.from(await get('/api/movies') as List);

  /// Tracked show: every new episode downloads when it airs.
  Future<dynamic> track(int id, bool on) => post('/api/track', {'id': id, 'on': on});

  Future<dynamic> upgrade(String kind, int id) => post('/api/upgrade', {'kind': kind, 'id': id});

  Future<dynamic> noUpgrade(String kind, int id) => post('/api/no-upgrade', {'kind': kind, 'id': id});

  Future<dynamic> allowUpgrades(String kind, int id) => post('/api/allow-upgrades', {'kind': kind, 'id': id});

  Future<dynamic> setUhd(String kind, int id, bool uhd) => post('/api/quality', {'kind': kind, 'id': id, 'uhd': uhd});

  /// Anime only. On: every episode without English audio is replaced by one that has it.
  Future<dynamic> setDub(String kind, int id, bool on) => post('/api/dub', {'kind': kind, 'id': id, 'on': on});

  Future<dynamic> subtitles(String kind, int id) => post('/api/subtitles', {'kind': kind, 'id': id});

  Future<dynamic> get4k(String kind, int id) => post('/api/get4k', {'kind': kind, 'id': id});

  /// Other copies of a download that could be used instead (with seeders, size, quality).
  Future<Map<String, dynamic>> sources(String hash) async =>
      Map<String, dynamic>.from(await get('/api/sources', {'hash': hash}, _trackerSearch) as Map);

  Future<dynamic> useSource(String hash, int pick) => post('/api/source', {'hash': hash, 'pick': pick});

  /// How many downloads run at once.
  Future<Map<String, dynamic>> setActive(int n) async =>
      Map<String, dynamic>.from(await post('/api/active', {'n': n}) as Map);

  Future<dynamic> delete(String kind, int id) => post('/api/delete', {'kind': kind, 'id': id, 'confirm': 'delete'});

  Future<void> itemAction(String hash, String action) => post('/api/item', {'hash': hash, 'action': action});

  Future<void> cancel({String? hash, String? group}) =>
      post('/api/cancel', {if (hash != null) 'hash': hash, if (group != null) 'group': group});

  Future<Map<String, dynamic>> setPaused(bool on) async =>
      Map<String, dynamic>.from(await post('/api/pause', {'on': on}) as Map);

  /// Download order by title: the `group` keys of [queue], first to last.
  Future<dynamic> setOrder(List<String> groups) => post('/api/order', {'keys': groups});

  /// The files inside one download: name, path, size, progress, skipped.
  Future<List<Map<String, dynamic>>> files(String hash) async =>
      List<Map<String, dynamic>>.from(await get('/api/files', {'hash': hash}) as List);

  // ---- Schedule, watchlist, drive ----
  /// {days, episodes, later, ended}: the next 30 days for every show, tracked or not.
  Future<Map<String, dynamic>> schedule() async => Map<String, dynamic>.from(await get('/api/schedule') as Map);

  /// Movies in the library that aren't out to download yet.
  Future<List<Map<String, dynamic>>> watchlist() async =>
      List<Map<String, dynamic>>.from(await get('/api/watchlist') as List);

  Future<dynamic> setWatchDownload(int movieId, bool on) => post('/api/watch-download', {'id': movieId, 'on': on});

  /// {reachable, missing, helper, requested, status}
  Future<Map<String, dynamic>> drive() async => Map<String, dynamic>.from(await get('/api/drive') as Map);

  Future<dynamic> remount() => post('/api/remount', {});

  /// Library totals (the "Libraries" and "On the drive" panels).
  Future<dynamic> library() => get('/api/library');

  /// {name, tailscaleIp}: used to link to Sonarr, Radarr and qBittorrent.
  Future<Map<String, dynamic>> site() async => Map<String, dynamic>.from(await get('/api/site') as Map);

  // ---- Per-title tools ----
  /// Searches the user started, keyed like the dashboard's jobKey: {state, text, kind, id, what, season}.
  Future<Map<String, dynamic>> jobs() async => Map<String, dynamic>.from(await get('/api/jobs') as Map);

  Future<List<Map<String, dynamic>>> episodes(int showId) async =>
      List<Map<String, dynamic>>.from(await get('/api/episodes', {'id': '$showId'}) as List);

  /// Which seasons download; [search] looks for their missing episodes now.
  Future<Map<String, dynamic>> setSeasons(int showId, List<int> seasons, {bool search = true}) async =>
      Map<String, dynamic>.from(
          await post('/api/seasons', {'id': showId, 'seasons': seasons, 'search': search}) as Map);

  /// Full-season packs on the trackers: {packs, searched}.
  Future<Map<String, dynamic>> packs(int showId) async =>
      Map<String, dynamic>.from(await get('/api/packs', {'id': '$showId'}, _trackerSearch) as Map);

  Future<Map<String, dynamic>> grabPack(int showId, String guid, int indexerId) async => Map<String, dynamic>.from(
      await post('/api/packs/grab', {'id': showId, 'guid': guid, 'indexerId': indexerId}, _trackerSearch) as Map);

  // ---- Uploading your own files (.mkv, .mp4, .srt) ----
  Future<dynamic> checkUpload(String name, int size) => get('/api/upload/check', {'name': name, 'size': '$size'});

  /// Streams the file, so a many-gigabyte video never sits in memory. Returns {id, type}.
  Future<Map<String, dynamic>> upload(String name, int size, Stream<List<int>> bytes,
      {void Function(double progress)? onProgress}) async {
    return _send((auth) async {
      final req = http.StreamedRequest('PUT', _uri('/api/upload', {'name': name}))
        ..headers.addAll({...auth, 'X-Requested-With': 'get'})
        ..followRedirects = false
        ..contentLength = size;
      final client = http.Client();
      try {
        final response = client.send(req);
        var sent = 0;
        // addStream waits for the socket, so progress follows what was really sent. If the server refuses the
        // upload early the connection drops; the response then carries the reason.
        req.sink
            .addStream(bytes.map((chunk) {
              sent += chunk.length;
              if (size > 0) onProgress?.call(sent / size);
              return chunk;
            }))
            .whenComplete(req.sink.close)
            .ignore();
        return Map<String, dynamic>.from(_decode(await http.Response.fromStream(await response)) as Map);
      } finally {
        client.close();
      }
    });
  }

  /// Hands over the sign-in for liked shows; does nothing unless the address is https and was saved for this server.
  Future<List<String>> linkJellyfin(String userId) async {
    final res = await _send<http.Response?>((auth) async {
      // Asked for once the route is known: each address may have been saved for another server.
      final t = (_useAway ? token : homeToken)?.call() ?? '';
      if (t.isEmpty || !isSafeAwayUrl(_useAway ? away : base)) return null;
      return _post(auth, '/api/jellyfin-link', {'token': t, 'userId': userId}, const Duration(seconds: 30));
    });
    if (res == null) return [];
    final result = _decode(res);
    return List<String>.from((result as Map?)?['tracked'] as List? ?? const []);
  }

  /// Files the upload into the library: {done} for a subtitle, {command} to follow for a video.
  Future<Map<String, dynamic>> importUpload(String uploadId, String kind, int itemId, {int? episode}) async =>
      Map<String, dynamic>.from(await post(
          '/api/upload/import',
          {'id': uploadId, 'kind': kind, 'item': itemId, if (episode != null) 'episode': episode},
          const Duration(minutes: 2)) as Map);

  Future<Map<String, dynamic>> uploadStatus(String uploadId, String kind, int command) async =>
      Map<String, dynamic>.from(
          await get('/api/upload/status', {'id': uploadId, 'kind': kind, 'command': '$command'}) as Map);
}

/// Liked shows are tracked by the media server itself: this hands it this device's Jellyfin sign-in once,
/// then the server checks every 15 minutes for liked shows and tracks them in Sonarr, whether or not the
/// app is open (and no app setting can switch it off). Returns any titles it tracked right away.
final trackLikedShowsProvider = FutureProvider.autoDispose<List<String>>((ref) => trackLikedShows(ref));

Future<List<String>> trackLikedShows(Ref ref) async {
  final api = ref.read(delugeApiProvider);
  final user = ref.read(userProvider);
  if (user == null) return [];
  return api.linkJellyfin(user.id);
}

/// "2.03:04:05" (qBittorrent) or "03:04:05" (Sonarr/Radarr) -> "2d 3h" / "3h 4m" / "4m".
String? formatEta(String? eta) {
  if (eta == null || eta.isEmpty) return null;
  final m = RegExp(r'^(?:(\d+)\.)?(\d+):(\d+):(\d+)').firstMatch(eta);
  if (m == null) return null;
  final d = int.parse(m.group(1) ?? '0'), h = int.parse(m.group(2)!), min = int.parse(m.group(3)!);
  if (d > 0) return '${d}d ${h}h';
  if (h > 0) return '${h}h ${min}m';
  return min > 0 ? '${min}m' : '<1m';
}

String formatBytes(num bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v < 10 && i > 0 ? 1 : 0)} ${units[i]}';
}
