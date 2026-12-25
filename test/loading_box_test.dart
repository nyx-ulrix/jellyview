import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/playback/direct_playback_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/item_base_model/play_item_helpers.dart';
import 'package:fladder/util/poster_defaults.dart';
import 'package:fladder/wrappers/media_control_wrapper.dart';

import 'next_episode_at_end_test.dart' show episode;

final _model = Completer<PlaybackModel?>();
final _loaded = Completer<bool>();
int _stops = 0, _loads = 0, _opened = 0;

class _Helper extends Fake implements PlaybackModelHelper {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.memberName == #createPlaybackModel ? _model.future : super.noSuchMethod(invocation);
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref) {
    state = _Wrapper(ref: ref);
  }

  @override
  Future<bool> loadPlaybackItem(PlaybackModel model, Duration startPosition) {
    _loads++;
    ref.read(playBackModel.notifier).state = model;
    return _loaded.future;
  }

  @override
  Future<void> openPlayer(BuildContext context) async => _opened++;
}

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref});

  @override
  Future<void> stop({bool keepMediaSession = false}) async => _stops++;
}

void main() {
  testWidgets('Back while a video is loading closes only the loading box', (tester) async {
    final EpisodeModel item = episode(1);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        videoPlayerProvider.overrideWith(_Player.new),
        playbackModelHelper.overrideWithValue(_Helper()),
      ],
      child: AdaptiveLayout(
        data: const AdaptiveLayoutModel(
          viewSize: ViewSize.phone,
          layoutMode: LayoutMode.single,
          inputDevice: InputDevice.touch,
          platform: TargetPlatform.android,
          isDesktop: false,
          posterDefaults: PosterDefaults(size: 200, ratio: 0.67),
          controller: {},
          sideBarWidth: 0,
          topBarHeight: 0,
          statusBarHeight: 0,
        ),
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(onPressed: () => item.play(context, ref), child: const Text('page')),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('page'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(Dialog), findsOneWidget);
    _model.complete(DirectPlaybackModel(item: item, media: null, queue: [item]));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_loads, 1);

    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(Dialog), findsNothing);

    _loaded.complete(true);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('page'), findsOneWidget, reason: 'the page under the box went with it');
    expect(_opened, 0);
    expect(_stops, greaterThan(0));
  });
}
