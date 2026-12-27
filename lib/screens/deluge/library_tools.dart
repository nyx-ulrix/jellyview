import 'dart:math';

export 'package:fladder/screens/deluge/get_text.dart' show errorText;

/// The dashboard's Library page rules without any UI (media-stack, app/static/app.js), so they can be tested.
typedef Json = Map<String, dynamic>;

List<Json> seasonsOf(Json show) => List<Json>.from(show['seasons'] as List? ?? const []);

int intOf(dynamic v) => v is num ? v.toInt() : (v == true ? 1 : 0);

// ---- Wording ----
/// Decimal units, like the dashboard and the drive's own label.
String gb(num b) => b >= 1e12 ? '${(b / 1e12).toStringAsFixed(2)} TB' : '${(b / 1e9).toStringAsFixed(1)} GB';

String fileSize(num n) => n >= 1e9
    ? gb(n)
    : n >= 1e6
        ? '${(n / 1e6).round()} MB'
        : '${max(1, (n / 1e3).round())} KB';

String plural(int n, String one) => '$n ${n == 1 ? one : '${one}s'}';

String _pad2(int n) => '$n'.padLeft(2, '0');

String epCode(Json e) => 'S${_pad2(e['s'] as int)}E${_pad2(e['e'] as int)}';

/// [1, 2, 3, 7] with 'E' -> "E01–E03, E07"
String ranges(String letter, Iterable<int> nums) {
  final out = <List<int>>[];
  for (final n in nums) {
    if (out.isNotEmpty && n == out.last[1] + 1) {
      out.last[1] = n;
    } else {
      out.add([n, n]);
    }
  }
  return out
      .map((r) => r[0] == r[1] ? '$letter${_pad2(r[0])}' : '$letter${_pad2(r[0])}–$letter${_pad2(r[1])}')
      .join(', ');
}

/// Which aired episodes are not on the drive, in the seasons chosen for download.
String missingText(Json show) => seasonsOf(show).where((r) => r['on'] == true).expand((r) {
      final missing = List<int>.from(r['missing'] as List? ?? const []);
      if (missing.isEmpty) return const <String>[];
      final season = 'S${_pad2(r['n'] as int)}', aired = intOf(r['aired']);
      return [missing.length == aired && aired > 2 ? '$season all $aired' : '$season ${ranges('E', missing)}'];
    }).join(' · ');

// ---- Size check ----
class SizeEstimate {
  final int count;
  final double each;
  const SizeEstimate(this.count, this.each);
  double get total => count * each;
}

num _runtime(Json x, int fallback) => intOf(x['runtime']) == 0 ? fallback : x['runtime'] as num;

/// 1080p web: about 2.7 GB an hour.
double perEpisode(Json show) => max(0.4, _runtime(show, 30) * 0.045) * 1e9;
double perMovie(Json movie) => max(2.0, _runtime(movie, 120) * 0.06) * 1e9;

/// What this show's files really weigh, once there are any.
double _usualEpisode(Json show) =>
    intOf(show['have']) == 0 ? perEpisode(show) : (show['size'] as num? ?? 0) / intOf(show['have']);

/// [what] is a job name: missing (optionally one [season]), upgrade or upgrade4k.
/// Episodes that are here without English audio, in a show set to English dub (or [asked] to be).
int dubsWanted(Json x, {bool asked = false}) => asked || x['dub'] == true ? intOf(x['dubNeed']) : 0;

SizeEstimate libEstimate(String kind, Json x, String what, {int? season}) {
  final movie = kind == 'movie';
  if (what == 'upgrade4k') {
    return SizeEstimate(movie ? 1 : intOf(x['below4k']), (movie ? perMovie(x) : perEpisode(x)) * 2.5);
  }
  if (movie) return SizeEstimate(1, perMovie(x));
  if (what == 'upgrade') return SizeEstimate(intOf(x['lowres']), perEpisode(x));
  if (season == null) {
    return SizeEstimate(
        intOf(x['airedOn']) - intOf(x['haveOn']) + dubsWanted(x, asked: what == 'dub'), _usualEpisode(x));
  }
  final row = seasonsOf(x).where((r) => r['n'] == season).firstOrNull ?? const {};
  return SizeEstimate(intOf(row['aired']) - intOf(row['have']), _usualEpisode(x));
}

/// What switching to these seasons would download now.
SizeEstimate seasonsEstimate(Json show, Set<int> chosen) => SizeEstimate(
    seasonsOf(show).where((r) => chosen.contains(r['n'])).fold(0, (n, r) => n + (r['missing'] as List).length),
    _usualEpisode(show));

// ---- Jobs ----
String jobKey(String kind, int id, String what, [int? season]) => '$kind:$id:$what:${season ?? ''}';

/// The search the user started for this title, or what is downloading however it was started.
Json? jobOf(Json jobs, String kind, Json x, String what, [int? season]) {
  final job = jobs[jobKey(kind, x['id'] as int, what, season)];
  if (job is Map) return Json.from(job);
  final row = season == null ? x : seasonsOf(x).where((r) => r['n'] == season).firstOrNull;
  final n = intOf(row?['queued']);
  return what == 'missing' && n > 0 ? {'state': 'getting', 'text': 'Downloading $n'} : null;
}

// ---- Uploads ----
/// Reads the episode out of a file name: S02E05, 2x05, or " - 05" counted across the whole show.
Json? guessEpisode(String name, List<Json> eps) {
  final m = RegExp(r's(\d{1,2})[ ._-]*e(\d{1,3})', caseSensitive: false).firstMatch(name) ??
      RegExp(r'\bs(\d{1,2}) - (\d{1,3})\b', caseSensitive: false).firstMatch(name) ??
      RegExp(r'\b(\d{1,2})x(\d{2,3})\b').firstMatch(name);
  if (m != null) {
    final s = int.parse(m[1]!), e = int.parse(m[2]!);
    return eps.where((x) => x['s'] == s && x['e'] == e).firstOrNull;
  }
  final number = RegExp(r' - (\d{1,3})\b').firstMatch(name);
  if (number == null) return null;
  final hits = eps.where((x) => (x['s'] as int) > 0 && x['e'] == int.parse(number[1]!)).toList();
  return hits.length == 1 ? hits.single : null;
}
