import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/user_provider.dart';

/// Client for the "We have Deluge at home" dashboard (nyx-ulrix/media-stack, app/server.py).
/// The server only answers the home network / Tailscale and has no login, so no credentials are sent.
const _urlKey = 'delugeUrl';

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
  ref.read(sharedPreferencesProvider).setString(_urlKey, clean);
  ref.read(delugeUrlProvider.notifier).state = clean;
}

final delugeApiProvider = Provider<DelugeApi>((ref) => DelugeApi(ref.watch(delugeUrlProvider)));

class DelugeApi {
  DelugeApi(this.base);
  final String base;

  /// Searching every tracker can take a minute or two.
  static const _trackerSearch = Duration(minutes: 4);

  Uri _uri(String path, [Map<String, String>? query]) {
    final uri = Uri.parse(base);
    if (uri.scheme != 'https' && uri.scheme != 'http')
      throw const FormatException('Set the media server address first.');
    return uri.replace(path: path, queryParameters: query);
  }

  Future<dynamic> get(String path, [Map<String, String>? query, Duration timeout = const Duration(seconds: 20)]) async {
    final res = await http.get(_uri(path, query)).timeout(timeout);
    return _decode(res);
  }

  /// POSTs need this header plus JSON; the server rejects anything else (its CSRF guard).
  Future<dynamic> post(String path, Map<String, dynamic> body) async {
    final res = await http
        .post(_uri(path),
            headers: {'X-Requested-With': 'get', 'Content-Type': 'application/json'}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 30));
    return _decode(res);
  }

  dynamic _decode(http.Response res) {
    final data = res.body.isEmpty ? null : jsonDecode(res.body);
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
  Future<Map<String, dynamic>> estimate(String kind, int id, String scope, bool uhd, {List<int>? seasons}) async =>
      Map<String, dynamic>.from(await get('/api/estimate', {
        'kind': kind,
        'id': '$id',
        'scope': scope,
        'uhd': uhd ? '1' : '0',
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
      await post('/api/packs/grab', {'id': showId, 'guid': guid, 'indexerId': indexerId}) as Map);

  // ---- Uploading your own files (.mkv, .mp4, .srt) ----
  Future<dynamic> checkUpload(String name, int size) => get('/api/upload/check', {'name': name, 'size': '$size'});

  /// Streams the file, so a many-gigabyte video never sits in memory. Returns {id, type}.
  Future<Map<String, dynamic>> upload(String name, int size, Stream<List<int>> bytes,
      {void Function(double progress)? onProgress}) async {
    final req = http.StreamedRequest('PUT', _uri('/api/upload', {'name': name}))
      ..headers['X-Requested-With'] = 'get'
      ..contentLength = size;
    final client = http.Client();
    try {
      final response = client.send(req);
      var sent = 0;
      // addStream waits for the socket, so progress follows what was really sent. If the server refuses the
      // upload early the connection drops; the response then carries the reason.
      final body = req.sink.addStream(bytes.map((chunk) {
        sent += chunk.length;
        if (size > 0) onProgress?.call(sent / size);
        return chunk;
      })).whenComplete(req.sink.close);
      body.ignore();
      return Map<String, dynamic>.from(_decode(await http.Response.fromStream(await response)) as Map);
    } finally {
      client.close();
    }
  }

  /// Files the upload into the library: {done} for a subtitle, {command} to follow for a video.
  Future<Map<String, dynamic>> importUpload(String uploadId, String kind, int itemId, {int? episode}) async =>
      Map<String, dynamic>.from(await post('/api/upload/import',
          {'id': uploadId, 'kind': kind, 'item': itemId, if (episode != null) 'episode': episode}) as Map);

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
  if (api.base.isEmpty || user == null || user.credentials.token.isEmpty) return [];
  final result = await api.post('/api/jellyfin-link', {'token': user.credentials.token, 'userId': user.id});
  return List<String>.from((result as Map?)?['tracked'] as List? ?? const []);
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
