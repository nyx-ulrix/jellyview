import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:audio_session/audio_session.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' as mpv;
import 'package:media_kit_video/media_kit_video.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/audio_model.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/models/playback/transcode_playback_model.dart';
import 'package:fladder/models/settings/subtitle_settings_model.dart';
import 'package:fladder/models/settings/video_player_settings.dart';
import 'package:fladder/providers/settings/subtitle_settings_provider.dart';
import 'package:fladder/providers/settings/video_player_settings_provider.dart';
import 'package:fladder/screens/video_player/video_player.dart' as video_screen;
import 'package:fladder/util/app_log.dart';
import 'package:fladder/util/subtitle_position_calculator.dart';
import 'package:fladder/wrappers/players/base_player.dart';
import 'package:fladder/wrappers/players/mpv_platform.dart'
    if (dart.library.js_interop) 'package:fladder/stubs/web/mpv_platform_web.dart';
import 'package:fladder/wrappers/players/player_states.dart';

class LibMPV extends BasePlayer {
  mpv.Player? _player;
  VideoController? _controller;
  Duration _subtitleOffset = Duration.zero;

  /// True when the current subtitle is plain text drawn by the Flutter overlay (so it can move above
  /// the controls and use the user's styling) instead of being burned in by libass.
  final ValueNotifier<bool> _overlayText = ValueNotifier(false);

  /// Bitmap subs (DVD/PGS/DVB) jump to the top of the frame under sub-pos, so they are never lifted.
  final ValueNotifier<bool> _bitmapSub = ValueNotifier(false);
  static const _bitmapCodecs = {'dvdsub', 'dvd_subtitle', 'pgssub', 'hdmv_pgs_subtitle', 'dvbsub', 'dvb_subtitle'};
  static const _plainTextCodecs = {'srt', 'subrip', 'vtt', 'webvtt', 'mov_text', 'tx3g', 'text'};

  final StreamController<PlayerState> _stateController = StreamController.broadcast();
  @override
  Stream<PlayerState> get stateStream => _stateController.stream;

  StreamSubscription<bool>? _onCompleted;

  bool _replayGainFallbackLogged = false;
  VideoPlayerSettingsModel _settings = VideoPlayerSettingsModel();
  bool _lowResourceMode = false;

  RestartableTimer? _retryTimer;
  DateTime _firstLoadAttempt = DateTime.now();
  final Duration _maxRetryDuration = const Duration(minutes: 1);
  final Duration _currentRetryDuration = const Duration(seconds: 5);
  static const Duration _slowLoadAllowance = Duration(seconds: 25);
  Completer<void>? _loadCompleter;
  Completer<void> _loadEnded = Completer<void>();

  /// Between a stop and the next video, late positions are still those of the last one.
  bool _leavingVideo = false;
  bool _wantsPlaying = false;

  @override
  bool get wantsPlaying => _wantsPlaying;

  AudioStreamModel? _wantedAudio;
  SubStreamModel? _wantedSubtitle;
  final List<StreamSubscription> _playerStreamSubs = [];
  double _volume = 100;
  double get _preferredVolume => _silent ? 0 : _volume;

  /// "No audio" in a browser, which has no tracks to turn off.
  bool _silent = false;
  int _crossfadeGeneration = 0;
  Timer? _fadeTimer;
  Duration get playPauseFadeDuration => const Duration(milliseconds: 175);
  AudioSession? _audioSession;

  bool _musicPaused = false;
  bool _musicPlaybackMode = false;

  void setMusicPlaybackMode(bool enabled) {
    _musicPlaybackMode = enabled;
    if (!enabled) _musicPaused = false;
    setState(lastState);
  }

  /// Goes up with each pause: one pressed while the next track is fetched still counts once that is there.
  int pauses = 0;
  bool get musicPaused => _musicPaused;

  /// Another track picked while paused plays, and has to show as playing.
  void _unpauseMusic() {
    if (!_musicPaused || !_musicPlaybackMode) return;
    _musicPaused = false;
    unawaited(_audioSession?.setActive(true));
  }

  Future<void> setupAudioSession() async {
    _audioSession = await AudioSession.instance;
    await _audioSession?.configure(const AudioSessionConfiguration.music());
  }

  Future<void> updateSettings(VideoPlayerSettingsModel settings) async {
    _settings = settings;
  }

