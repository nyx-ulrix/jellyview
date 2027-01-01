import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:audio_service/audio_service.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smtc_windows/smtc_windows.dart' if (dart.library.html) 'package:fladder/stubs/web/smtc_web.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/audio_model.dart';
import 'package:fladder/models/items/channel_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/item_stream_model.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/media_playback_model.dart';
import 'package:fladder/models/playback/audio_prefetch_buffer.dart';
import 'package:fladder/models/playback/audio_url_resolver.dart';
import 'package:fladder/models/playback/direct_playback_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/models/playback/playback_queue_state.dart';
import 'package:fladder/models/playback/transcode_playback_model.dart';
import 'package:fladder/models/settings/video_player_settings.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/audio_lyrics_provider.dart';
import 'package:fladder/providers/connectivity_provider.dart' hide ConnectionState;
import 'package:fladder/providers/live_tv_provider.dart';
import 'package:fladder/providers/low_resource_provider.dart';
import 'package:fladder/providers/sync/auto_sync_provider.dart';
import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/settings/subtitle_settings_provider.dart';
import 'package:fladder/providers/settings/video_player_settings_provider.dart';
import 'package:fladder/providers/show_tracks_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/providers/window_title_provider.dart';
import 'package:fladder/src/video_player_helper.g.dart' hide PlaybackState;
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/util/refresh_state.dart';
import 'package:fladder/wrappers/players/base_player.dart';
import 'package:fladder/wrappers/players/lib_mdk.dart'
    if (dart.library.html) 'package:fladder/stubs/web/lib_mdk_web.dart';
import 'package:fladder/wrappers/multi_window_media_session.dart';
import 'package:fladder/wrappers/players/lib_mpv.dart';
import 'package:fladder/wrappers/players/native_player.dart';
import 'package:fladder/wrappers/players/player_states.dart';

part 'audio_queue_handler.dart';

class MediaControlsWrapper extends BaseAudioHandler implements VideoPlayerControlsCallback {
  MediaControlsWrapper({required this.ref});

  BasePlayer? _player;
  BasePlayer? _previousPlayer;
  final StreamController<PlayerState> _stateController = StreamController.broadcast();
  StreamSubscription<PlayerState>? _playerStateSubscription;

  bool get hasPlayer => _player != null;

  PlayerOptions? get backend => switch (_player) {
        LibMPV _ => PlayerOptions.libMPV,
        LibMDK _ => PlayerOptions.libMDK,
        _ => null,
      };

  Stream<PlayerState> get stateStream => _stateController.stream;
  PlayerState? get lastState => _player?.lastState;
  bool get wantsPlaying => _player?.wantsPlaying ?? true;

  /// Nothing is open that could play.
  bool get _failed => (_player?.lastState.failed ?? false) || ref.read(mediaPlaybackProvider).errorPlaying;

  Widget? subtitleWidget(bool showOverlay, {GlobalKey? controlsKey}) =>
      _player?.subtitles(showOverlay, controlsKey: controlsKey);
  Widget? videoWidget(Key key, BoxFit fit) => _player?.videoWidget(key, fit);

  final Ref ref;

  List<StreamSubscription> subscriptions = [];
  ProviderSubscription? _subtitleSettingsSubscription;
  SMTCWindows? smtc;

  bool initializedWrapper = false;
  bool _isStopped = false;
  bool _isNewPlayback = false;
  bool _isAudioQueueMode = false;
  bool _audioQueueTransitioning = false;

  /// What was asked for during a transition. Null while there is none.
  List<Future<void> Function()>? _waitingTransitions;

  /// The pauses when the transition was asked for.
  int _transitionPauses = 0;

  /// Whether the app is catching up with a track mpv went on to by itself, which it can do again meanwhile.
  bool _followingPlaylist = false;
  int _queueStarts = 0;

  /// Goes up with each track that replaces mpv's playlist, and how many of those are still being opened.
  int _playlistOpens = 0;
  int _playlistsOpening = 0;
  bool _audioQueueCompletionPending = false;
  bool _wakelockEnabled = false;
  bool _wasCompleted = false;

  /// Goes up each time the player is closed, so a video still loading at that moment doesn't start afterwards.
  int stopRequests = 0;

