import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/screens/deluge/get_text.dart';
import 'package:fladder/screens/deluge/get_widgets.dart';
import 'package:fladder/widgets/shared/app_icon.dart';

/// The dashboard's Upcoming page: every show's next 30 days, the movie watchlist, and what comes back later.
class GetUpcomingScreen extends ConsumerStatefulWidget {
  const GetUpcomingScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GetUpcomingScreen()));

  @override
  ConsumerState<GetUpcomingScreen> createState() => _GetUpcomingScreenState();
}

class _GetUpcomingScreenState extends ConsumerState<GetUpcomingScreen> {
  Json? schedule;
  List<Json>? watchlist;
  String? scheduleError;
  String? watchError;

  /// Shows and movies with a request on its way ("show 9", "movie 88").
  final busy = <String>{};
  late final Timer poll;

  DelugeApi get api => ref.read(delugeApiProvider);

  @override
  void initState() {
    super.initState();
    load();
    poll = Timer.periodic(const Duration(minutes: 10), (_) => load());
  }

  @override
  void dispose() {
    poll.cancel();
    super.dispose();
  }

  Future<void> load() => Future.wait([loadSchedule(), loadWatchlist()]);

  Future<void> loadSchedule() async {
    try {
      schedule = await api.schedule();
      scheduleError = null;
    } catch (e) {
      scheduleError = errorText(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> loadWatchlist() async {
    try {
      watchlist = await api.watchlist();
      watchError = null;
    } catch (e) {
      watchError = errorText(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> run(String key, Future<dynamic> Function() action, Future<void> Function() reload) async {
    setState(() => busy.add(key));
    try {
      await action();
      await reload();
    } catch (e) {
      if (mounted) getToast(context, errorText(e));
    }
    if (mounted) setState(() => busy.remove(key));
  }

  Future<void> remove(Json x) async {
    if (!await askFirst(context, 'Remove ${x['title']}?', yes: 'Remove')) return;
    await run('movie ${x['id']}', () => api.delete('movie', x['id']), loadWatchlist);
  }

  Widget trackButton(int show, String title) {
    final sending = busy.contains('show $show');
    return TextButton(
      onPressed: sending ? null : () => run('show $show', () => api.track(show, true), loadSchedule),
      child: Text(sending ? 'Tracking…' : 'Track', semanticsLabel: sending ? null : 'Track $title'),
    );
  }

  String? get summary {
    final d = schedule, w = watchlist;
    if (d == null || w == null) return null;
    final episodes = List<Json>.from(d['episodes']);
    final coming = episodes.where((x) => x['have'] != true).length;
    final shows = episodes.map((x) => x['show']).toSet().length;
    return '${plural(coming, 'episode')} from ${plural(shows, 'show')} in the next ${d['days']} days · '
        '${plural(w.length, 'movie')} on your watchlist';
  }

  @override
  Widget build(BuildContext context) => GetPage(
        title: 'Upcoming',
        onRefresh: load,
        children: [
          Text(summary ?? 'Loading the schedule…', style: mutedStyle(context)),
          const SizedBox(height: 8),
          GetColumns(main: episodes(), side: [...movies(), const SizedBox(height: 16), ...later()]),
        ],
      );

  List<Widget> episodes() {
    final d = schedule;
    final days = byDay(List<Json>.from(d?['episodes'] as List? ?? const []));
    return [
      const GetHeading('Episodes', note: 'All your shows, tracked or not'),
      if (scheduleError != null)
        GetFailed("Couldn't load the schedule: $scheduleError", onRetry: loadSchedule)
      else if (d == null)
        const LinearProgressIndicator()
      else if (days.isEmpty)
        GetEmpty('No show in your library has an episode in the next ${d['days']} days.'),
      for (final day in days.entries) ...[
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Semantics(header: true, child: Text(dayName(day.key), style: Theme.of(context).textTheme.titleMedium)),
        ),
        for (final x in day.value)
          GetRow(
            poster: x['poster'],
            title: '${x['title'] ?? ''}',
            detail: [
              x['ep'],
              if ((x['name'] ?? '') != '') x['name'],
              if (x['premiere'] == true) 'Season premiere',
              if (x['finale'] != null) 'Finale',
            ].join(' · '),
            below: [
              GetPill(episodeState(x), positive: x['have'] == true || x['gets'] == true),
              if (episodeState(x) == 'Not tracked') trackButton(x['show'], '${x['title']}'),
            ],
            end: Text(TimeOfDay.fromDateTime(parseDate(x['air'])!).format(context), style: mutedStyle(context)),
          ),
      ],
    ];
  }

  List<Widget> movies() {
    final list = watchlist;
    return [
      GetHeading('Movie watchlist', note: list == null || list.isEmpty ? null : plural(list.length, 'movie')),
      if (watchError != null)
        GetFailed("Couldn't load the watchlist: $watchError", onRetry: loadWatchlist)
      else if (list == null)
        const LinearProgressIndicator()
      else if (list.isEmpty)
        const GetEmpty('No movies waiting. Search for one that isn’t out yet and press Add to watchlist.'),
      for (final x in list ?? const <Json>[])
        GetRow(
          poster: x['poster'],
          title: '${x['title']}${x['year'] != null ? ' (${x['year']})' : ''}',
          detail: releaseLine(x['releases'] == null ? null : Json.from(x['releases'])),
          below: [Text(x['gets'] == true ? 'Downloads when it’s out' : 'Not downloading', style: mutedStyle(context))],
          end: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Tooltip(
                message: x['gets'] == true ? 'Don’t download' : 'Download when out',
                child: Switch(
                  value: x['gets'] == true,
                  onChanged: busy.contains('movie ${x['id']}')
                      ? null
                      : (on) => run('movie ${x['id']}', () => api.setWatchDownload(x['id'], on), loadWatchlist),
                ),
              ),
              IconButton(
                tooltip: 'Remove ${x['title']} from the watchlist',
                color: Theme.of(context).colorScheme.error,
                onPressed: busy.contains('movie ${x['id']}') ? null : () => remove(x),
                icon: const AppIcon(AppGlyph.trash),
              ),
            ],
          ),
        ),
    ];
  }

  List<Widget> later() {
    if (schedule == null) return const [];
    final list = List<Json>.from(schedule!['later'] as List? ?? const []);
    return [
      const GetHeading('Coming back later'),
      if (list.isEmpty) const GetEmpty('Every running show has an episode in the next 30 days.'),
      for (final x in list)
        GetRow(
          poster: x['poster'],
          title: '${x['title'] ?? ''}',
          detail: laterText(x),
          below: [
            if (x['tracked'] != true) ...[const GetPill('Not tracked'), trackButton(x['show'], '${x['title']}')],
          ],
        ),
    ];
  }
}
