import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/jellyfin/enum_models.dart';
import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/items/overview_model.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/models/syncing/sync_settings_model.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/screens/shared/detail_scaffold.dart';
import 'package:fladder/screens/shared/media/episode_posters.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';

import 'next_episode_at_end_test.dart' show episode;

class _NoDownloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoDownloads() : super(SyncSettingsModel());

  @override
  Stream<SyncedItem?> watchItem(String id) => Stream.value(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final width in [360.0, 1200.0]) {
    testWidgets('a long season builds only what is in view and opens at the next episode: $width', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final episodes = [
        for (var i = 1; i <= 200; i++)
          episode(i).copyWith(
            name: i.isEven ? 'Episode $i' : 'A very long title that takes up more than two lines $i ' * 4,
            location: ItemLocation.filesystem,
            userData: UserData(played: i < 100),
            overview: OverviewModel(
              summary: i % 3 == 0 ? '' : 'Something happens in this one. ' * 30,
              runTime: const Duration(minutes: 30),
            ),
          )
      ];
      await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          syncProvider.overrideWith((ref) => _NoDownloads()),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveLayout(
            data: AdaptiveLayoutModel(
              viewSize: width < 600 ? ViewSize.phone : ViewSize.tablet,
              layoutMode: LayoutMode.single,
              inputDevice: InputDevice.pointer,
              platform: TargetPlatform.windows,
              isDesktop: false,
              posterDefaults: const PosterDefaults(size: 200, ratio: 0.67),
              controller: const {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: Material(
              child: CustomScrollView(
                slivers: [
                  const SliverToBoxAdapter(child: SizedBox(height: 300)),
                  SliverContent(EpisodePosters(
                    vertical: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    playEpisode: (_) {},
                    episodes: episodes,
                  )),
                ],
              ),
            ),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      expect(find.byType(EpisodePoster).evaluate().length, lessThan(30));

      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'no row is taller than its place');
      expect(find.textContaining('100. Episode 100'), findsOneWidget);
      final top = tester.getTopLeft(find.textContaining('100. Episode 100')).dy;
      expect(top, inInclusiveRange(0, 300));

      await tester.longPress(find.textContaining('100. Episode 100'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected', skipOffstage: false), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('1 selected', skipOffstage: false), findsNothing, reason: 'back ends the selection first');
      expect(find.byType(EpisodePosters, skipOffstage: false), findsOneWidget);
    });
  }
}
