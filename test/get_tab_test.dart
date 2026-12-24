import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/screens/deluge/get_reorder.dart';
import 'package:fladder/screens/deluge/get_screen.dart';
import 'package:fladder/screens/deluge/get_text.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';

Json download(String group, String hash, {String qstate = 'downloading', int line = 1, Json extra = const {}}) => {
      'group': group,
      'groupTitle': 'Title $group',
      'title': 'Title $group',
      'detail': 'S01E0$line',
      'hash': hash,
      'qstate': qstate,
      'line': line,
      'size': 4000000000,
      'left': 1000000000,
      'progress': 0.75,
      'episodes': 1,
      'seeds': 3,
      'seedsAll': 40,
      'peers': 1,
      'peersAll': 9,
      'speed': 2500000,
      'eta': '0.01:05:00',
      'indexer': 'Tracker (Jackett)',
      'sourceName': 'Some.Release.1080p',
      ...extra,
    };

/// Answers like the dashboard and records what would have been sent.
class FakeApi extends DelugeApi {
  FakeApi() : super('https://dash.example');
  final posts = <(String, Json)>[];
  List<Json> queueRows = [
    download('s1', 'a'),
    download('s1', 'b', qstate: 'queuedDL', line: 4),
    download('m2', 'c', qstate: 'queuedDL', line: 2),
    download('s3', 'd', qstate: 'stalledDL', line: 3, extra: {'pack': true, 'episodes': 12}),
  ];

  @override
  Future<dynamic> get(String path, [Map<String, String>? query, Duration timeout = Duration.zero]) async =>
      switch (path) {
        '/api/queue' => queueRows,
        '/api/paused' => {'paused': false, 'unfinished': 4, 'active': 3},
        '/api/drive' => {'reachable': false, 'helper': true, 'requested': false, 'status': null},
        '/api/library' => {
            'free': 500000000000,
            'total': 2000000000000,
            'libraries': [
              {'kind': 'show', 'label': 'TV shows', 'rule': 'English audio', 'count': 10, 'following': 4},
            ],
          },
        '/api/site' => {'name': 'server', 'tailscaleIp': ''},
        '/api/files' => [
            {'name': 'one.mkv', 'path': 'x/one.mkv', 'size': 2000000000, 'progress': 0.5, 'skipped': false},
            {'name': 'sample.mkv', 'path': 'x/sample.mkv', 'size': 2000000, 'progress': 0, 'skipped': true},
          ],
        '/api/sources' => {
            'current': {'speed': 1200000, 'seeds': 3, 'eta': '0.00:20:00'},
            'rejected': 2,
            'list': [
              {
                'title': 'Other.Release',
                'seeders': 90,
                'leechers': 4,
                'size': 3000000000,
                'blockedAt': 1,
                'blockedWhy': 'Slow'
              },
            ],
          },
        '/api/search' => [
            {'kind': 'show', 'id': 7, 'title': 'Found show', 'seasons': 3, 'have': false, 'anime': false, 'files': 0},
            {'kind': 'movie', 'id': 8, 'title': 'Future movie', 'upcoming': true, 'have': false, 'files': 0},
          ],
        '/api/estimate' => {'count': 20, 'each': 1000000000, 'total': 20000000000},
        '/api/schedule' => {
            'days': 30,
            'episodes': [
              {
                'show': 9,
                'title': 'Untracked show',
                'ep': 'S02E01',
                'name': 'Back',
                'air': DateTime.now().toUtc().toIso8601String(),
                'have': false,
                'tracked': false,
                'gets': false,
                'premiere': true,
              },
            ],
            'later': [
              {'show': 3, 'title': 'Later show', 'next': null, 'announced': 2, 'tracked': true},
            ],
          },
        '/api/watchlist' => [
            {
              'id': 88,
              'title': 'Waiting movie',
              'year': 2030,
              'gets': true,
              'releases': {'cinema': null}
            },
          ],
        _ => <dynamic>[],
      };

  @override
  Future<dynamic> post(String path, Json body, [Duration? timeout]) async {
    posts.add((path, body));
    return <String, dynamic>{'ok': true};
  }
}