  @override
  Future<void> init(VideoPlayerSettingsModel settings, {bool lowResourceMode = false}) async {
    _settings = settings;
    _lowResourceMode = lowResourceMode;
    dispose();

    mpv.MediaKit.ensureInitialized();

    _player = createMpvPlayer(
      mpv.PlayerConfiguration(
        title: "nl.jknaapen.fladder",
        libassAndroidFont: libassFallbackFont,
        libassAndroidFontName: libassFallbackFontName,
        libass: !kIsWeb && settings.useLibass,
        bufferSize: settings.bufferSize * 1024 * 1024, // MPV uses buffer size in bytes
      ),
    );

    if (_player != null) {
      _controller = VideoController(
        _player!,
        configuration: VideoControllerConfiguration(
          enableHardwareAcceleration: settings.hardwareAccel,
          // Frames stay on the graphics chip; the default copies each one through the processor first.
          hwdec: defaultTargetPlatform == TargetPlatform.android && settings.hardwareAccel
              ? 'mediacodec,mediacodec-copy'
              : null,
        ),
      );
      _setupPlayerStreams(_player!);
    }

    if (_player?.platform is mpv.NativePlayer) {
      final nativePlayer = _player!.platform as dynamic;
      await nativePlayer.setProperty('force-seekable', 'yes');
      await nativePlayer.setProperty('gapless-audio', 'yes');
      await nativePlayer.setProperty('cache', 'yes');
      await nativePlayer.setProperty('demuxer-max-bytes', _lowResourceMode ? '64M' : '150M');
      await nativePlayer.setProperty('network-timeout', '60');
      await nativePlayer.setProperty('stream-buffer-size', '4M');
      await nativePlayer.setProperty('prefetch-playlist', 'yes');
      await nativePlayer.setProperty('volume-max', '300');

      if (defaultTargetPlatform == TargetPlatform.android) {
        await nativePlayer.setProperty('ao', 'audiotrack');
        // mpv's "fast" profile: desktop-grade scalers (lanczos, dithering, linear downscaling) can't keep
        // up on a mobile GPU at tablet resolution.
        for (final entry in const {
          'scale': 'bilinear',
          'dscale': 'bilinear',
          'cscale': 'bilinear',
          'dither': 'no',
          'correct-downscaling': 'no',
          'linear-downscaling': 'no',
          'sigmoid-upscaling': 'no',
          'hdr-compute-peak': 'no',
          'deband': 'no',
          'interpolation': 'no',
        }.entries) {
          await nativePlayer.setProperty(entry.key, entry.value);
        }
      }

      setupAudioSession();
    }

    await _applyReplayGainSettings();
  }

