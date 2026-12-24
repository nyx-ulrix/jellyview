import 'dart:io';

import 'package:flutter/material.dart';

import 'package:background_downloader/background_downloader.dart' show TaskStatus;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/models/syncing/download_stream.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/models/syncing/sync_settings_model.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/screens/syncing/show_downloads_screen.dart';
import 'package:fladder/screens/syncing/widgets/download_row.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';

import 'next_episode_at_end_test.dart' show episode;

class _FakeSync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _FakeSync() : super(SyncSettingsModel());

  final removed = <String>[];

  @override
  Future<SyncedItem> deleteFullSyncFiles(SyncedItem syncedItem, String? task) async {
    removed.add(syncedItem.id);
    return syncedItem;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final folder = Directory.systemTemp.createTempSync('downloads_test');
  tearDownAll(() => folder.deleteSync(recursive: true));

  test('a download needs a full folder path', () {
    const id = '0123456789abcdef0123456789abcdef';
    expect(syncItemDirectory(folder, id).isAbsolute, isTrue);
    expect(() => syncItemDirectory(null, id), throwsStateError);
    expect(() => syncItemDirectory(Directory(''), id), throwsStateError);
    expect(() => syncItemDirectory(Directory(id), id), throwsStateError);
    expect(() => syncItemDirectory(folder, '..'), throwsArgumentError);
  });

  SyncedItem item(int number) => SyncedItem(
        id: 'ep$number',
        parentId: 'show',
        userId: 'me',
        path: folder.path,
        videoFileName: 'ep$number.mkv',
        itemModel: episode(number),
      );

  Future<_FakeSync> show(WidgetTester tester) async {
    final sync = _FakeSync();
    DownloadStream running(String id) => DownloadStream(id: id, task: id, status: TaskStatus.running, progress: 0.4);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        syncProvider.overrideWith((ref) => sync),
        downloadTasksProvider('ep1').overrideWith((ref) => running('ep1')),
        downloadTasksProvider('ep2').overrideWith((ref) => running('ep2')),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => AdaptiveLayout(
          data: const AdaptiveLayoutModel(
            viewSize: ViewSize.tablet,
            layoutMode: LayoutMode.single,
            inputDevice: InputDevice.touch,
            platform: TargetPlatform.android,
            isDesktop: false,
            posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Column(children: [
            for (final n in [1, 2]) DownloadRow(item: item(n), onTap: () {})
          ]),
        ),
      ),
    ));
    await tester.pump();
    return sync;
  }

  testWidgets('tapping the icon of one downloading episode cancels only that one', (tester) async {
    final sync = await show(tester);
    await tester.tap(find.byTooltip('Cancel download').last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(sync.removed, isEmpty, reason: 'asks first');
    await tester.tap(find.text('Cancel download'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(sync.removed, ['ep2']);
  });

  testWidgets('"Keep downloading" and a file that finished meanwhile are left alone', (tester) async {
    final sync = await show(tester);
    await tester.tap(find.byTooltip('Cancel download').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Keep downloading'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(sync.removed, isEmpty);

    await tester.tap(find.byTooltip('Cancel download').first);
    await tester.pump(const Duration(milliseconds: 400));
    File('${folder.path}/ep1.mkv').writeAsStringSync('x');
    await tester.tap(find.text('Cancel download'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(sync.removed, isEmpty);
  });

  test('an unchanged poll does not count as a change', () {
    DownloadStream at(double progress) =>
        DownloadStream(id: 'a', task: 'a', status: TaskStatus.running, progress: progress);
    expect(at(0.5), at(0.5));
    expect(at(0.5), isNot(at(0.6)));
  });

  test('episodes and films are not containers', () => expect(isDownloadContainer(episode(1)), isFalse));
}