Future<FakeApi> openTab(WidgetTester tester, Size size) async {
  final api = FakeApi();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final phone = size.width < 600;
  await tester.pumpWidget(ProviderScope(
    overrides: [
      delugeUrlProvider.overrideWith((ref) => api.base),
      delugeApiProvider.overrideWithValue(api),
      trackLikedShowsProvider.overrideWith((ref) async => const []),
    ],
    child: AdaptiveLayout(
      data: AdaptiveLayoutModel(
        viewSize: phone ? ViewSize.phone : ViewSize.desktop,
        layoutMode: LayoutMode.single,
        inputDevice: phone ? InputDevice.touch : InputDevice.pointer,
        platform: TargetPlatform.android,
        isDesktop: !phone,
        posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
        controller: const {},
        sideBarWidth: 0,
        topBarHeight: 0,
        statusBarHeight: 0,
      ),
      child: MaterialApp(
        theme: FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot),
        home: const GetScreen(),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return api;
}

/// Stops the polling timers.
Future<void> closeTab(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 2));
}

void main() {
  test('downloads are grouped by title in download order, finished ones last', () {
    final rows = [
      download('s3', 'done', qstate: 'stoppedUP', line: 0),
      download('s1', 'b', qstate: 'queuedDL', line: 5),
      download('m2', 'c', line: 2),
      download('s1', 'a', line: 1),
    ];
    final groups = groupsOf(rows);
    expect(groups.map((g) => g.key), ['s1', 'm2', 's3']);
    expect(groups.first.items.map((x) => x['hash']), ['a', 'b']);
    expect(groups.first.meta, '2 episodes · 1 downloading · 1 waiting');
    expect(groups[1].meta, 'Movie · 1 downloading');
    expect(groups.first.progress, 0.75);
    expect(groupsOf(rows, ['s3', 'm2']).map((g) => g.key), ['s3', 'm2', 's1']);
    expect(
        groupsOf([
          download('s4', 'p', extra: {'pack': true, 'episodes': 12}),
          download('s4', 'q', line: 2)
        ]).single.meta,
        '1 pack and 1 single file · 2 downloading');
  });

  test('state text says what the dashboard says', () {
    String state(String q, [Json extra = const {}]) => itemState(download('s1', 'a', qstate: q, line: 3, extra: extra));
    expect(state('downloading'), 'Downloading · 1 h 5 min · 1.0 GB left');
    expect(state('queuedDL'), 'Waiting · number 3 in line');
    expect(state('queuedDL', {'line': 0}), 'Waiting · in line');
    expect(state('queuedDL', {'atEnd': true}), 'Moved to the end by you · number 3 in line');
    expect(state('queuedDL', {'slow': 'moved'}), 'Slow · moved to the back · number 3 in line');
    expect(state('downloading', {'slow': 'moved'}), 'Slow · moved to the back · 1 h 5 min · 1.0 GB left');
    expect(state('downloading', {'problem': 'Stuck'}), 'Stuck');
    expect(state('downloading', {'problem': 'Stuck', 'heldPaused': true}), 'Paused by you · 1.0 GB left');
    expect(state('stoppedDL'), 'Paused · 1.0 GB left');
    expect(state('stalledUP'), 'Finished · waiting to be filed');
    expect(state('downloading', {'eta': null}), 'Downloading · — · 1.0 GB left');
  });

  test('swarm, summary, size check, links and days', () {
    expect(swarmText(download('s1', 'a')),
        '3 of 40 seeders connected · 1 of 9 peers connected · 2.5 MB/s · 4.0 GB · Tracker');
    expect(swarmText(download('s1', 'a', qstate: 'queuedDL', extra: {'peersAll': -1})),
        '40 seeders on the tracker · peers: not known yet · 4.0 GB · Tracker');
    expect(
        queueSummary([
          download('s1', 'a'),
          download('m2', 'b', extra: {'eta': '0.00:20:10'}),
          download('m3', 'c', extra: {'problem': 'Stuck', 'eta': null}),
        ]),
        '2 downloads across 3 titles · next done in 20 min · 1 needs a look');
    expect(sizeNotice({'count': 0, 'each': 0, 'total': 0}, false, 1), isNull);
    expect(sizeNotice({'count': 2, 'each': 6e9, 'total': 12e9}, false, 10e9)!.fits, isFalse);
    expect(sizeNotice({'count': 2, 'each': 6e9, 'total': 12e9}, false, null)!.fits, isTrue);
    expect(appLinks('https://dash.tailnet.ts.net', ''), isEmpty);
    expect(appLinks('https://dash.tailnet.ts.net', '192.0.2.1')['Sonarr'], 'http://192.0.2.1:8989');
    expect(appLinks('http://media.lan:8088', '')['qBittorrent'], 'http://media.lan:8090');
    final now = DateTime.now();
    expect(dayName(now), 'Today');
    expect(dayName(DateTime(now.year, now.month, now.day + 1)), 'Tomorrow');
    expect(releaseLine({'cinema': null}), 'Release date not announced');
  });

  testWidgets('dragging a grip moves the title; Esc puts it back; Up and Down do the same', (tester) async {
    final api = await openTab(tester, const Size(1280, 900));
    final grips = find.byIcon(Icons.drag_indicator_rounded);
    List<String> order() {
      final titles = ['s1', 'm2', 's3'];
      titles.sort(
          (a, b) => tester.getTopLeft(find.text('Title $a')).dy.compareTo(tester.getTopLeft(find.text('Title $b')).dy));
      return titles;
    }

    expect(order(), ['s1', 'm2', 's3']);

    var drag = await tester.startGesture(tester.getCenter(grips.first), kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, 12));
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(order().first, 'm2', reason: 'the others slide aside during the drag');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await drag.up();
    await tester.pump(const Duration(seconds: 1));
    expect(order(), ['s1', 'm2', 's3']);
    expect(api.posts, isEmpty);

    drag = await tester.startGesture(tester.getCenter(grips.first));
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, 12));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 600));
    expect(api.posts.single.$1, '/api/order');
    final sent = List<String>.from(api.posts.single.$2['keys']);
    expect(sent.first, 'm2');
    expect(sent.toSet(), {'s1', 'm2', 's3'});

    // The focus stays on the grip that was dragged. Two presses are sent as one order.
    api.posts.clear();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(order(), ['s1', 'm2', 's3'], reason: 'this fake server keeps its own order');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(order(), ['m2', 's1', 's3']);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(order(), ['m2', 's3', 's1']);
    await tester.pump(const Duration(milliseconds: 600));
    expect(api.posts.single.$2['keys'], ['m2', 's3', 's1']);
    await tester.pump(const Duration(seconds: 2));
    await closeTab(tester);
  });

  testWidgets('reduced motion: rows jump instead of sliding', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: ReorderColumn<String>(
          items: const ['a', 'b'],
          keyOf: (x) => x,
          labelOf: (x) => x,
          onReorder: (_) {},
          itemBuilder: (_, x, grip) => Row(children: [grip, Text(x)]),
        ),
      ),
    ));
    final drag = await tester.startGesture(tester.getCenter(find.byIcon(Icons.drag_indicator_rounded).first));
    await drag.moveBy(const Offset(0, 30));
    await drag.moveBy(const Offset(0, 10));
    await tester.pump();
    expect(tester.getTopLeft(find.byIcon(Icons.drag_indicator_rounded).first).dy, lessThan(48));
    await drag.up();
    await tester.pumpAndSettle();
  });

  for (final size in const [Size(360, 780), Size(800, 1100), Size(1280, 720)]) {
    testWidgets('every part of the tab opens at ${size.width.round()} wide', (tester) async {
      final api = await openTab(tester, size);
      expect(find.text("The external drive can't be reached."), findsOneWidget);
      expect(find.text('Remount drive'), findsOneWidget);

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      // A title stays open through a refresh, with its files.
      await tap(find.text('Title s1'));
      expect(find.text('Cancel all 2'), findsOneWidget);
      await tap(find.text('Files').first);
      expect(find.text('1 file · 2.0 GB · 1 skipped'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('Hide files'), findsOneWidget);

      await tap(find.text('Choose source').first);
      expect(find.text('Blocked once'), findsOneWidget);
      expect(find.text("2 other results didn't pass your rules."), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Blocked once'), findsNothing);

      await tap(find.text('Cancel all 2'));
      await tap(find.text('Yes, cancel'));
      expect(api.posts.last.$1, '/api/cancel');
      expect(api.posts.last.$2, {'group': 's1'});

      // Upcoming: track a show, switch a movie off, Esc goes back.
      await tap(find.text('Full schedule'));
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('2 new episodes announced, no date yet'), findsOneWidget);
      await tap(find.text('Track'));
      expect(api.posts.last.$2, {'id': 9, 'on': true});
      await tap(find.byType(Switch));
      expect(api.posts.last.$2, {'id': 88, 'on': false});
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Today'), findsNothing);

      await tap(find.text('View all'));
      expect(find.text('On the drive'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Find: chosen seasons are sent; a movie that isn't out goes on the watchlist without a size check.
      tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(SearchBar), 'found');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.text('Goes to TV shows · English audio'), findsOneWidget);
      await tap(find.text('All seasons'));
      await tap(find.text('Choose seasons…').last);
      await tap(find.text('S3'));
      await tap(find.text('Anime').first);
      expect(find.text('Goes to Anime · English subtitles'), findsOneWidget);
      // The button keeps spinning behind the question, so nothing settles here.
      await tester.ensureVisible(find.text('Get').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Get').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('About 20.0 GB to download'), findsOneWidget);
      await tester.tap(find.text('Download'));
      await tester.pumpAndSettle();
      expect(api.posts.last.$2['seasons'], [1, 3]);
      expect(api.posts.last.$2['anime'], true);
      await tap(find.text('Add to watchlist'));
      expect(api.posts.last.$2['watch'], true);
      expect(find.text('On your watchlist'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      if (find.text('Results for “found”').evaluate().isNotEmpty) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }
      expect(find.text('Results for “found”'), findsNothing);
      expect(tester.takeException(), isNull);
      await closeTab(tester);
    });
  }
}
