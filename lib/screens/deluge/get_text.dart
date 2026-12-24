import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' show DateUtils;

import 'package:collection/collection.dart';
import 'package:http/http.dart' show ClientException;
import 'package:intl/intl.dart';

/// The dashboard's wording and grouping (media-stack app/static/app.js), kept free of widgets so it can be tested.

typedef Json = Map<String, dynamic>;

final _finished = RegExp(r'^(stoppedUP|pausedUP|uploading|stalledUP|queuedUP|checkingUP|forcedUP)$');
final _paused = RegExp(r'^(stoppedDL|pausedDL)$');
final _downloading = RegExp(r'^(downloading|forcedDL)$');

String _qstate(Json x) => '${x['qstate'] ?? ''}';
num _num(dynamic v) => v is num ? v : 0;

String plural(num n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';

String errorText(Object e) => switch (e) {
      TimeoutException() => 'The server took too long to answer.',
      SocketException() || TlsException() || ClientException() => "Can't reach the server.",
      FormatException() => e.message,
      _ => '$e'.replaceFirst('Exception: ', ''),
    };

/// Decimal sizes, as the dashboard shows them.
String gb(num b) => b >= 1e12 ? '${(b / 1e12).toStringAsFixed(2)} TB' : '${(b / 1e9).toStringAsFixed(1)} GB';

String fileSize(num n) {
  if (n >= 1e9) return '${(n / 1e9).toStringAsFixed(1)} GB';
  if (n >= 1e6) return '${(n / 1e6).round()} MB';
  return '${(n / 1e3).round().clamp(1, 1000)} KB';
}

String speedText(num bps) => bps >= 1e6 ? '${(bps / 1e6).toStringAsFixed(1)} MB/s' : '${(bps / 1000).round()} kB/s';

/// "2.03:04:05" or "03:04:05"; null when there is no estimate.
Duration? _etaDuration(dynamic t) {
  final m = RegExp(r'(?:(\d+)\.)?(\d+):(\d+):(\d+)').firstMatch('${t ?? ''}');
  if (m == null) return null;
  return Duration(
      days: int.parse(m[1] ?? '0'), hours: int.parse(m[2]!), minutes: int.parse(m[3]!), seconds: int.parse(m[4]!));
}

String etaText(dynamic t) {
  final mins = _etaDuration(t)?.inMinutes;
  if (mins == null) return '—';
  if (mins < 1) return 'under 1 min';
  return mins < 60 ? '$mins min' : '${mins ~/ 60} h ${mins % 60} min';
}

String ago(DateTime date) {
  final d = DateTime.now().difference(date);
  if (d.inMinutes < 60) return '${d.inMinutes.clamp(1, 59)} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return DateFormat.MMMd().format(date);
}

DateTime? parseDate(dynamic iso) => iso is String ? DateTime.tryParse(iso)?.toLocal() : null;

// ---- Downloading ----

/// One show or movie with all its downloads.
class DownloadGroup {
  DownloadGroup(this.key, this.title, this.poster, this.items);
  final String key;
  final String title;
  final String? poster;
  final List<Json> items;

  int _count(bool Function(Json x) test) => items.where(test).length;
  num get size => items.fold(0, (n, x) => n + _num(x['size']));
  num get left => items.fold(0, (n, x) => n + _num(x['left']));
  double get progress => size > 0 ? (1 - left / size).clamp(0.0, 1.0).toDouble() : 0;
  int get active => _count((x) => _downloading.hasMatch(_qstate(x)) || _qstate(x) == 'metaDL');
  int get problems => _count((x) => x['problem'] != null);

  String get meta {
    final packs = _count((x) => x['pack'] == true);
    final singles = items.length - packs;
    final episodes = items.fold<num>(0, (n, x) => n + (_num(x['episodes']) == 0 ? 1 : _num(x['episodes'])));
    final counts = {
      'downloading': active,
      'stalled': _count((x) => _qstate(x) == 'stalledDL'),
      'waiting': _count((x) => _qstate(x) == 'queuedDL'),
      'paused': _count((x) => _paused.hasMatch(_qstate(x))),
      'finished': _count((x) => _finished.hasMatch(_qstate(x))),
      'need a look': problems,
    };
    return [
      // A multi-season pack's episode count isn't known in full, so a title with packs counts downloads instead.
      if (!key.startsWith('s'))
        'Movie'
      else if (packs > 0)
        [plural(packs, 'pack'), if (singles > 0) plural(singles, 'single file')].join(' and ')
      else
        plural(episodes, 'episode'),
      for (final e in counts.entries)
        if (e.value > 0) '${e.value} ${e.key}',
    ].join(' · ');
  }
}

/// Place in qBittorrent's line. Finished downloads have none, so they sort last.
num _line(Json x) => _num(x['line']) > 0 ? _num(x['line']) : double.infinity;

/// Downloads by title, in download order. [order] (group keys) wins while a new order is on its way to the server.
List<DownloadGroup> groupsOf(List<Json> queue, [List<String>? order]) {
  final groups = [
    for (final e in groupBy(queue, (Json x) => '${x['group'] ?? x['hash']}').entries)
      DownloadGroup(e.key, '${e.value.first['groupTitle'] ?? e.value.first['title'] ?? ''}',
          (e.value.first['groupPoster'] ?? e.value.first['poster']) as String?, e.value),
  ];
  // mergeSort is stable: equal places keep the server's order instead of jumping about on every refresh.
  for (final g in groups) {
    mergeSort(g.items, compare: (a, b) => _line(a).compareTo(_line(b)));
  }
  num place(DownloadGroup g) {
    if (order == null) return _line(g.items.first);
    final i = order.indexOf(g.key);
    return i < 0 ? double.infinity : i;
  }

  mergeSort(groups, compare: (a, b) => place(a).compareTo(place(b)));
  return groups;
}

bool isPaused(Json x) => x['heldPaused'] == true || _paused.hasMatch(_qstate(x));

/// Still downloading (or waiting to): can be paused, moved and locked.
bool isUnfinished(Json x) => _num(x['progress']) < 1 && !_qstate(x).endsWith('UP');

String itemState(Json x) {
  final q = _qstate(x);
  final left = '${gb(_num(x['left']))} left';
  final line = _num(x['line']) > 0 ? 'number ${x['line']} in line' : null;
  if (x['heldPaused'] == true) return 'Paused by you · $left';
  if (_paused.hasMatch(q)) return 'Paused · $left';
  if (x['problem'] != null) return '${x['problem']}';
  if (_finished.hasMatch(q)) return 'Finished · waiting to be filed';
  if (x['slow'] == 'moved') {
    return 'Slow · moved to the back · ${q == 'queuedDL' ? line ?? 'waiting' : '${etaText(x['eta'])} · $left'}';
  }
  if (q == 'queuedDL') {
    return x['atEnd'] == true ? 'Moved to the end by you · ${line ?? 'waiting'}' : 'Waiting · ${line ?? 'in line'}';
  }
  if (q == 'stalledDL') return 'Stalled · looking for seeders';
  if (q == 'metaDL') return 'Starting';
  if (_downloading.hasMatch(q)) return 'Downloading · ${etaText(x['eta'])} · $left';
  return _num(x['progress']) >= 1 ? 'Finishing' : left;
}

/// True when [itemState] is showing the problem text.
bool showsProblem(Json x) => x['problem'] != null && !isPaused(x);

/// Seeders and peers, live speed, size and tracker of one download.
String swarmText(Json x) {
  final q = _qstate(x);
  final running = _downloading.hasMatch(q) || q == 'metaDL' || q == 'stalledDL';
  String count(dynamic now, dynamic all, String word) {
    final known = all is num && all >= 0;
    if (running) return known ? '${now ?? 0} of $all $word connected' : '${now ?? 0} $word connected';
    return known ? '$all $word on the tracker' : '$word: not known yet';
  }

  return [
    count(x['seeds'], x['seedsAll'], 'seeders'),
    count(x['peers'], x['peersAll'], 'peers'),
    if (running) speedText(_num(x['speed'])),
    if (_num(x['size']) > 0) gb(x['size']),
    if (x['indexer'] != null) '${x['indexer']}'.replaceFirst(RegExp(r' \(Jackett\)$'), ''),
  ].join(' · ');
}

String kindLabel(Json x) {
  final seasons = _num(x['seasons']), episodes = _num(x['episodes']);
  if (x['pack'] == true) return 'Pack · ${seasons > 1 ? '$seasons seasons' : '$episodes episodes'}';
  return episodes > 1 ? 'File · $episodes episodes' : 'Single file';
}

/// The line under the title: how much is going on, and what finishes next.
String queueSummary(List<Json> queue, {bool paused = false}) {
  final stuck = queue.where((x) => x['problem'] != null).length;
  final next =
      queue.where((x) => _downloading.hasMatch(_qstate(x))).map((x) => _etaDuration(x['eta'])).nonNulls.minOrNull;
  return [
    if (paused) 'Downloads paused',
    if (queue.isEmpty)
      'Nothing downloading right now.'
    else ...[
      '${plural(queue.length - stuck, 'download')} across ${plural(groupsOf(queue).length, 'title')}',
      if (next != null) 'next done in ${etaText('$next')}',
      if (stuck > 0) '$stuck need${stuck == 1 ? 's' : ''} a look',
    ],
  ].join(' · ');
}

/// "Now: ..." above the list of other sources.
String currentSource(Json now) => [
      'Now: ${speedText(_num(now['speed']))}',
      '${now['seeds'] ?? 0} seeders connected',
      if (now['eta'] != null) '${etaText(now['eta'])} left',
    ].join(' · ');

// ---- Find ----

const scopes = {
  'all': 'All seasons',
  'latest': 'Latest season',
  'future': 'New episodes only',
  'pick': 'Choose seasons…'
};

/// Where a title is filed and what language rule it gets.
String routeText(String kind, bool anime, String verb) {
  final (label, rule) = switch ((kind, anime)) {
    ('movie', false) => ('Movies', 'English audio'),
    ('movie', true) => ('Movies', 'English subtitles (anime)'),
    (_, false) => ('TV shows', 'English audio'),
    (_, true) => ('Anime', 'English subtitles'),
  };
  return '$verb $label · $rule';
}

/// The size check before a Get: null when there is nothing to say.
({bool fits, String title, String detail})? sizeNotice(Json? est, bool movie, num? free) {
  final total = _num(est?['total']);
  if (total <= 0) return null;
  final what = movie ? 'movie' : 'episodes';
  final count = _num(est!['count']);
  final fits = free == null || free <= 0 || total < free;
  return (
    fits: fits,
    title: fits ? 'About ${gb(total)} to download' : 'Not enough space: needs about ${gb(total)}',
    detail: [
      count > 1 ? '$count $what at about ${gb(_num(est['each']))} each.' : '1 ${movie ? what : 'episode'}.',
      if (free != null && free > 0) '${gb(free)} free on the drive.',
    ].join(' '),
  );
}

/// Sonarr, Radarr and qBittorrent. Through the tailnet they are on the server's Tailscale address, so without one
/// there is nothing to link to; at home they are on the dashboard's own address.
Map<String, String> appLinks(String base, String? tailscaleIp) {
  final own = Uri.tryParse(base)?.host ?? '';
  final host = own.endsWith('.ts.net') ? InternetAddress.tryParse(tailscaleIp ?? '')?.address ?? '' : own;
  if (host.isEmpty) return const {};
  return {'Sonarr': 'http://$host:8989', 'Radarr': 'http://$host:7878', 'qBittorrent': 'http://$host:8090'};
}

// ---- Upcoming ----

String shortDate(DateTime d) => (d.year == DateTime.now().year ? DateFormat.MMMd() : DateFormat.yMMMd()).format(d);

String dayName(DateTime d) {
  final now = DateTime.now();
  // UTC so a clock change never makes a day 23 hours long.
  final days = DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  return switch (days) { 0 => 'Today', 1 => 'Tomorrow', _ => DateFormat.MMMMEEEEd().format(d) };
}

/// Episodes by local day, in order.
Map<DateTime, List<Json>> byDay(List<Json> episodes) => groupBy(
      episodes.where((x) => parseDate(x['air']) != null),
      (x) => DateUtils.dateOnly(parseDate(x['air'])!),
    );

String episodeState(Json x) {
  if (x['have'] == true) return 'Downloaded';
  if (x['gets'] == true) return 'Downloads when it airs';
  return x['tracked'] == true ? 'Not downloading' : 'Not tracked';
}

String releaseLine(Json? r) {
  final parts = [
    for (final (key, label) in const [('cinema', 'Cinemas'), ('digital', 'Digital'), ('disc', 'Disc')])
      if (parseDate(r?[key]) case final date?) '$label ${shortDate(date)}',
  ];
  return parts.isEmpty ? 'Release date not announced' : parts.join(' · ');
}

String laterText(Json x) {
  if (parseDate(x['next']) case final next?) return 'Next episode ${shortDate(next)}';
  final announced = _num(x['announced']);
  return announced > 0 ? '${plural(announced, 'new episode')} announced, no date yet' : 'No new episodes announced';
}

// ---- The drive ----

bool driveBusy(Json d) => d['requested'] == true || (d['status'] as Map?)?['state'] == 'running';

String driveNote(Json d) {
  final st = (d['status'] as Map?) ?? const {};
  final recent = DateTime.now().millisecondsSinceEpoch / 1000 - _num(st['at']) < 600;
  if (driveBusy(d)) return st['message'] != null ? '${st['message']}…' : 'Asking the laptop to remount the drive…';
  if (st['state'] == 'failed' && recent) return 'Remount failed: ${st['message']}.';
  if (st['state'] == 'done' && recent) return 'Remounted. The apps can see the drive again.';
  return '';
}