  AudioPrefetchBuffer? _prefetchBuffer;
  List<ItemBaseModel> _mpvPlaylistItems = [];
  int _mpvPlaylistCurrentIndex = 0;
  StreamSubscription<int>? _playlistIndexSub;
  bool _syncingPlaylist = false;
  bool _syncPlaylistPending = false;
  bool _audioQueueRefillInProgress = false;
  bool _audioQueueSourceDepleted = false;
  int _audioQueueNextStartIndex = 0;

  Future<void> init() async {
    if (!initializedWrapper) {
      initializedWrapper = true;
      if (!kIsWeb && Platform.isAndroid) {
        VideoPlayerControlsCallback.setUp(this);
      }
      if (MultiWindowMediaSession.supported) {
        MultiWindowMediaSession.instance.attach(this);
      } else {
        await AudioService.init(
          builder: () => this,
          config: const AudioServiceConfig(
            androidNotificationChannelId: 'nl.jknaapen.fladder.channel.playback',
            androidNotificationChannelName: 'Media playback',
            androidNotificationIcon: 'drawable/ic_notification',
            androidNotificationOngoing: true,
            androidStopForegroundOnPause: true,
            rewindInterval: Duration(seconds: 10),
            fastForwardInterval: Duration(seconds: 15),
            androidNotificationChannelDescription: "Playback",
            androidShowNotificationBadge: true,
          ),
        );
      }
    }

    final player = switch (ref.read(videoPlayerSettingsProvider).wantedPlayer) {
      PlayerOptions.libMDK => LibMDK(),
      PlayerOptions.libMPV => LibMPV(),
      PlayerOptions.nativePlayer => NativePlayer(),
    };

    setup(player);
  }

  Future<void> dispose() async {
    try {
      _subtitleSettingsSubscription?.close();
      _playerStateSubscription?.cancel();
    } finally {
      _player?.dispose();
    }
  }

  Future<void> setup(BasePlayer newPlayer) async {
    final oldPlayer = _player;
    if (oldPlayer != null && oldPlayer != newPlayer && _previousPlayer != oldPlayer) {
      await oldPlayer.dispose();
    }

    _player = newPlayer;
    await newPlayer.init(
      ref.read(videoPlayerSettingsProvider),
      lowResourceMode: ref.read(lowResourceModeProvider),
    );
    _initPlayer();
    _subscribePlayerState();
  }

  void _initPlayer() {
    _subtitleSettingsSubscription?.close();
    for (var element in subscriptions) {
      element.cancel();
    }
    _subscribePlayer();
    _subtitleSettingsSubscription = ref.listen(subtitleSettingsProvider, (_, next) {
      _player?.applySubtitleSettings(next);
    });
  }

  void _subscribePlayerState() {
    _playerStateSubscription?.cancel();
    final player = _player;
    if (player == null) return;

    _playerStateSubscription = player.stateStream.listen((state) {
      if (!_stateController.isClosed) {
        _stateController.add(state);
      }
    });
  }

  /// The app was left, for the home screen or by turning the screen off, and nobody pressed play since.
  bool get away => _away;
  bool _away = false;

  /// A video pauses, also one still loading: nobody sees what it plays. Picture-in-picture doesn't count as leaving.
  Future<void> leaveApp() async {
    _away = true;
    if (_player is! LibMPV || _isAudioQueueMode || ref.read(playBackModel)?.item is AudioModel) return;
    if (ref.read(mediaPlaybackProvider).state == VideoPlayerState.disposed) return;
    unawaited(pause()); // Ends once the server has heard about it, which can be after play was pressed again.
    if (wantsPlaying) await _player?.pause();
  }

  void returnToApp() => _away = false;

  Future<void> loadVideo(PlaybackModel model, Duration startPosition, bool play) async {
    if (_away && _player is LibMPV && model.item is! AudioModel) play = false;
    try {
      if (_player is LibMPV) {
        (_player as LibMPV).setMusicPlaybackMode(false);
      }
      if (_player is NativePlayer) {
        final context = ref.read(localizationContextProvider);
        await (_player as NativePlayer).sendPlaybackDataToNative(context, model, startPosition);
      }
      _isNewPlayback = true;
      await _player?.loadVideo(model.media?.url ?? "", play, startPosition: startPosition);
      _player?.applySubtitleSettings(ref.read(subtitleSettingsProvider));

      final context = ref.read(localizationContextProvider);
      if (context != null) {
        ref.read(windowTitleProvider.notifier).setPlayTitle(model.item.windowTitle(context.localized));
      }
    } finally {
      _isStopped = false;
    }
  }