  @override
  Future<void> dispose() async {
    unawaited(_audioSession?.setActive(false));
    _endFade();
    _crossfadeGeneration++;
    _cancelPlayerStreams();
    _onCompleted?.cancel();
    _onCompleted = null;
    _player?.stop();
    _player?.dispose();
    _player = null;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void setState(PlayerState state) {
    final newState = state.update(
      playing: _musicPlaybackMode ? !_musicPaused : state.playing,
    );
    lastState = newState;
    _stateController.add(newState);
  }

  void _cancelPlayerStreams() {
    for (final sub in _playerStreamSubs) {
      sub.cancel();
    }
    _playerStreamSubs.clear();
  }

  void _setupPlayerStreams(mpv.Player player) {
    _playerStreamSubs.addAll([
      player.stream.playing.listen((value) {
        setState(lastState.update(playing: value));
      }),
      player.stream.buffering.listen((value) {
        // A paused player is idle too, which is not waiting for the video.
        final loading = _loadCompleter?.isCompleted == false;
        setState(lastState.update(buffering: value && (_wantsPlaying || loading)));
      }),
      // Every frame has a position: a few a second are enough for everything that follows it.
      player.stream.position
          .where((value) =>
              value == Duration.zero ||
              !_leavingVideo && (value - lastState.position).abs() >= const Duration(milliseconds: 200))
          .listen((value) => setState(lastState.update(position: value))),
      player.stream.duration.listen((value) => setState(lastState.update(duration: value))),
      player.stream.volume.listen((value) {
        setState(lastState.update(volume: value));
      }),
      player.stream.tracks.where((value) => !_leavingVideo && _known(value)).listen((value) => _lastTracks = value),
      player.stream.rate.listen((value) => setState(lastState.update(rate: value))),
      player.stream.buffer.listen((value) => setState(lastState.update(buffer: value))),
      player.stream.completed.listen((value) => setState(lastState.update(completed: value))),
    ]);
  }

  Future<void> crossfadeToUrl(String url, Duration startPosition, {double? replayGainDb}) async {
    if (!_settings.enableCrossfade || !VideoPlayerSettingsModel.crossfadeSupportedOnCurrentPlatform) {
      await _applyReplayGainSettings(trackGainDb: replayGainDb);
      await loadVideo(url, true, startPosition: startPosition);
      return;
    }

    final oldPlayer = _player;
    if (oldPlayer == null) {
      await loadVideo(url, true, startPosition: startPosition);
      return;
    }

    _unpauseMusic();
    const stepMs = 16;
    final steps = math.max(1, _settings.crossfadeDurationMs ~/ stepMs);

    final generation = ++_crossfadeGeneration;
    final incomingPlayer = createMpvPlayer(
      mpv.PlayerConfiguration(
        title: "nl.jknaapen.fladder",
        libassAndroidFont: libassFallbackFont,
        libassAndroidFontName: libassFallbackFontName,
        libass: !kIsWeb && _settings.useLibass,
        bufferSize: _settings.bufferSize * 1024 * 1024,
      ),
    );

    var aborted = false;
    try {
      if (incomingPlayer.platform is mpv.NativePlayer) {
        final native = incomingPlayer.platform as dynamic;
        await native.setProperty('force-seekable', 'yes');
        await native.setProperty('gapless-audio', 'weak');
        await native.setProperty('volume-max', '300');
        if (defaultTargetPlatform == TargetPlatform.android) {
          await native.setProperty('ao', 'audiotrack');
        }
        await native.setProperty('start', '${startPosition.inMilliseconds / 1000}');
      }

      await _applyReplayGainSettings(trackGainDb: replayGainDb, targetPlayer: incomingPlayer);
      _endFade();
      await incomingPlayer.setVolume(0.0);
      await incomingPlayer.open(mpv.Media(url), play: true);

      final fromVolume = oldPlayer.state.volume.clamp(0.0, 300.0);

      for (var i = 1; i <= steps; i++) {
        if (generation != _crossfadeGeneration) {
          aborted = true;
          break;
        }
        if (_musicPaused) {
          // Paused meanwhile: the next track waits at its start.
          await incomingPlayer.pause();
          await incomingPlayer.setVolume(_preferredVolume);
          break;
        }
        final progress = i / steps;
        await oldPlayer.setVolume(fromVolume * (1.0 - progress));
        await incomingPlayer.setVolume(_preferredVolume * progress);
        if (i < steps) await Future.delayed(const Duration(milliseconds: stepMs));
      }
    } catch (_) {
      incomingPlayer.dispose();
      rethrow;
    }

    if (aborted || generation != _crossfadeGeneration) {
      incomingPlayer.stop();
      incomingPlayer.dispose();
      return;
    }

    _cancelPlayerStreams();
    _leavingVideo = false;
    _endFade();
    _wantsPlaying = !_musicPaused;
    _player = incomingPlayer;
    _controller = null;
    _setupPlayerStreams(incomingPlayer);

    _retryTimer?.cancel();
    _retryTimer = null;
    _loadCompleter = null;

    oldPlayer.stop();
    oldPlayer.dispose();
    unawaited(_musicPaused ? incomingPlayer.pause() : incomingPlayer.play());

    setState(lastState.update(
      playing: incomingPlayer.state.playing,
      buffering: !_musicPaused && incomingPlayer.state.buffering,
      position: incomingPlayer.state.position,
      duration: incomingPlayer.state.duration,
      volume: _preferredVolume,
      buffer: incomingPlayer.state.buffer,
      completed: false,
    ));
  }

  /// Streams over Tailscale: when the buffer runs dry, pause and wait until a few seconds are buffered,
  /// then resume by itself (instead of stuttering frame by frame). Downloads play from disk, so never pause.
  Future<void> _applyStallPolicy(String url) async {
    if (_player?.platform is! mpv.NativePlayer) return;
    final native = _player!.platform as dynamic;
    final streaming = url.startsWith('http://') || url.startsWith('https://');
    await native.setProperty('cache-pause', streaming ? 'yes' : 'no');
    await native.setProperty('cache-pause-initial', streaming ? 'yes' : 'no');
    await native.setProperty('cache-pause-wait', streaming ? '4' : '0');

    // Per-episode reset: sub-delay is a player property but the UI offset resets per video.
    _subtitleOffset = Duration.zero;
    await native.setProperty('sub-delay', '0');
  }

  /// Where the video being opened begins, which a seek meanwhile changes.
  Duration _start = Duration.zero;

  /// Browsers take the start for the earliest place to report, also after going back before it.
  mpv.Media _media(String url) => mpv.Media(url, start: kIsWeb ? null : _start);

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    final load = _loadCompleter = Completer<void>();
    _endLoad();
    _wantsPlaying = play;
    if (play) _unpauseMusic();
    _firstLoadAttempt = DateTime.now();

    // The start goes with the media: the 'start' property is cleared when a slow load is opened again below, which
    // then began at 0:00.
    _start = startPosition;
    await _applyStallPolicy(url);
    // A pause fades to silence.
    await _player?.setVolume(_preferredVolume);
    if (_player != null) await watchOpening(_player!);
    final pictures = _player == null ? 0 : await picturesReady(_player!);
    // Stopped, or another video is being opened by now.
    if (_loadCompleter != load) return;

    if (_player != null) setStart(_player!, _start);
    await _player?.open(_media(url), play: _wantsPlaying);
    if (_player == null || _loadCompleter != load) return;
    _leavingVideo = false;

    DateTime opened = DateTime.now();
    late final RestartableTimer timer;
    timer = _retryTimer = RestartableTimer(
      _currentRetryDuration,
      () async {
        await Future.delayed(const Duration(milliseconds: 150));
        if (_retryTimer != timer) return;
        if (!_wantsPlaying && stillOpening(_player!)) {
          // A paused channel has neither length nor position, which is not a failure.
          final shown = await picturesReady(_player!) > pictures;
          if (_retryTimer != timer) return;
          if (shown) return _finishedLoading();
          opened = _firstLoadAttempt = DateTime.now();
          timer.reset();
          return;
        }
        // Opening again while a load is under way throws it away, so on a slow connection it would never finish.
        if (stillOpening(_player!) && DateTime.now().difference(opened) < _slowLoadAllowance) {
          timer.reset();
        } else if (DateTime.now().isAfter(_firstLoadAttempt.add(_maxRetryDuration))) {
          log("Max retry duration reached, stopping retries.");
          await stop();
          if (_loadCompleter != null) return;
          setState(lastState.update(failed: true, buffering: false));
        } else {
          log("Retrying to load video $url");
          opened = DateTime.now();
          if (_player != null) setStart(_player!, _start);
          // Music has the next tracks in there too.
          final next = _player?.state.playlist.medias.skip(1) ?? const <mpv.Media>[];
          await _player?.open(mpv.Playlist([_media(url), ...next]), play: _wantsPlaying);
          if (_retryTimer == timer) timer.reset();
        }
      },
    );

    // Wait for the player to be ready
    if (!load.isCompleted) {
      StreamSubscription? subPosition;
      StreamSubscription? subDuration;

      void onReady() {
        subPosition?.cancel();
        subDuration?.cancel();
        // Another video is being opened by now: this one says nothing about it.
        if (_loadCompleter != load || load.isCompleted) return;
        _finishedLoading();
      }

      // Live TV has no length: it was opened again and again while it played.
      subPosition = _player?.stream.position.listen((event) {
        if (event > Duration.zero) onReady();
      });
      subDuration = _player?.stream.duration.listen((event) {
        if (event > Duration.zero) onReady();
      });
      unawaited(_loadEnded.future.then((_) {
        subPosition?.cancel();
        subDuration?.cancel();
      }));
      // A download can be ready before anything listens: it would be opened again, and show as loading, while it plays.
      if ((_player?.state.duration ?? Duration.zero) > Duration.zero) onReady();
    }

    load.future.then(
      (value) async {
        // Backup seek in case property didn't work, or for a seek made before mpv had anything to seek in.
        if (_loadCompleter == load &&
            (_start != startPosition ||
                _start != Duration.zero &&
                    (kIsWeb || (_player?.state.position.inSeconds ?? 0) < _start.inSeconds - 5))) {
          await _player?.seek(_start);
        }
      },
    );
    return setState(
        lastState.update(buffering: !load.isCompleted || _wantsPlaying && (_player?.state.buffering ?? true)));
  }

