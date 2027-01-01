import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/playback/transcode_playback_model.dart';
import 'package:fladder/models/settings/video_player_settings.dart';
import 'package:fladder/wrappers/players/lib_mpv.dart';
import 'package:fladder/wrappers/players/mpv_platform.dart';

import 'next_episode_at_end_test.dart' show episode;

final _sound = AudioStreamModel(
  displayTitle: 'Sound',
  name: 'Sound',
  codec: 'mp3',
  isDefault: true,
  isExternal: false,
  index: 1,
  language: 'eng',
  channelLayout: 'stereo',
  sampleRate: null,
  channels: null,
  bitRate: null,
  bitDepth: null,
  profile: null,
  spatialFormat: null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Needs a real video and libmpv: FRAME_TEST_VIDEO and FRAME_TEST_MPV.
  final video = Platform.environment['FRAME_TEST_VIDEO'];
  test('a video opens at its place, and a failed open is noticed', () async {
    MediaKit.ensureInitialized(libmpv: Platform.environment['FRAME_TEST_MPV']);
    final player = createMpvPlayer(const PlayerConfiguration(muted: true));
    await (player.platform as NativePlayer).setProperty('vid', 'auto'); // Off until a screen is attached.
    await watchOpening(player);

    const start = Duration(seconds: 30);
    setStart(player, start);
    final first = player.stream.position.firstWhere((position) => position > Duration.zero);
    await player.open(Media(video!, start: start));
    await player.seek(Duration.zero); // As connecting the picture does.
    expect(await first.timeout(const Duration(seconds: 10)), greaterThan(const Duration(seconds: 28)));
    expect(stillOpening(player), isTrue);

    await player.open(Media('$video.missing'));
    await Future.delayed(const Duration(seconds: 2));
    expect(stillOpening(player), isFalse);

    // Closed before mpv answers: nobody is left waiting.
    final setting = (player.platform as NativePlayer).setProperty('sub-delay', '0');
    await player.dispose();
    await setting.timeout(const Duration(seconds: 5));
  }, skip: video == null);

  // And FRAME_TEST_MUSIC, a sound file.
  final music = Platform.environment['FRAME_TEST_MUSIC'];
  test('a track picked while paused plays, and a pause during a crossfade holds', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    MediaKit.ensureInitialized(libmpv: Platform.environment['FRAME_TEST_MPV']);
    const screen = MethodChannel('com.alexmercerind/media_kit_video');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(screen, (call) async {
      if (!call.method.endsWith('Create')) return null;
      final shown = MethodCall('VideoOutput.Resize', {
        'handle': int.parse(call.arguments['handle']),
        'id': 1,
        'rect': {'left': 0, 'top': 0, 'width': 1, 'height': 1},
      });
      await messenger.handlePlatformMessage(screen.name, screen.codec.encodeMethodCall(shown), null);
      return null;
    });
    final player = LibMPV();
    final ready = player.init(VideoPlayerSettingsModel(internalVolume: 0));
    await Future.delayed(const Duration(milliseconds: 100));
    WidgetsBinding.instance
      ..handleBeginFrame(Duration.zero) // The screen attaches after a frame, and a track waits for it.
      ..handleDrawFrame();
    await ready;
    player.setMusicPlaybackMode(true);
    Future<bool> moves() async {
      await Future.delayed(const Duration(milliseconds: 700));
      final from = player.lastState.position;
      await Future.delayed(const Duration(milliseconds: 1200));
      return player.lastState.position > from;
    }

    // Starting takes a while on a busy computer.
    Future<(bool, bool)> plays() async {
      for (var i = 0; i < 5; i++) {
        if (await moves()) return (true, player.lastState.playing);
      }
      return (false, player.lastState.playing);
    }

    await player.loadVideo(music!, true);
    expect(await plays(), (true, true));
    await player.pause();
    expect(await moves(), isFalse);

    await player.loadVideo(music, true);
    expect(await plays(), (true, true));

    await player.pause();
    await player.crossfadeToUrl(music, Duration.zero);
    expect(await plays(), (true, true));

    final fading = player.crossfadeToUrl(music, Duration.zero);
    await Future.delayed(const Duration(milliseconds: 150));
    await player.pause();
    await fading;
    expect((await moves(), player.lastState.playing), (false, false));
    await player.playOrPause();
    expect(await plays(), (true, true));

    // "No audio" stays on in mpv until something is picked.
    final converted = TranscodePlaybackModel(item: episode(1), media: null, playbackInfo: null);
    await player.setAudioTrack(AudioStreamModel.no(), converted);
    await player.setAudioTrack(_sound, converted);
    await player.loadVideo(music, true);
    expect(await plays(), (true, true));

    // While the next track is opened.
    final opening = player.loadVideo(music, true);
    await player.playOrPause();
    await opening;
    expect((await moves(), player.lastState.playing), (false, false));

    // Moved to another place while a slow server has yet to answer.
    final bytes = await File(music).readAsBytes();
    final server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) async {
      await Future.delayed(const Duration(seconds: 2));
      final from = int.parse(RegExp(r'\d+').stringMatch(request.headers.value('range') ?? '') ?? '0');
      request.response
        ..statusCode = HttpStatus.partialContent
        ..headers.set('accept-ranges', 'bytes')
        ..headers.set('content-range', 'bytes $from-${bytes.length - 1}/${bytes.length}')
        ..contentLength = bytes.length - from
        ..add(bytes.sublist(from));
      await request.response.close().catchError((_) {});
    });
    await player.loadVideo('http://127.0.0.1:${server.port}/a.mp3', true, startPosition: const Duration(seconds: 40));
    await Future.delayed(const Duration(milliseconds: 500));
    await player.seek(const Duration(seconds: 2));
    await Future.delayed(const Duration(seconds: 6));
    expect(await plays(), (true, true));
    expect(player.lastState.position, lessThan(const Duration(seconds: 35)));
    await server.close(force: true);
    await player.dispose();
    debugDefaultTargetPlatformOverride = null;
  }, skip: music == null, timeout: const Timeout(Duration(minutes: 2)));
}
