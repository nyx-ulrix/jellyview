import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/audio_model.dart';
import 'package:fladder/models/media_playback_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/models/playback/playback_queue_state.dart';
import 'package:fladder/models/settings/video_player_settings.dart';
import 'package:fladder/providers/low_resource_provider.dart';
import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/settings/video_player_settings_provider.dart';
import 'package:fladder/wrappers/media_control_wrapper.dart';

final mediaPlaybackProvider = StateProvider<MediaPlaybackModel>((ref) => MediaPlaybackModel());

final playBackModel = StateProvider<PlaybackModel?>((ref) => null);

/// A video covers the whole app: pages behind it hold their updates, rebuilding them made it stutter. (Full-screen music
/// leaves the page beside it in view.)
final watchingVideoProvider = Provider<bool>((ref) =>
    ref.watch(mediaPlaybackProvider.select((value) => value.state == VideoPlayerState.fullScreen)) &&
    ref.watch(playBackModel.select((value) => value?.item)) is! AudioModel);

final videoPlayerProvider = StateNotifierProvider<VideoPlayerNotifier, MediaControlsWrapper>((ref) {
  final videoPlayer = VideoPlayerNotifier(ref);
  videoPlayer.init();
  return videoPlayer;
});

class VideoPlayerNotifier extends StateNotifier<MediaControlsWrapper> {
  VideoPlayerNotifier(this.ref) : super(MediaControlsWrapper(ref: ref));

  final Ref ref;

  List<StreamSubscription> subscriptions = [];

  late final mediaState = ref.read(mediaPlaybackProvider.notifier);

  MediaPlaybackModel get playbackState => ref.read(mediaPlaybackProvider);

  void applySettingsChanged(VideoPlayerSettingsModel settings) {
    final currentItem = ref.read(playBackModel)?.item;
    if (currentItem != null) {
      state.applyReplayGain(
        currentItem,
        settings: settings,
      );
    }
  }

  AppLifecycleListener? _lifecycle;

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  Future<void> init() async {
    _lifecycle ??= AppLifecycleListener(onPause: () => state.leaveApp(), onResume: () => state.returnToApp());
    await state.stop();
    await state.dispose();
    await state.init();

    for (final s in subscriptions) {
      s.cancel();
    }
    subscriptions.clear();

    final subscription = state.stateStream.listen((value) {
      updateBuffering(value.buffering);
      updateBuffer(value.buffer);
      updatePlaying(value.playing);
      updatePosition(value.position);
      updateDuration(value.duration);
      if (value.failed && !playbackState.errorPlaying && playbackState.state != VideoPlayerState.disposed) {
        // The mini player and the music player have nowhere to show it.
        if (playbackState.state == VideoPlayerState.minimized || ref.read(playBackModel)?.item is AudioModel) {
          state.stop();
        } else {
          mediaState.update((state) => state.copyWith(errorPlaying: true));
        }
      }
    });

    subscriptions.add(subscription);
  }

  Future<void> updateBuffering(bool event) async {
    // The old video is paused, not loading, while the next one is asked for.
    final buffering = event || ref.read(playbackModelHelper).preparing;
    mediaState.update((state) => state.buffering == buffering ? state : state.copyWith(buffering: buffering));
  }

  Future<void> updateBuffer(Duration buffer) async {
    mediaState.update(
      (state) => (state.buffer - buffer).inSeconds.abs() < 1
          ? state
          : state.copyWith(
              buffer: buffer,
            ),
    );
  }

  Future<void> updateDuration(Duration duration) async {
    // Not known yet while a video is opened: skipping ahead in it would go to 0:00.
    if (duration == Duration.zero) return;
    mediaState.update((state) {
      return (state.duration - duration).inSeconds.abs() < 1
          ? state
          : state.copyWith(
              duration: duration,
            );
    });
  }

  Future<void> updatePlaying(bool event) async {
    final currentState = playbackState;
    if (!state.hasPlayer || currentState.playing == event) return;
    if (currentState.state == VideoPlayerState.disposed) return;
    mediaState.update(
      (state) => state.copyWith(playing: event),
    );
    ref.read(playBackModel)?.updatePlaybackPosition(currentState.position, event, ref);
  }

  Future<void> updatePosition(Duration event) async {
    // Players say 0:00 until the video is loaded: passing that on erased the saved place.
    if (event == Duration.zero) return;
    if (!state.hasPlayer) return;
    if (playbackState.playing == false) return;
    final currentState = playbackState;
    if (currentState.state == VideoPlayerState.disposed) return;
    final currentPosition = currentState.position;

    if ((currentPosition - event).inSeconds.abs() < 1) return;

    final position = event;

    final lastPosition = currentState.lastPosition;
    final diff = (position.inMilliseconds - lastPosition.inMilliseconds).abs();

    if (diff > const Duration(seconds: 10).inMilliseconds) {
      mediaState.update((value) => value.copyWith(
            position: event,
            lastPosition: position,
          ));
      ref.read(playBackModel)?.updatePlaybackPosition(position, playbackState.playing, ref);
    } else {
      mediaState.update((value) => value.copyWith(
            position: event,
          ));
    }
  }