  /// Apply ReplayGain normalization for the given [item] before loading it.
  /// Call this before [loadVideo] when starting an audio queue item.
  Future<void> applyReplayGainForItem(ItemBaseModel? item) async {
    double? gainDb;
    if (item is AudioModel) {
      final gain = item.normalizationGain;
      if (gain != null && !gain.isNaN && !gain.isInfinite) {
        gainDb = gain.clamp(-60.0, 0).toDouble();
      }
    }
    await _applyReplayGainSettings(trackGainDb: gainDb);
  }

  double get _replayGainVolumeOffsetDb {
    return _settings.replayGainVolumeLevel.replayGainOffsetDb;
  }

  Future<void> _applyReplayGainSettings({double? trackGainDb, mpv.Player? targetPlayer}) async {
    final player = targetPlayer ?? _player;
    if (player?.platform is! mpv.NativePlayer) {
      return;
    }

    final nativePlayer = player!.platform as dynamic;

    if (!_settings.enableReplayGain) {
      try {
        await nativePlayer.setProperty('af', '');
      } catch (_) {
        // Best effort clear.
      }
      return;
    }

    final replayGainOffsetDb = clampReplayGainDb(_replayGainVolumeOffsetDb);
    final replayGainFallbackDb = _settings.replayGainVolumeLevel.adjustedReplayGainDb(trackGainDb);

    try {
      await nativePlayer.setProperty('replaygain', 'track');
      await nativePlayer.setProperty('replaygain-clip', 'yes');
      await nativePlayer.setProperty('replaygain-fallback', '$replayGainFallbackDb');
      await nativePlayer.setProperty('replaygain-preamp', '$replayGainOffsetDb');
      await nativePlayer.setProperty('af', '');
      _replayGainFallbackLogged = false;
    } catch (error, stackTrace) {
      if (!_replayGainFallbackLogged) {
        log('ReplayGain unsupported by current mpv backend, falling back to loudnorm. $error\n$stackTrace');
      }
      _replayGainFallbackLogged = true;

      try {
        final gainFilter = ',volume=${replayGainFallbackDb}dB';
        await nativePlayer.setProperty('af', 'format=stereo,loudnorm$gainFilter');
      } catch (fallbackError, fallbackStackTrace) {
        log('Unable to set loudnorm fallback filter. $fallbackError\n$fallbackStackTrace');
      }
    }
  }