  Future<void> updateTVGuide(TVGuideModel guide) async {
    if (_player is NativePlayer) {
      (_player as NativePlayer).sendTVGuideModel(guide);
    }
  }

  Future<void> _restorePreviousPlayer() async {
    final previous = _previousPlayer;
    if (previous == null) return;
    _previousPlayer = null; // Before waiting: other music can start meanwhile and keep it again.
    await setup(previous);
  }

  Future<void> openPlayer(BuildContext context) async => _player?.open(context);

  Future<void> _updatePositionWithRetry(PlaybackModel model, Duration position, bool isPlaying) async {
    try {
      await model.updatePlaybackPosition(position, isPlaying, ref);
    } catch (error, stackTrace) {
      log('Failed to send playing: $isPlaying state to server. Retrying once. Error: $error\n$stackTrace');
      try {
        await Future.delayed(const Duration(milliseconds: 250));
        await model.updatePlaybackPosition(position, isPlaying, ref);
      } catch (retryError, retryStackTrace) {
        log('Retry failed for playing: $isPlaying state update. Error: $retryError\n$retryStackTrace');
      }
    }
  }

  void _subscribePlayer() {
    if (!kIsWeb && Platform.isWindows && !MultiWindowMediaSession.supported) {
      smtc = SMTCWindows(
        config: const SMTCConfig(
          fastForwardEnabled: true,
          nextEnabled: false,
          pauseEnabled: true,
          playEnabled: true,
          rewindEnabled: true,
          prevEnabled: false,
          stopEnabled: true,
        ),
      );

      if (smtc != null) {
        subscriptions.add(
          smtc!.buttonPressStream.listen((event) {
            switch (event) {
              case PressedButton.play:
                play();
                break;
              case PressedButton.pause:
                pause();
                break;
              case PressedButton.fastForward:
                fastForward();
                break;
              case PressedButton.rewind:
                rewind();
                break;
              case PressedButton.stop:
                stop();
                break;
              case PressedButton.previous:
                skipToPrevious();
                break;
              case PressedButton.next:
                skipToNext();
                break;
              case PressedButton.record:
                break;
              case PressedButton.channelUp:
                break;
              case PressedButton.channelDown:
                break;
            }
          }),
        );
      }
    }

    subscriptions.add(_player!.stateStream.listen(_updateStateStream));
  }

  Future<void> _updateStateStream(PlayerState value) async {
    if (_isStopped) return;

    if (value.completed && _isAudioQueueMode && !_audioQueueTransitioning && !_audioQueueCompletionPending) {
      _audioQueueCompletionPending = true;
      unawaited(_onAudioTrackCompleted().whenComplete(() => _audioQueueCompletionPending = false));
    }

    if (value.completed && !_wasCompleted) {
      _playNextEpisodeAtEnd(value);
      // Music goes on by its own queue.
      if (!_isAudioQueueMode &&
          droppedStream(ref.read(playBackModel), value, ref.read(mediaPlaybackProvider).position)) {
        unawaited(_resumeDroppedStream());
      }
    }
    _wasCompleted = value.completed;

    final keepForegroundAlive =
        value.playing || value.buffering || _audioQueueTransitioning || _audioQueueCompletionPending;

    // The player reports its position many times a second; the system controls count on by themselves, so they
    // only need changes and one update a second.
    final processingState = value.buffering ? AudioProcessingState.buffering : AudioProcessingState.ready;
    final shown = playbackState.value;
    if (!value.completed &&
        shown.playing == keepForegroundAlive &&
        shown.processingState == processingState &&
        (value.position - shown.updatePosition).abs() < const Duration(seconds: 1)) {
      return _applyWakelock(_shouldKeepScreenOn(keepForegroundAlive));
    }

    playbackState.add(shown.copyWith(
      bufferedPosition: value.buffer,
      processingState: processingState,
      updatePosition: value.position,
      playing: keepForegroundAlive,
    ));

    smtc?.setPosition(value.position);
    smtc?.setPlaybackStatus(keepForegroundAlive ? PlaybackStatus.playing : PlaybackStatus.paused);

    return unawaited(_applyWakelock(_shouldKeepScreenOn(keepForegroundAlive)));
  }