  /// Goes up with each video that is loaded: an older one that is still loading gives way.
  int _loads = 0;

  /// Music still being set up. It brings its own player, so nothing else loads before that is done.
  Future<void>? _musicLoading;

  /// How the player was shown when a load stopped it: a second load started meanwhile only sees it closed.
  ({VideoPlayerState state, int stopRequests})? _stoppedByLoad;

  Future<bool> loadPlaybackItem(PlaybackModel model, Duration startPosition, {bool play = true}) async {
    final load = ++_loads;
    final stopRequests = state.stopRequests;
    var before = playbackState.state;
    if (before == VideoPlayerState.disposed && _stoppedByLoad?.stopRequests == stopRequests) {
      before = _stoppedByLoad!.state;
    }
    // Only a video keeps the next one small: music has no other place to be.
    if (before == VideoPlayerState.minimized && ref.read(playBackModel)?.item is AudioModel) {
      before = VideoPlayerState.disposed;
    }
    _stoppedByLoad = (state: before, stopRequests: stopRequests);
    bool givesWay() => load != _loads || state.stopRequests != stopRequests;
    await _musicLoading;
    if (givesWay()) return false;
    final playing = ref.read(playBackModel);
    // One that was closed stays there until the server has heard about it.
    final sameItem = before != VideoPlayerState.disposed && playing?.item.id == model.item.id;
    playing?.dispose();
    await state.stop(keepMediaSession: true);
    // No player opens after a failure, unless one is open: pages holding back their updates would wait forever.
    // Its page can also have been left for the mini player meanwhile.
    bool open(VideoPlayerState now) => before == VideoPlayerState.fullScreen && now == VideoPlayerState.fullScreen;
    void failed() => mediaState.update((state) => state.copyWith(
          state: open(state.state) ? VideoPlayerState.fullScreen : VideoPlayerState.disposed,
          fullScreen: open(state.state),
          buffering: false,
          errorPlaying: true,
        ));
    if (givesWay()) return false;
    // The same video again, in another quality for one, keeps its speed.
    if (!sameItem) {
      ref.read(playbackRateProvider.notifier).state = 1.0;
      unawaited(state.setSpeed(1.0));
    }
    ref.read(subtitleTimingOffsetProvider.notifier).state = Duration.zero; //reset subtitle offset on new video

    // In the mini player the next video stays there: full screen has no screen of its own then.
    final useMinimizedPlayer = before == VideoPlayerState.minimized ||
        model.item.type == FladderItemType.audio ||
        model.mediaStreams?.videoStreams.isEmpty == true;
    final effectiveStartPosition = await model.resolvedStartPosition(startPosition);
    if (givesWay()) return false;

    mediaState.update((state) => state.copyWith(
          state: useMinimizedPlayer ? VideoPlayerState.minimized : VideoPlayerState.fullScreen,
          fullScreen: !useMinimizedPlayer,
          buffering: true,
          errorPlaying: false,
          skippedSegments: {},
          position: effectiveStartPosition,
          duration: model.item.overview.runTime ?? Duration.zero,
          lastPosition: effectiveStartPosition,
        ));

    final media = model.media;
    PlaybackModel? newPlaybackModel = model;

    if (media != null) {
      ref.read(playBackModel.notifier).update((state) => newPlaybackModel);
      try {
        await state.loadVideo(model, effectiveStartPosition, play);
      } catch (_) {
        if (!givesWay()) {
          failed();
          if (playbackState.state == VideoPlayerState.disposed) await state.stop();
        } else if (load == _loads) {
          await state.stop(); // Closed meanwhile.
        }
        rethrow;
      }
      if (state.stopRequests != stopRequests) {
        if (load == _loads) await state.stop();
        return false;
      }
      if (givesWay()) return false;
      await state.setVolume(ref.read(videoPlayerSettingsProvider).volume);
      if (sameItem) await state.setSpeed(ref.read(playbackRateProvider)); // MDK opens every video at 1x.
      if (givesWay()) return false;

      await state.setAudioTrack(null, model);
      if (givesWay()) return false;
      await state.setSubtitleTrack(null, model);
      if (givesWay()) return false;

      if (play && state.wantsPlaying) await state.play();
      return true;
    }

    failed();
    return false;
  }