  /// What the last load left running.
  void _endLoad() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _crossfadeGeneration++;
    _pickedSubtitle = null;
    _lastTracks = null;
    _endFade();
    lastState.update(failed: false);
    _leavingVideo = true;
    _wantedAudio = null;
    _wantedSubtitle = null;
    _silent = false;
    _loadEnded.complete();
    _loadEnded = Completer<void>();
  }

  void _finishedLoading() {
    _loadCompleter?.complete();
    _retryTimer?.cancel();
    _retryTimer = null;
    final tracks = _player?.state.tracks;
    if (tracks != null && _known(tracks)) _lastTracks = tracks;
    if (!_wantsPlaying) setState(lastState.update(buffering: false));
  }

  @override
  Future<void> open(BuildContext context) async => Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (context) => const video_screen.VideoPlayer(),
        ),
      );

  static bool _known(mpv.Tracks tracks) => tracks.video.length > 2 || tracks.audio.length > 2;

  /// media_kit forgets the tracks at the end of a video, and does not list them again when it is rewound.
  mpv.Tracks? _lastTracks;
  mpv.Tracks get _tracks {
    final tracks = _player?.state.tracks ?? const mpv.Tracks();
    return _known(tracks) ? tracks : _lastTracks ?? tracks;
  }

  List<mpv.SubtitleTrack> get subTracks => _tracks.subtitle;
  mpv.SubtitleTrack get subtitleTrack => _player?.state.track.subtitle ?? mpv.SubtitleTrack.no();

  List<mpv.AudioTrack> get audioTracks => _tracks.audio;
  mpv.AudioTrack get audioTrack => _player?.state.track.audio ?? mpv.AudioTrack.no();

  /// The pause comes at the end of this fade: cutting it short leaves the video playing.
  bool _fadingOut = false;

  void _endFade() {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _fadingOut = false;
  }

  void _startPlaybackFade(bool fadingIn) {
    final player = _player;
    if (player == null) return;

    _endFade();

    if (!_settings.enablePlayPauseFade) {
      if (fadingIn) {
        player.setVolume(_preferredVolume); // Silent after a pause that faded.
        player.play();
      } else {
        player.pause();
      }
      return;
    }

    const stepMs = 16;
    final steps = playPauseFadeDuration.inMilliseconds ~/ stepMs;
    final stepSize = _preferredVolume / steps;

    if (fadingIn) player.play();
    _fadingOut = !fadingIn;

    _fadeTimer = Timer.periodic(const Duration(milliseconds: stepMs), (timer) {
      final p = _player;
      if (p == null) {
        timer.cancel();
        return;
      }
      if (fadingIn) {
        final next = (p.state.volume + stepSize).clamp(0.0, _preferredVolume);
        p.setVolume(next);
        if (next >= _preferredVolume) timer.cancel();
      } else {
        final next = (p.state.volume - stepSize).clamp(0.0, _preferredVolume);
        p.setVolume(next);
        if (next <= 0.0) {
          _endFade();
          p.pause();
        }
      }
    });
  }

  @override
  Future<void> pause() async {
    pauses++;
    _musicPaused = true;
    _wantsPlaying = false;
    // mpv does not say that it stopped waiting for a seek once it is paused.
    setState(lastState.update(playing: false, buffering: _loadCompleter?.isCompleted == false ? null : false));
    unawaited(_audioSession?.setActive(false));
    _startPlaybackFade(false);
  }

  @override
  Future<void> play() async {
    _musicPaused = false;
    _wantsPlaying = true;
    // Waiting for the stream was kept quiet while paused, and is not told again.
    // After the end it starts over.
    setState(lastState.update(playing: true, completed: false, buffering: _player?.state.buffering));
    unawaited(_audioSession?.setActive(true));
    _startPlaybackFade(true);
  }

  @override
  Future<void> playOrPause() async {
    // Still fading out counts as paused: a second press plays again.
    // Music shows as playing while the next track is fetched too.
    final playing = _musicPlaybackMode ? !_musicPaused : !_fadingOut && (_player?.state.playing ?? lastState.playing);
    if (playing) {
      await pause();
    } else {
      await play();
    }
  }

  @override
  Future<void> seek(Duration position) async {
    // Still opening: it begins there instead.
    if (_player != null && (_loadCompleter?.isCompleted == false || _player!.state.position == Duration.zero)) {
      _start = position;
      setStart(_player!, position);
    }
    return _player?.seek(position);
  }

  // mpv parses tracks asynchronously after open(); at playback start the list is still empty, so a
  // positional lookup would miss and leave mpv on its own default pick. Wait (capped) until they are known.
  // False when the video was stopped or another one took its place. [again] picks once more when it loads even later.
  Future<bool> _awaitTracks(void Function() again) async {
    final player = _player;
    final load = _loadCompleter;
    // The web player never lists them.
    if (player != null && player.platform is mpv.NativePlayer && !_known(_tracks)) {
      // The sound and the subtitles wait for the same load.
      final left = _slowLoadAllowance - DateTime.now().difference(_firstLoadAttempt);
      const least = Duration(seconds: 5);
      await Future.any<void>([
        player.stream.tracks.firstWhere(_known, orElse: () => player.state.tracks),
        _loadEnded.future,
        Future.delayed(left > least ? left : least),
      ]);
    }
    if (_player != player || _loadCompleter != load) return false;
    if (player != null && load != null && !load.isCompleted && !_known(_tracks)) {
      unawaited(load.future.then((_) {
        if (_loadCompleter == load) again();
      }));
    }
    return true;
  }

  /// Browsers can't pick a track, and throw when asked to.
  Future<void> _turnAudio({required bool on}) async {
    if (_player?.platform is mpv.NativePlayer) {
      return _player?.setAudioTrack(on ? mpv.AudioTrack.auto() : mpv.AudioTrack.no());
    }
    _silent = !on;
    if (!_fadingOut) await _player?.setVolume(_preferredVolume);
  }

  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    // The default, when something was picked already while it loaded.
    if (model == null && _wantedAudio != null) return _wantedAudio!.index;
    final wantedAudioStream = model ?? playbackModel.defaultAudioStream;
    if (wantedAudioStream == null) {
      await _turnAudio(on: true);
      return -1;
    }
    _wantedAudio = wantedAudioStream;
    if (wantedAudioStream.index == AudioStreamModel.no().index) {
      await _turnAudio(on: false);
    } else {
      final index = (playbackModel.audioStreams?.indexOf(wantedAudioStream) ?? -1) - 1;
      // A transcode only carries the track that was asked for: there is nothing to wait for or pick. "No audio" stays
      // on from one video to the next, though.
      if (playbackModel is TranscodePlaybackModel || _silent) {
        await _turnAudio(on: true);
        return wantedAudioStream.index;
      }
      if (!await _awaitTracks(() {
        if (identical(_wantedAudio, wantedAudioStream)) setAudioTrack(wantedAudioStream, playbackModel);
      })) {
        return wantedAudioStream.index;
      }
      if (!identical(_wantedAudio, wantedAudioStream)) return _wantedAudio?.index ?? wantedAudioStream.index;
      final internalTracks = audioTracks.getRange(2, audioTracks.length).toList();
      final audioTrack = internalTracks.elementAtOrNull(index);
      if (audioTrack != null) {
        await _player?.setAudioTrack(audioTrack);
      }
    }
    return wantedAudioStream.index;
  }

  @override
  Future<void> setSpeed(double speed) async => _player?.setRate(speed);

  /// The last pick: a subtitle file selects itself when it arrives, which can be after something else was picked.
  mpv.SubtitleTrack? _pickedSubtitle;

  /// A subtitle file from the server can take minutes (it may have to be extracted from the video first). Waiting for
  /// it kept the loading box over a video that already played, and held the lock that stop, pause and seek need.
  Future<void> _selectSubtitle(mpv.SubtitleTrack track) async {
    final player = _player;
    if (player == null) return;
    _pickedSubtitle = track;
    if (!track.uri || player.platform is! mpv.NativePlayer) return player.setSubtitleTrack(track);
    unawaited(_fetchSubtitle(player, track));
  }

  Future<void> _fetchSubtitle(mpv.Player player, mpv.SubtitleTrack track) async {
    try {
      // Opening the video, again too after a failed try, drops the subtitles added before.
      await _loadCompleter?.future;
      if (_player != player || _pickedSubtitle != track) return;
      await (player.platform as dynamic).setSubtitleTrack(track, synchronized: false);
      final picked = _pickedSubtitle;
      if (_player == player && picked != null && picked != track) await _selectSubtitle(picked);
    } catch (e) {
      log('Could not load the subtitles', name: 'player', level: 900, error: e);
    }
  }

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    if (_player == null) return -1;
    if (model == null && _wantedSubtitle != null) return _wantedSubtitle!.index;
    final wantedSubtitle = model ?? playbackModel.defaultSubStream;
    _wantedSubtitle = wantedSubtitle;
    if (wantedSubtitle == null || wantedSubtitle.index == SubStreamModel.no().index) {
      await _selectSubtitle(mpv.SubtitleTrack.no());
      return -1;
    }
    final index = playbackModel.subStreams?.sublist(1).indexWhere((element) => element.id == wantedSubtitle.id) ?? -1;
    // A delivery URL means the server serves this track separately (external file, or External delivery
    // when transcoding to HLS, where the stream carries no subtitle track) - load it by URL, don't wait.
    final byUrl = wantedSubtitle.isExternal || wantedSubtitle.url != null;
    if (!byUrl && playbackModel is! TranscodePlaybackModel) {
      if (!await _awaitTracks(() {
        if (identical(_wantedSubtitle, wantedSubtitle)) setSubtitleTrack(wantedSubtitle, playbackModel);
      })) {
        return wantedSubtitle.index;
      }
      if (!identical(_wantedSubtitle, wantedSubtitle)) return _wantedSubtitle?.index ?? -1;
    }
    final internalTrack = subTracks.getRange(2, subTracks.length).toList();
    final subTrack = internalTrack.elementAtOrNull(index);
    if (byUrl && wantedSubtitle.url != null && (wantedSubtitle.isExternal || subTrack == null)) {
      await _selectSubtitle(mpv.SubtitleTrack.uri(wantedSubtitle.url!));
    } else if (subTrack != null) {
      await _selectSubtitle(subTrack);
    }
    // Exactly one renderer per track: plain text goes to the overlay on mobile, styled/bitmap subs stay
    // with libass. Showing both is what doubled every line.
    final isDesktop = defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS;
    _overlayText.value = !isDesktop && _plainTextCodecs.contains(wantedSubtitle.codec.toLowerCase());
    _bitmapSub.value = _bitmapCodecs.contains(wantedSubtitle.codec.toLowerCase());
    if (_player?.platform?.configuration.libass ?? false) {
      await (_player!.platform as dynamic).setProperty('sub-visibility', _overlayText.value ? 'no' : 'yes');
    } else if (_player?.platform is mpv.NativePlayer) {
      // Without libass the overlay draws text, but bitmap subs (now direct-played, not burned in) need mpv.
      await (_player!.platform as dynamic).setProperty('sub-visibility', _bitmapSub.value ? 'yes' : 'no');
    }
    return wantedSubtitle.index;
  }

  @override
  Future<void> addToPlaylist(String url) async => _player?.add(mpv.Media(url));

  @override
  Future<void> removeFromPlaylist(int index) async => _player?.remove(index);

  @override
  Future<void> playerNext() async => _player?.next();

  @override
  Future<void> playerPrevious() async => _player?.previous();

  @override
  Stream<int> get playlistIndexStream => _player?.stream.playlist.map((p) => p.index) ?? const Stream<int>.empty();

  @override
  Future<void> stop() async {
    // A load still under way would open the video again, with no screen to close it from.
    _loadCompleter = null;
    _endLoad();
    // mpv answers later: until then the next video was given this one's place.
    lastState.update(playing: false, completed: false, position: Duration.zero, duration: Duration.zero);
    unawaited(_audioSession?.setActive(false));
    return _player?.stop();
  }

  @override
  Future<Uint8List?> takeScreenshot() async {
    return _player?.screenshot(format: "image/png", includeLibassSubtitles: true);
  }

  @override
  Widget? videoWidget(
    Key key,
    BoxFit fit,
  ) =>
      _controller == null
          ? null
          : Video(
              key: key,
              controller: _controller!,
              wakelock: false,
              fill: Colors.transparent,
              fit: fit,
              subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
              controls: NoVideoControls,
            );

  @override
  Widget? subtitles(
    bool showOverlay, {
    GlobalKey? controlsKey,
  }) =>
      _controller != null
          ? _VideoSubtitles(
              controller: _controller!,
              overlayText: _overlayText,
              bitmapSub: _bitmapSub,
              showOverlay: showOverlay,
              controlsKey: controlsKey,
            )
          : null;

  @override
  Future<void> shiftSubtitleOffset(Duration offset) async {
    if (_player?.platform is! mpv.NativePlayer) return;

    _subtitleOffset += offset;
    final nativePlayer = _player!.platform as dynamic;
    await nativePlayer.setProperty('sub-delay', (_subtitleOffset.inMilliseconds / 1000).toStringAsFixed(3));
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 300.0);
    if (_fadingOut) return;
    _endFade();
    await _player?.setVolume(_preferredVolume);
  }

  @override
  Future<void> loop(bool loop) async {
    if (loop && _onCompleted == null) {
      _onCompleted = _player?.stream.completed.listen((completed) {
        if (completed) {
          _player?.play();
        }
      });
    } else {
      _onCompleted?.cancel();
    }
  }
}