  /// Always continues with the next episode, even with the next-up screen off or dismissed.
  void _playNextEpisodeAtEnd(PlayerState value) {
    if (!wantsPlaying) return; // Paused in its last moment.
    final next = nextEpisodeAtEnd(ref.read(playBackModel), value, ref.read(mediaPlaybackProvider).position);
    if (next != null) unawaited(ref.read(playbackModelHelper).loadNewVideo(next));
  }

  @visibleForTesting
  static ItemBaseModel? nextEpisodeAtEnd(PlaybackModel? model, PlayerState value, Duration shown) {
    if (model == null || model.item is! EpisodeModel) return null;
    // A dropped stream also reports "completed": only continue when the episode really reached its end.
    final duration = value.duration > Duration.zero ? value.duration : model.item.overview.runTime ?? Duration.zero;
    final position = value.position > shown ? value.position : shown;
    return position < duration * 0.95 ? null : model.nextVideo;
  }

  /// The player reports "completed" long before the end: the connection dropped and the buffer ran out.
  @visibleForTesting
  static bool droppedStream(PlaybackModel? model, PlayerState value, Duration shown) {
    if (model is! DirectPlaybackModel && model is! TranscodePlaybackModel) return false;
    final duration = value.duration > Duration.zero ? value.duration : model!.item.overview.runTime ?? Duration.zero;
    final position = value.position > shown ? value.position : shown;
    return duration > const Duration(minutes: 1) && position > Duration.zero && position < duration * 0.95;
  }

  String? _reloadedItem;
  int _reloads = 0;
  DateTime _firstReload = DateTime(0);

  /// Goes on where the picture stopped, on whichever server address still answers; at most twice in 5 minutes.
  Future<void> _resumeDroppedStream() async {
    final model = ref.read(playBackModel);
    if (model == null) return;
    final stopRequests = this.stopRequests;
    // Playing on meanwhile starts at 0:00.
    final position = ref.read(mediaPlaybackProvider).position;
    // Null once it was closed, opened again or replaced. Another track or a favourite is still the same stream.
    PlaybackModel? current() {
      final now = ref.read(playBackModel);
      final same = now?.item.id == model.item.id && now?.media?.url == model.media?.url;
      return same && this.stopRequests == stopRequests ? now : null;
    }

    final now = DateTime.now();
    if (_reloadedItem != model.item.id || now.difference(_firstReload) > const Duration(minutes: 5)) {
      _reloads = 0;
      _firstReload = now;
    }
    _reloadedItem = model.item.id;
    while (_reloads < 2) {
      _reloads++;
      log('The stream of ${model.item.id} dropped, starting it again ($_reloads)', name: 'player', level: 900);
      try {
        await ref.read(connectivityStatusProvider.notifier).recheckRoute();
        final playing = current();
        if (playing == null) return;
        return await ref.read(playbackModelHelper).shouldReload(playing, always: true, position: position);
      } catch (e) {
        log('Could not start it again', name: 'player', level: 900, error: e);
        await Future.delayed(const Duration(seconds: 5));
        if (current() == null) return;
      }
    }
  }

  @override
  Future<void> skipToNext() async {
    if (_isAudioQueueMode) {
      final pauses = _pauses;
      final wasRepeatOne = await _disableRepeatOneForSkip();
      if (!wasRepeatOne &&
          _player is LibMPV &&
          _isMpvPlaylistInSync() &&
          _mpvPlaylistItems.length > _mpvPlaylistCurrentIndex + 1) {
        final current = _mpvPlaylistItems[_mpvPlaylistCurrentIndex];
        final next = _mpvPlaylistItems[_mpvPlaylistCurrentIndex + 1];
        if (!_shouldCrossfade(current, next, manual: true)) {
          await (_player as LibMPV).playerNext();
          await Future.delayed(const Duration(milliseconds: 125));
          if (!_pausedSince(pauses)) await _player?.play();
          return;
        }
      }
      await _playNextQueueItem(manual: true);
      return;
    }
    return loadNextVideo();
  }

