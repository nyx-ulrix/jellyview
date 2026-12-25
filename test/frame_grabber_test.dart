import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import 'package:fladder/util/frame_grabber.dart';

void main() {
  test('a converted stream is previewed from the original file', () {
    final url = Uri.parse(originalFileUrl(
        'https://host/base/videos/abc/master.m3u8?DeviceId=d&MediaSourceId=src&ApiKey=key&VideoCodec=h264'));
    expect(url.path, '/base/videos/abc/stream');
    expect(url.queryParameters, {'Static': 'true', 'mediaSourceId': 'src', 'ApiKey': 'key'});
    expect(originalFileUrl(r'C:\Videos\a.mkv'), r'C:\Videos\a.mkv');
    expect(originalFileUrl('https://host/Videos/a/stream?Static=true'), 'https://host/Videos/a/stream?Static=true');
  });

  // Needs a real video and libmpv: FRAME_TEST_VIDEO and FRAME_TEST_MPV.
  final video = Platform.environment['FRAME_TEST_VIDEO'];
  test('reads frames from a video', () async {
    MediaKit.ensureInitialized(libmpv: Platform.environment['FRAME_TEST_MPV']);
    final grabber = FrameGrabber(video!);
    for (final seconds in [5, 40, 15]) {
      final watch = Stopwatch()..start();
      await grabber.request(Duration(seconds: seconds), (frame) {
        File('$video.$seconds.jpg').writeAsBytesSync(frame);
      });
      // ignore: avoid_print
      print('$seconds s: ${watch.elapsedMilliseconds} ms');
      expect(File('$video.$seconds.jpg').existsSync(), isTrue);
    }
    grabber.dispose();
  }, skip: video == null);
}