class _VideoSubtitles extends ConsumerStatefulWidget {
  final VideoController controller;
  final ValueListenable<bool> overlayText;
  final ValueListenable<bool> bitmapSub;
  final bool showOverlay;
  final GlobalKey? controlsKey;

  const _VideoSubtitles({
    required this.controller,
    required this.overlayText,
    required this.bitmapSub,
    this.showOverlay = false,
    this.controlsKey,
  });

  @override
  _VideoSubtitlesState createState() => _VideoSubtitlesState();
}

class _VideoSubtitlesState extends ConsumerState<_VideoSubtitles> {
  late List<String> subtitle;
  String _cachedSubtitleText = '';
  List<String>? _lastSubtitleList;
  StreamSubscription<List<String>>? subscription;

  double? _cachedMenuHeight;

  @override
  void initState() {
    super.initState();
    subtitle = widget.controller.player.state.subtitle;
    subscription = widget.controller.player.stream.subtitle.listen((value) {
      if (mounted) {
        setState(() {
          subtitle = value;
          _lastSubtitleList = null;
        });
      }
    });
    widget.overlayText.addListener(_onTrackKind);
    widget.bitmapSub.addListener(_onTrackKind);
  }

  /// Track switched between overlay/libass/bitmap: redraw now and re-apply the lift.
  void _onTrackKind() {
    if (!mounted) return;
    setState(() {});
    _liftBurnedInSubs();
  }