  @override
  Future<void> skipToPrevious() async {
    if (_isAudioQueueMode) {
      final pauses = _pauses;
      if (_player?.lastState.position != null && _player!.lastState.position >= const Duration(seconds: 3)) {
        await _player?.seek(Duration.zero);
        await Future.delayed(const Duration(milliseconds: 125));
        if (!_pausedSince(pauses)) await _player?.play();
        return;
      }
      final wasRepeatOne = await _disableRepeatOneForSkip();
      if (!wasRepeatOne && _player is LibMPV && _isMpvPlaylistInSync() && _mpvPlaylistCurrentIndex > 0) {
        final current = _mpvPlaylistItems[_mpvPlaylistCurrentIndex];
        final previous = _mpvPlaylistItems[_mpvPlaylistCurrentIndex - 1];
        if (!_shouldCrossfade(current, previous, manual: true)) {
          await (_player as LibMPV).playerPrevious();
          await Future.delayed(const Duration(milliseconds: 125));
          if (!_pausedSince(pauses)) await _player?.play();
          return;
        }
      }
      await _playPreviousQueueItem();
      return;
    }
    return loadPreviousVideo();
  }

  bool _shouldKeepScreenOn(bool playing) {
    final item = ref.read(playBackModel.select((value) => value?.item));
    return playing && item is! AudioModel;
  }

  /// [force] re-applies even when the cached state already matches, since
  /// Android silently clears the keep-screen-on flag while we still think it's set.
  Future<void> _applyWakelock(bool shouldEnable, {bool force = false}) async {
    if (!force && shouldEnable == _wakelockEnabled) return;
    _wakelockEnabled = shouldEnable;
    if (shouldEnable) {
      await WakelockPlus.enable();
    } else {
      await WakelockPlus.disable();
    }
  }

  Future<void> reassertWakelock() async =>
      _applyWakelock(_shouldKeepScreenOn(_player?.lastState.playing ?? false), force: true);

  /// While it still loads the player is at 0:00, and the video is where it is going to start.
  Duration get _shownPosition {
    final position = _player?.lastState.position ?? Duration.zero;
    return position > Duration.zero ? position : ref.read(mediaPlaybackProvider).position;
  }

  @override
  Future<void> pause() async {
    if (_isStopped) return;
    final model = ref.read(playBackModel);
    if (model == null || !(_player?.lastState.playing == true)) return;
    await _player?.pause();
    if (_isStopped) return;
    final position = _shownPosition;
    playbackState.add(playbackState.value.copyWith(
      playing: false,
      updatePosition: position,
      controls: [MediaControl.play],
    ));
    unawaited(_applyWakelock(false));
    final playerState = _player;
    if (playerState != null) {
      await _updatePositionWithRetry(model, position, false);
      if (_player?.lastState.playing == true) return;
      if (_isStopped || ref.read(playBackModel)?.item.id != model.item.id) return;
      await _refreshMediaControls(model: model, playing: false);
    }
    return super.pause();
  }

  void _reportStarted() {
    _isNewPlayback = false;
    final started = ref.read(playBackModel)?.playbackStarted(ref.read(mediaPlaybackProvider).position, ref);
    unawaited(started?.then<void>((_) {}, onError: (Object e) => log('Failed to report the start: $e')));
  }

  @override
  Future<void> play() async {
    _away = false;
    if (_failed) return;
    final playBackItem = ref.read(playBackModel.select((value) => value?.item));
    if (playBackItem is AudioModel) {
      _isStopped = false;
    }
    unawaited(_applyWakelock(_shouldKeepScreenOn(true)));

    await _player?.play();
    if (_isStopped) return;

    if (_isNewPlayback || !playbackState.value.playing) {
      _reportStarted();
    }
    if (playBackItem == null) return;

    final playbackModel = ref.read(playBackModel);
    if (playbackModel != null) {
      await _refreshMediaControls(model: playbackModel, playing: true);
    }

    return super.play();
  }

