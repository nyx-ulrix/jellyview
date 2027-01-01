import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/models/settings/video_player_settings.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/screens/video_player/video_shortcuts.dart';
import 'package:fladder/util/input_handler.dart';
import 'package:fladder/util/localization_helper.dart';

class VideoPlayerScreenshotIndicator extends ConsumerStatefulWidget {
  const VideoPlayerScreenshotIndicator({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => VideoPlayerScreenshotIndicatorState();
}

class VideoPlayerScreenshotIndicatorState extends ConsumerState<VideoPlayerScreenshotIndicator> {
  RestartableTimer? timer;
  bool _hidingSubtitles = false;

  bool visible = false;
  bool screenshotTaken = false;
  bool isCleanScreenshot = false;

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void onTimerEnd() {
    setState(() {
      visible = false;
    });

    timer?.cancel();
    timer = null;
  }

  void onTakeScreenshot(bool cleanScreenshot) async {
    if (cleanScreenshot && _hidingSubtitles) return;
    bool result;
    final current = ref.read(playBackModel.notifier);
    final helper = ref.read(playbackModelHelper);
    final players = ref.read(videoPlayerProvider.notifier);

    final playbackModel = ref.read(playBackModel);
    final selectedSubs = playbackModel?.mediaStreams?.currentSubStream ?? SubStreamModel.no();
    if (cleanScreenshot && selectedSubs.index != -1) {
      final player = ref.read(videoPlayerProvider);
      final stopRequests = player.stopRequests;
      bool stillPlaying() => player.stopRequests == stopRequests && current.state?.item.id == playbackModel?.item.id;
      Future<void> pick(SubStreamModel track) =>
          helper.change(playbackModel, player.withoutRemembering(() => playbackModel?.setSubtitle(track, player)),
              subtitle: true);
      _hidingSubtitles = true;
      try {
        await pick(SubStreamModel.no());
        // A converted stream starts over without them: there is no picture until it plays again, or is ready if paused.
        bool starting() {
          final state = player.lastState;
          return state != null && state.position == Duration.zero && (state.playing || state.buffering);
        }

        for (var i = 0; i < 100 && stillPlaying() && starting(); i++) {
          await Future.delayed(const Duration(milliseconds: 100));
        }
        result = await players.takeScreenshot();
      } finally {
        try {
          if (stillPlaying()) await pick(selectedSubs);
        } finally {
          _hidingSubtitles = false;
        }
      }
    } else {
      result = await players.takeScreenshot();
    }

    if (!mounted) return;

    if (timer == null) {
      timer = RestartableTimer(const Duration(milliseconds: 500), () => onTimerEnd());
    } else {
      timer?.reset();
    }

    setState(() {
      visible = true;
      screenshotTaken = result;
      isCleanScreenshot = cleanScreenshot;
    });
  }

  @override
  Widget build(BuildContext context) {
    return InputHandler<VideoHotKeys>(
      autoFocus: false,
      listenRawKeyboard: true,
      keyMap: videoShortcuts(ref),
      keyMapResult: (result) => _onKey(result),
      child: IgnorePointer(
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 500),
          opacity: visible ? 1 : 0,
          child: Center(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8.0,
                  children: [
                    const Icon(Icons.image),
                    Text(
                      screenshotTaken
                          ? isCleanScreenshot
                              ? context.localized.screenshotCleanTaken
                              : context.localized.screenshotTaken
                          : context.localized.errorTakingScreenshot,
                      style: Theme.of(context).textTheme.bodyMedium,
                    )
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void takeScreenshot() {
    onTakeScreenshot(false);
  }

  void takeScreenshotClean() {
    onTakeScreenshot(true);
  }

  bool _onKey(VideoHotKeys value) {
    switch (value) {
      case VideoHotKeys.takeScreenshot:
        takeScreenshot();
        return true;
      case VideoHotKeys.takeScreenshotClean:
        takeScreenshotClean();
        return true;
      default:
        return false;
    }
  }
}
