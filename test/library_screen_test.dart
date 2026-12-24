import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/screens/deluge/get_library_screen.dart';

base class _FakeFile extends PlatformFile {
  _FakeFile(this.name);
  @override
  final String name;
  @override
  Uri get uri => Uri.file('/$name');
  @override
  Never get xFile => throw UnimplementedError();
  @override
  int? lengthSync() => 3000000;
  @override
  Future<int?> length() async => 3000000;
  @override
  Future<Uint8List> readAsBytes() => throw StateError('a whole video must never be read into memory');
  @override
  Stream<Uint8List> readAsByteStream() => const Stream.empty();
}

class _FakePicker extends FilePickerPlatform {
  @override
  Future<List<PlatformFile>> pickFiles({
    Object? dialogTitle,
    Object? initialDirectory,
    Object? type,
    Object? allowedExtensions,
    Object? onFileLoading,
    Object? compressionQuality,
    Object? androidOptions,
    Object? darwinOptions,
    Object? windowsOptions,
    Object? linuxOptions,
    Object? webOptions,
  }) async =>
      [_FakeFile('Example.S02E01.mkv'), _FakeFile('mystery.srt')];
}

/// Answers like the dashboard, with made-up titles, and remembers what was asked for.
class _FakeApi extends DelugeApi {
  _FakeApi() : super('http://fake');
  final posts = <(String, Map<String, dynamic>)>[];
  Map<String, dynamic> jobsNow = {};
  final sending = Completer<Map<String, dynamic>>();

  @override
  Future<Map<String, dynamic>> upload(String name, int size, Stream<List<int>> bytes,
      {void Function(double progress)? onProgress}) {
    onProgress?.call(0.42);
    return sending.future;
  }

  @override
  Future<dynamic> get(String path, [Map<String, String>? query, Duration timeout = Duration.zero]) async =>
      switch (path) {
        '/api/shows' => [
            {
              'id': 7, 'title': 'Example Show With Quite A Long Title', 'year': 2020, 'by': 'Network',
              'anime': false, //
              'monitored': true, 'status': 'ended', 'size': 20e9, 'have': 10, 'aired': 22, 'haveOn': 10, 'airedOn': 14,
              'uhd': true, 'below4k': 5, 'noUpgrade': 2, 'runtime': 60, 'path': '/data/media/tv/Example', 'queued': 0,
              'lowres': 3, 'subsMissing': 4,
              'seasons': [
                {'n': 1, 'have': 10, 'aired': 10, 'on': true, 'missing': <int>[], 'queued': 0},
                {
                  'n': 2,
                  'have': 0,
                  'aired': 4,
                  'on': true,
                  'missing': [1, 2, 3, 4],
                  'queued': 0
                },
                {
                  'n': 3,
                  'have': 0,
                  'aired': 8,
                  'on': false,
                  'missing': [1, 2, 3, 4, 5, 6, 7, 8],
                  'queued': 0
                },
              ],
            }
          ],
        '/api/movies' => [
            {
              'id': 9, 'title': 'Example Movie', 'have': false, 'released': true, 'size': 0, 'runtime': 100, //
              'lowres': false, 'path': '/data/media/movies/Example',
            }
          ],
        '/api/jobs' => jobsNow,
        '/api/library' => {'free': 500e9, 'total': 2e12},
        '/api/drive' => {'reachable': true, 'helper': true, 'requested': false, 'status': null},
        '/api/episodes' => [
            {'id': 201, 's': 2, 'e': 1, 'title': 'Pilot', 'hasFile': false, 'aired': true},
            {'id': 101, 's': 1, 'e': 1, 'title': 'Start', 'hasFile': true, 'aired': true},
          ],
        '/api/packs' => {
            'searched': [2],
            'packs': [
              <String, dynamic>{
                'guid': 'g', 'indexerId': 1, 'title': 'Example.S02', 'size': 9e9, 'seeders': 1, 'indexer': 'Tracker', //
                'seasons': [2], 'fills': 4, 'problems': ['Covers several seasons'], 'downloading': false,
              }
            ],
          },
        '/api/upload/check' => {'ok': true},
        '/api/upload/status' => {'finished': true, 'ok': true, 'state': 'completed'},
        _ => throw Exception('unexpected $path'),
      };

  @override
  Future<dynamic> post(String path, Map<String, dynamic> body, [Duration? timeout]) async {
    posts.add((path, body));
    return {'ok': true, 'command': 5, 'locked': true, 'searching': 12, 'cancelled': 1};
  }
}