  Future<void> _refreshMediaControls({PlaybackModel? model, required bool playing}) async {
    if (_isStopped) return;
    if (!ref.read(clientSettingsProvider).enableMediaKeys) return;
    final playbackModel = model ?? ref.read(playBackModel);
    if (playbackModel == null) return;

    final playBackItem = playbackModel.item;
    final poster =
        playBackItem.images?.primary ?? (playBackItem is ItemStreamModel ? playBackItem.parentImages?.primary : null);
    final currentPosition = _player?.lastState.position ?? await playbackModel.startDuration() ?? Duration.zero;
    if (_isStopped) return;

    windowSMTCSetup(playBackItem, currentPosition, playing);

    final hasNextVideo = ref.read(playBackModel.select((value) => value?.nextVideo != null));
    final hasPreviousVideo = ref.read(playBackModel.select((value) => value?.previousVideo != null));

    final queue = playbackModel.queue;
    final currentQueueIndex = queue.indexWhere((entry) => entry.id == playbackModel.item.id);
    final hasAudioQueue = queue.length > 1;
    final hasNextAudio = hasAudioQueue && (currentQueueIndex >= 0 ? currentQueueIndex < queue.length - 1 : true);
    final hasPreviousAudio = _isAudioQueueMode || (hasAudioQueue && (currentQueueIndex > 0 || currentQueueIndex == -1));

    final canSkipNext = hasNextVideo || hasNextAudio;
    final canSkipPrevious = hasPreviousVideo || hasPreviousAudio;

    final isMusic = playBackItem is AudioModel;

    final album = playBackItem is AudioModel ? playBackItem.album : null;
    final artist = playBackItem is AudioModel ? playBackItem.artistModel?.name : null;

    mediaItem.add(MediaItem(
      id: playBackItem.id,
      album: album,
      artist: artist,
      title: playBackItem.title,
      genre: playBackItem.overview.genres.join(', '),
      rating: Rating.newHeartRating(playBackItem.userData.isFavourite),
      duration: playBackItem.overview.runTime ?? const Duration(seconds: 0),
      artUri: poster != null ? _imageDataToUri(poster.path) : null,
    ));
    playbackState.add(PlaybackState(
      playing: playing,
      updatePosition: currentPosition,
      bufferedPosition: _player?.lastState.buffer ?? playbackState.value.bufferedPosition,
      controls: [
        if (playing) MediaControl.pause else MediaControl.play,
        if (canSkipNext) MediaControl.skipToNext,
        if (canSkipPrevious) MediaControl.skipToPrevious,
      ],
      systemActions: {
        if (canSkipNext) MediaAction.skipToNext,
        if (canSkipPrevious) MediaAction.skipToPrevious,
        MediaAction.seek,
        if (!isMusic) MediaAction.fastForward,
        MediaAction.setSpeed,
        if (!isMusic) MediaAction.rewind,
      },
      processingState:
          (_player?.lastState.buffering ?? false) ? AudioProcessingState.buffering : AudioProcessingState.ready,
    ));
  }

  Future<void> windowSMTCSetup(ItemBaseModel playBackItem, Duration currentPosition, bool playing) async {
    final mainContext = ref.read(localizationContextProvider);
    final poster =
        playBackItem.images?.primary ?? (playBackItem is ItemStreamModel ? playBackItem.parentImages?.primary : null);

    //Windows setup
    smtc?.updateMetadata(MusicMetadata(
      title: playBackItem.title,
      artist: mainContext != null ? playBackItem.label(mainContext.localized) : null,
      thumbnail: poster != null ? _imageDataToUri(poster.path).toString() : null,
    ));
    smtc?.updateTimeline(
      PlaybackTimeline(
        startTimeMs: 0,
        endTimeMs: (playBackItem.overview.runTime ?? const Duration(seconds: 0)).inMilliseconds,
        positionMs: currentPosition.inMilliseconds,
        minSeekTimeMs: 0,
        maxSeekTimeMs: (playBackItem.overview.runTime ?? const Duration(seconds: 0)).inMilliseconds,
      ),
    );

    smtc?.enableSmtc();
    smtc?.setPlaybackStatus(playing ? PlaybackStatus.playing : PlaybackStatus.paused);
  }