  double? _subPos;

  /// Subs burned in by mpv (ASS/bitmap) can't use the overlay's positioning, so lift them with
  /// mpv's sub-pos while the controls are on screen, Netflix-style.
  void _liftBurnedInSubs() {
    final platform = widget.controller.player.platform;
    if (!(platform?.configuration.libass ?? false)) return;
    final lift = widget.showOverlay && !widget.overlayText.value && !widget.bitmapSub.value;
    final video = widget.controller.player.state;
    final pos = lift
        ? SubtitlePositionCalculator.burnedInPosition(
            screen: MediaQuery.sizeOf(context),
            aspectRatio: (video.width ?? 16) / (video.height ?? 9),
            fit: ref.read(videoPlayerSettingsProvider).videoFit,
            menuHeight: _cachedMenuHeight ?? 0,
          )
        : 100.0;
    if (pos == _subPos) return;
    _subPos = pos;
    (platform as dynamic).setProperty('sub-pos', pos.toStringAsFixed(0));
  }

  @override
  void dispose() {
    widget.overlayText.removeListener(_onTrackKind);
    widget.bitmapSub.removeListener(_onTrackKind);
    subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    MediaQuery.sizeOf(context); // a resized window moves the controls: measure and lift again
    _measureMenuHeight();

    final settings = ref.watch(subtitleSettingsProvider);
    final padding = MediaQuery.paddingOf(context);

    if (!const ListEquality().equals(subtitle, _lastSubtitleList)) {
      _lastSubtitleList = List<String>.from(subtitle);
      _cachedSubtitleText = subtitle.where((line) => line.trim().isNotEmpty).map((line) => line.trim()).join('\n');
    }

    final text = _cachedSubtitleText;

    final bool isLibassEnabled = widget.controller.player.platform?.configuration.libass ?? false;

    // libass draws styled/bitmap subs itself (sub-visibility=yes); only plain text uses this overlay.
    if ((isLibassEnabled && !widget.overlayText.value) || text.isEmpty) return const SizedBox.shrink();

    final offset = SubtitlePositionCalculator.calculateOffset(
      settings: settings,
      showOverlay: widget.showOverlay,
      screenHeight: MediaQuery.sizeOf(context).height,
      menuHeight: _cachedMenuHeight,
    );

    return SubtitleText(
      subModel: settings,
      padding: padding,
      offset: offset,
      text: text,
    );
  }

  void _measureMenuHeight() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      final RenderBox? renderBox = widget.controlsKey?.currentContext?.findRenderObject() as RenderBox?;
      final newHeight = renderBox?.size.height;

      if (newHeight != _cachedMenuHeight && newHeight != null) {
        setState(() {
          _cachedMenuHeight = newHeight;
        });
      }
      _liftBurnedInSubs();
    });
  }
}