  Future<bool> loadAudioPlaybackItem(
    PlaybackModel model,
    List<ItemBaseModel> queue,
    int currentIndex,
    Duration startPosition,
  ) async {
    final load = ++_loads; // A video still loading gives way to the music.
    final stopRequests = state.stopRequests;
    bool givesWay() => load != _loads || state.stopRequests != stopRequests;
    await _musicLoading;
    final currentPlayerState = ref.read(mediaPlaybackProvider).state;
    final keepFullScreenLayout = currentPlayerState == VideoPlayerState.fullScreen;
    final playbackSettings = ref.read(mediaPlaybackProvider);

    final initializedQueueState = PlaybackQueueState.fromQueue(
      queue,
      initialItemId: queue[currentIndex.clamp(0, queue.length - 1)].id,
      shuffleEnabled: playbackSettings.shuffleEnabled,
      repeatMode: playbackSettings.repeatMode,
    );
    final queuedModel = model.updatePlaybackQueue(initializedQueueState);
    final effectiveStartPosition = await queuedModel.resolvedStartPosition(startPosition);
    if (givesWay()) return false;

    // A video makes way for it, and its place is saved.
    final playing = ref.read(playBackModel);
    if (playing != null && playing.item is! AudioModel) {
      await state.stop(keepMediaSession: true);
      if (givesWay()) return false;
    }

    ref.read(playBackModel.notifier).update((state) => queuedModel);
    ref.read(playbackRateProvider.notifier).state = 1.0;

    mediaState.update((state) => state.copyWith(
          state: keepFullScreenLayout ? VideoPlayerState.fullScreen : VideoPlayerState.minimized,
          fullScreen: keepFullScreenLayout,
          buffering: true,
          errorPlaying: false,
          skippedSegments: {},
          position: effectiveStartPosition,
          duration: queuedModel.item.overview.runTime ?? Duration.zero,
        ));

    final loading = state.loadAudioQueue(queue, currentIndex, effectiveStartPosition, true, givesWay: givesWay);
    _musicLoading = loading.then((_) {}, onError: (_) {});
    await loading;
    if (givesWay()) return false;
    await state.setSpeed(1.0);
    await state.setVolume(ref.read(videoPlayerSettingsProvider).volume);

    final plays = state.wantsPlaying;
    mediaState.update((state) => state.copyWith(
          buffering: false,
          playing: plays,
          position: effectiveStartPosition,
          duration: queuedModel.item.overview.runTime ?? Duration.zero,
        ));
    return true;
  }

  Future<void> reorderAudioQueueSection(
    AudioQueueSection section,
    int oldIndex,
    int newIndex,
  ) async {
    await state.reorderAudioQueueSection(section, oldIndex, newIndex);
  }

  Future<void> addToTemporaryQueue(List<ItemBaseModel> items) async {
    if (items.isEmpty) return;
    // What was closed stays there until the server has heard about it.
    bool nothingPlaying() => ref.read(playBackModel) == null || playbackState.state == VideoPlayerState.disposed;
    if (nothingPlaying()) {
      final stopRequests = state.stopRequests;
      final model = await ref.read(playbackModelHelper).createPlaybackModel(null, items.first, libraryQueue: items);
      if (model == null || state.stopRequests != stopRequests) return;
      if (nothingPlaying()) {
        await loadAudioPlaybackItem(model, items, 0, Duration.zero);
        return;
      }
    }
    await state.addToTemporaryQueue(items);
  }

  Future<void> clearTemporaryQueue() async {
    state.clearTemporaryQueue();
  }

  Future<void> removeAudioQueueItem(ItemBaseModel item) async {
    await state.removeAudioQueueItem(item.id);
  }

  Future<void> removeAudioQueueSectionItem(
    AudioQueueSection section,
    int sectionIndex,
  ) async {
    await state.removeAudioQueueSectionItem(section, sectionIndex);
  }

  Future<void> playAudioQueueItem(ItemBaseModel item) async {
    if (ref.read(playBackModel) == null) return;
    await state.jumpToQueueItem(item);
  }

  Future<void> openPlayer(BuildContext context) async {
    if (ref.read(lowResourceModeProvider)) PaintingBinding.instance.imageCache.clear();
    return state.openPlayer(context);
  }

  Future<bool> takeScreenshot() async {
    final syncPath = ref.read(clientSettingsProvider).syncPath;
    // Early return here if we don't have a set/valid path. Skips actually taking the screenshot
    // which would be discarded.
    if (syncPath == null) {
      return false;
    }

    final screenshotsPath = p.join(syncPath, "Screenshots");
    final screenshotBuf = await state.takeScreenshot();

    if (screenshotBuf != null) {
      final savePathDirectory = Directory(screenshotsPath);

      // Should we try to create the directory instead?
      if (!await savePathDirectory.exists()) {
        return false;
      }

      final fileExtension = "png";
      final paddingAmount = 3;

      int maxNumber = 0;

      await for (var file in savePathDirectory.list()) {
        final finalSegment = file.uri.pathSegments.last;

        if (file is File && p.extension(finalSegment) == ".$fileExtension") {
          final match = RegExp(r'(\d+)').firstMatch(finalSegment);

          if (match != null) {
            final fileNumber = int.parse(match.group(0)!);

            if (fileNumber > maxNumber) {
              maxNumber = fileNumber;
            }
          }
        }
      }

      maxNumber += 1;

      final maxNumberStr = maxNumber.toString().padLeft(paddingAmount, '0');
      final screenshotName = '$maxNumberStr.$fileExtension';
      final screenshotPath = p.join(screenshotsPath, screenshotName);

      final screenshotFile = File(screenshotPath);
      await screenshotFile.writeAsBytes(screenshotBuf);

      return true;
    }

    return false;
  }
}