  @override
  Future<void> stop({bool keepMediaSession = false}) async {
    if (!keepMediaSession) stopRequests++;

    if (!keepMediaSession) {
      smtc?.setPlaybackStatus(PlaybackStatus.stopped);
      smtc?.clearMetadata();
      smtc?.disableSmtc();
      mediaItem.value = null;
      playbackState.add(
        playbackState.value.copyWith(
          playing: false,
          processingState: AudioProcessingState.completed,
          controls: [],
        ),
      );
    }

    if (_isStopped) {
      if (!keepMediaSession) unawaited(_player?.stop()); // Still loading.
      return;
    }
    _isStopped = true;

    if (_player is LibMPV) {
      (_player as LibMPV).setMusicPlaybackMode(false);
    }

    final position = _shownPosition;
    final totalDuration = _player?.lastState.duration;
    _player?.stop();

    final playbackModel = ref.read(playBackModel);
    if (playbackModel == null) return;
    playbackModel.dispose(); // A channel keeps updating itself, which would put it back.

    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.disposed));
    unawaited(_applyWakelock(false));

    ref.read(windowTitleProvider.notifier).setPlayTitle(null);

    stopReported = _reportStopped(playbackModel, position, totalDuration, wait: !keepMediaSession);

    if (_isAudioQueueMode) {
      _isAudioQueueMode = false;
      _playlistIndexSub?.cancel();
      _playlistIndexSub = null;
      _prefetchBuffer?.invalidate();
      _prefetchBuffer = null;
      _mpvPlaylistItems = [];
      _mpvPlaylistCurrentIndex = 0;
      await _restorePreviousPlayer();
    }

    // The next video doesn't wait for the server to hear about this one.
    if (!keepMediaSession) await stopReported;

    // Another video was started meanwhile: what follows would wipe it.
    if (ref.read(mediaPlaybackProvider).state != VideoPlayerState.disposed ||
        ref.read(playBackModel)?.item.id != playbackModel.item.id) {
      return;
    }

    ref.read(playBackModel.notifier).update((_) => null);

    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(position: Duration.zero));

    return super.stop();
  }

  Future<void> _reportStopped(PlaybackModel model, Duration position, Duration? duration, {required bool wait}) async {
    try {
      // Small delay so we don't post right after playback/progress update
      if (wait) await Future.delayed(const Duration(seconds: 1));
      await model.playbackStopped(position, duration, ref);
      unawaited(ref.read(autoSyncProvider).onPlaybackStopped(model.item, position, duration));
    } catch (error, stackTrace) {
      log('Failed to tell the server where the video stopped: $error\n$stackTrace');
    }
  }

  Future<void> playOrPause() async {
    _away = false;
    if (_failed) return;
    await _player?.playOrPause();
    if (_isStopped) return;
    final playing = _player?.lastState.playing ?? false;

    final position = _shownPosition;
    playbackState.add(playbackState.value.copyWith(
      playing: playing,
      updatePosition: position,
      controls: [playing ? MediaControl.pause : MediaControl.play],
    ));

    unawaited(_applyWakelock(_shouldKeepScreenOn(playing)));
    if (playing && _isNewPlayback) _reportStarted(); // Paused while it was loading.

    final playerState = _player;
    if (playerState != null) {
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(position: position));

      final model = ref.read(playBackModel);
      if (model != null) {
        await _updatePositionWithRetry(model, position, playerState.lastState.playing);
        if (_player?.lastState.playing != playing) return;
        if (_isStopped || ref.read(playBackModel)?.item.id != model.item.id) return;
        await _refreshMediaControls(model: model, playing: playing);
      }
    }
  }

  Uri _imageDataToUri(String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return Uri.parse(path);
    }
    return Uri.file(path);
  }

  bool _isMpvPlaylistInSync() {
    final playbackModel = ref.read(playBackModel);
    if (playbackModel == null) return false;
    if (_mpvPlaylistItems.isEmpty) return false;
    if (_mpvPlaylistCurrentIndex < 0 || _mpvPlaylistCurrentIndex >= _mpvPlaylistItems.length) return false;
    return _followingPlaylist ||
        !_audioQueueTransitioning && _mpvPlaylistItems[_mpvPlaylistCurrentIndex].id == playbackModel.item.id;
  }

  // A null model means "load the default"; anything else is the user's pick, which the show remembers.
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    ref.read(showTracksProvider).save(playbackModel.item, audio: model);
    return await _player?.setAudioTrack(model, playbackModel) ?? -1;
  }

  bool _remembersTracks = true;

  /// For a track that is only picked for a moment: the show keeps the one chosen for it.
  T withoutRemembering<T>(T Function() pick) {
    _remembersTracks = false;
    try {
      return pick();
    } finally {
      _remembersTracks = true;
    }
  }

  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    if (_remembersTracks) ref.read(showTracksProvider).save(playbackModel.item, subtitle: model);
    return await _player?.setSubtitleTrack(model, playbackModel) ?? -1;
  }

  Future<void> shiftSubtitleOffset(Duration offset) async => _player?.shiftSubtitleOffset(offset);

  Future<void> setVolume(double volume) async {
    // Audio boost multiplies the player's own gain (mpv volume-max is raised to 300).
    // mpv volume is cubic (gain = (v/100)^3), so take the cube root to make 200% mean 2x louder.
    final boost = math.pow(ref.read(videoPlayerSettingsProvider).audioBoost, 1 / 3).toDouble();
    //Do not set volume on Android/iOS since we use the system volume for that.
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      _player?.setVolume(100 * boost);
      return;
    }
    return _player?.setVolume(volume * boost);
  }

  @override
  Future<void> seek(Duration position) {
    _player?.seek(position);
    // 0:00 from the player counts as still loading, when it says nothing about the new place either.
    if (_player?.lastState.playing == false ||
        _player?.lastState.position == Duration.zero ||
        position == Duration.zero) {
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(position: position));
    }
    return super.seek(position);
  }

  @override
  Future<void> setSpeed(double speed) {
    _player?.setSpeed(speed);
    return super.setSpeed(speed);
  }

  //Native player calls
  @override
  Future<void> loadNextVideo() async {
    final nextVideo = ref.read(playBackModel.select((value) => value?.nextVideo));
    final buffering = ref.read(mediaPlaybackProvider.select((value) => value.buffering));
    if (nextVideo != null && !buffering) ref.read(playbackModelHelper).loadNewVideo(nextVideo);
  }

  @override
  Future<void> loadPreviousVideo() async {
    final previousVideo = ref.read(playBackModel.select((value) => value?.previousVideo));
    final buffering = ref.read(mediaPlaybackProvider.select((value) => value.buffering));
    if (previousVideo != null && !buffering) ref.read(playbackModelHelper).loadNewVideo(previousVideo);
  }

  @override
  void onStop() => stop();

  @override
  void swapAudioTrack(int value) async {
    final playbackModel = ref.read(playBackModel);
    await ref.read(playbackModelHelper).change(playbackModel,
        playbackModel?.setAudio(playbackModel.audioStreams?.firstWhere((element) => element.index == value), this),
        audio: true);
  }

  @override
  void swapSubtitleTrack(int value) async {
    final playbackModel = ref.read(playBackModel);
    await ref.read(playbackModelHelper).change(playbackModel,
        playbackModel?.setSubtitle(playbackModel.subStreams?.firstWhere((element) => element.index == value), this),
        subtitle: true);
  }

  @override
  Future<void> loadProgram(GuideChannel selection) async {
    final channelId = selection.channelId;
    final model = await ref.read(liveTvProvider.notifier).fetchDashboard();
    final channel = model.channels.firstWhereOrNull((c) => c.id == channelId);
    if (channel != null) {
      await ref.read(playbackModelHelper).loadTVChannel(channel);
    }
  }

  @override
  Future<List<GuideProgram>> fetchProgramsForChannel(String channelId) async {
    final channel =
        (await ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: channelId)).body as ChannelModel;

    final programs = await ref.read(liveTvProvider.notifier).fetchProgramsForChannel(channel);

    final context = ref.read(localizationContextProvider);

    return programs
        .map((p) => GuideProgram(
              id: p.id,
              channelId: channelId,
              name: p.name,
              startMs: p.startDate.millisecondsSinceEpoch,
              endMs: p.endDate.millisecondsSinceEpoch,
              primaryPoster: p.images?.primary?.path,
              overview: p.overview,
              subTitle: context != null ? p.subLabel(context.localized) : null,
            ))
        .toList();
  }

  Future<Uint8List?> takeScreenshot() {
    final player = _player;

    if (player == null) {
      return Future.value(null);
    }

    return player.takeScreenshot();
  }
}