void main() {
  late _FakeApi api;

  Future<void> open(WidgetTester tester, Size size) async {
    api = _FakeApi();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [delugeApiProvider.overrideWithValue(api)],
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(onPressed: () => GetLibraryScreen.open(context), child: const Text('open')),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> esc(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> menu(WidgetTester tester, String item) async {
    await tap(tester, find.byTooltip('More for Example Show With Quite A Long Title'));
    await tap(tester, find.text(item).last);
  }

  for (final (name, size) in [
    ('phone', const Size(360, 740)),
    ('tablet', const Size(800, 1100)),
    ('laptop', const Size(1366, 720)),
  ]) {
    testWidgets('every panel opens without overflow and Esc closes it, then the page: $name', (tester) async {
      await open(tester, size);
      expect(find.textContaining('1 show and 1 movie · 20.0 GB on the drive · 1 tracked · 1 show missing 4 episodes'),
          findsOneWidget);
      expect(find.text('Incomplete (1)'), findsOneWidget);
      for (final (item, inside) in [
        ('Seasons', 'Season 3'),
        ('Full packs', 'Download pack'),
        ('Upload your own files', 'Choose several files'),
        ('Delete', 'Cancel'),
      ]) {
        await menu(tester, item);
        expect(find.text(inside), findsOneWidget);
        await esc(tester);
        expect(find.text(inside), findsNothing);
      }
      expect(api.posts, isEmpty);
      await esc(tester);
      expect(find.text('open'), findsOneWidget);
    });
  }

  testWidgets('Esc in the search box clears it, leaves it, then goes back', (tester) async {
    await open(tester, const Size(1366, 720));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('zzz');
    await tester.pumpAndSettle();
    expect(find.text('Nothing here matches “zzz”.'), findsOneWidget);
    await esc(tester);
    expect(find.text('S2 0/4'), findsOneWidget);
    await esc(tester);
    expect(find.text('Manage library'), findsOneWidget);
    await esc(tester);
    expect(find.text('Manage library'), findsNothing);
  });

  testWidgets('a season asks first, then shows live status until it is done', (tester) async {
    await open(tester, const Size(360, 740));
    await tap(tester, find.text('S2 0/4'));
    expect(find.text('About 8.0 GB to download'), findsOneWidget);
    expect(find.text('4 episodes at about 2.0 GB each. 500.0 GB free on the drive.'), findsOneWidget);
    await esc(tester);
    expect(api.posts, isEmpty);

    await tap(tester, find.text('S2 0/4'));
    api.jobsNow = {
      'show:7:missing:2': {'state': 'failed', 'text': 'Nothing found'}
    };
    await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Download has the focus
    await tester.pumpAndSettle();
    expect(api.posts.single.$2, {'kind': 'show', 'id': 7, 'season': 2});
    expect(find.text('S2 · searching…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.text('S2 0/4 · retry'), findsOneWidget);
  });

  testWidgets('unsaved seasons are asked about, and saving says what happened', (tester) async {
    await open(tester, const Size(1366, 720));
    await menu(tester, 'Seasons');
    await tap(tester, find.text('Season 3'));
    await esc(tester);
    expect(find.text('Discard your season choice?'), findsOneWidget);
    await tap(tester, find.text('Keep editing'));
    await tap(tester, find.text('Save'));
    await tap(tester, find.text('Download'));
    expect(api.posts.single.$2['seasons'], [1, 2, 3]);
    expect(find.text('Saved. Searching for 12 missing episodes. Cancelled 1 download from seasons you switched off.'),
        findsOneWidget);
  });

  testWidgets('Enter on the delete dialog cancels', (tester) async {
    await open(tester, const Size(360, 740));
    await menu(tester, 'Delete');
    expect(find.text('10 episodes · 20.0 GB'), findsOneWidget);
    expect(find.text('external drive › media/tv/Example'), findsOneWidget);
    expect(find.text('Tracked: new episodes stop too'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(api.posts, isEmpty);
  });

  testWidgets('movies can be searched for again and packs downloaded', (tester) async {
    await open(tester, const Size(800, 1100));
    await menu(tester, 'Full packs');
    await tap(tester, find.text('Download pack'));
    await tap(tester, find.text('Download'));
    expect(find.text('Downloading · source locked'), findsOneWidget);
    await esc(tester);
    await tap(tester, find.text('Movies (1)'));
    expect(find.textContaining('Tracked'), findsNothing);
    await tap(tester, find.text('Search again'));
    await tap(tester, find.text('Download'));
    expect(api.posts.last.$2, {'kind': 'movie', 'id': 9});
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('files are matched by name, uploaded with progress, and leaving meanwhile asks', (tester) async {
    FilePickerPlatform.instance = _FakePicker();
    await open(tester, const Size(360, 740));
    await menu(tester, 'Upload your own files');
    await tap(tester, find.text('Choose several files'));
    expect(find.widgetWithText(OutlinedButton, 'S02E01 Pilot'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Which episode?'), findsOneWidget);
    await tap(tester, find.widgetWithText(FilledButton, 'Upload').last);
    expect(find.text('Choose which episode this file is first.'), findsOneWidget);
    await tap(tester, find.text('Remove').last);

    await tap(tester, find.widgetWithText(FilledButton, 'Upload'));
    expect(find.text('Uploading · 42%'), findsOneWidget);
    await esc(tester);
    expect(find.text('Stop uploading?'), findsOneWidget);
    await tap(tester, find.text('Stay'));

    api.sending.complete({'id': 'abc', 'type': 'mkv'});
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text("Done. It's in your library."), findsOneWidget);
    expect(api.posts.single.$2, {'id': 'abc', 'kind': 'show', 'item': 7, 'episode': 201});
    await esc(tester);
    expect(find.text('Choose several files'), findsNothing);
  });
}
