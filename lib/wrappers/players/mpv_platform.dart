import 'dart:async';

import 'package:media_kit/media_kit.dart' as mpv;

mpv.Player createMpvPlayer(mpv.PlayerConfiguration configuration) =>
    mpv.Player(configuration: configuration, platformPlayer: _MpvPlatform(configuration: configuration));

/// Where the video about to be opened begins.
void setStart(mpv.Player player, Duration start) {
  final platform = player.platform;
  if (platform is _MpvPlatform) platform._start = start;
}

/// Follows whether [player] has something to open or play, for [stillOpening].
Future<void> watchOpening(mpv.Player player) async {
  final platform = player.platform;
  if (platform is! _MpvPlatform || platform._idle != null) return;
  platform._idle = false;
  // Events, not the 'idle-active' property: media_kit holds the main thread to read a property that changed.
  const startFile = 6, endFile = 7;
  await platform.observeEvent(startFile, (_) async => platform._idle = false);
  await platform.observeEvent(endFile, (_) async => platform._idle = true);
}

/// False once opening has failed: mpv then has nothing left to do.
bool stillOpening(mpv.Player player) {
  final platform = player.platform;
  return platform is _MpvPlatform && platform._idle == false;
}

/// Counts how often [player] had a picture ready after opening or seeking. Starts counting when first asked.
Future<int> picturesReady(mpv.Player player) async {
  final platform = player.platform;
  if (platform is! _MpvPlatform) return 0;
  if (platform._pictures == null) {
    platform._pictures = 0;
    const playbackRestart = 21;
    await platform.observeEvent(playbackRestart, (_) async => platform._pictures = platform._pictures! + 1);
  }
  return platform._pictures!;
}

class _MpvPlatform extends mpv.NativePlayer {
  _MpvPlatform({required super.configuration}) {
    stream.position.listen((position) {
      if (position > Duration.zero) _start = null;
    });
    release.add(() async => _gone.complete());
  }

  /// mpv doesn't answer any more once it is closed.
  final _gone = Completer<void>();

  Duration? _start;
  bool? _idle;
  int? _pictures;

  /// media_kit's own version holds the app's main thread until mpv answers. While a video opens mpv is busy for long
  /// enough that the app froze, halfway through turning the screen. This one waits without holding anything up.
  @override
  Future<void> setProperty(String property, String value, {bool waitForInitialization = true}) => Future.any([
        command(['set', property, value], waitForInitialization: waitForInitialization),
        _gone.future,
      ]);

  /// Connecting the picture seeks to the current position, which is still 0:00 before the first frame: the video would
  /// begin there instead of where it was left.
  @override
  Future<void> seek(Duration duration, {bool synchronized = true}) {
    final early = duration == Duration.zero && state.position == Duration.zero;
    return super.seek(early ? _start ?? duration : duration, synchronized: synchronized);
  }
}
