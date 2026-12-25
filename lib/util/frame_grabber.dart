import 'dart:typed_data';

import 'package:media_kit/media_kit.dart' as mpv;

/// The url to read [url]'s original file from. A converted stream is made on demand by the server, and asking for
/// another part of it would interrupt the one being watched.
String originalFileUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.path.toLowerCase().endsWith('.m3u8')) return url;
  final query = {for (final entry in uri.queryParameters.entries) entry.key.toLowerCase(): entry.value};
  final source = query['mediasourceid'];
  final key = query['apikey'] ?? query['api_key'];
  return uri.replace(
    pathSegments: [...uri.pathSegments.take(uri.pathSegments.length - 1), 'stream'],
    queryParameters: {'Static': 'true', if (source != null) 'mediaSourceId': source, if (key != null) 'ApiKey': key},
  ).toString();
}

/// Reads small still frames out of a video with a second, silent player.
class FrameGrabber {
  FrameGrabber(this.url);

  final String url;
  mpv.Player? _player;
  Future<bool>? _opening;
  Duration? _wanted;
  bool _busy = false;
  bool _disposed = false;

  /// Calls [onFrame] with the frame near [position]. While one is being read only the newest request is kept.
  Future<void> request(Duration position, void Function(Uint8List frame) onFrame) async {
    _wanted = position;
    if (_busy) return;
    _busy = true;
    try {
      while (_wanted != null && !_disposed) {
        final next = _wanted!;
        _wanted = null;
        final frame = await _grab(next);
        if (frame != null && !_disposed) onFrame(frame);
      }
    } catch (_) {
      // Only a preview: the time is still shown without it.
    } finally {
      _busy = false;
    }
  }

  Future<bool> _open() async {
    mpv.MediaKit.ensureInitialized();
    final player = _player = mpv.Player(
      configuration: const mpv.PlayerConfiguration(bufferSize: 4 * 1024 * 1024, muted: true),
    );
    final native = player.platform as dynamic;
    for (final entry in const {
      'aid': 'no',
      'sid': 'no',
      'cache': 'no',
      'hr-seek': 'no',
      'network-timeout': '45',
      'vid': 'auto',
    }.entries) {
      await native.setProperty(entry.key, entry.value);
    }
    await player.open(mpv.Media(url), play: false);
    int width = 0, height = 0;
    final known = await _until(() async {
      width = int.tryParse(await native.getProperty('video-params/dw') as String) ?? 0;
      height = int.tryParse(await native.getProperty('video-params/dh') as String) ?? 0;
      return width > 0 && height > 0;
    }, seconds: 45);
    if (!known || _disposed) return false;
    // mpv's own filter: the Android build has no lavfi scaler.
    await native.setProperty('vf', 'format=convert=yes:w=320:h=${(160 * height / width).round() * 2}');
    return true;
  }

  Future<Uint8List?> _grab(Duration position) async {
    if (!await (_opening ??= _open()) || _disposed) return null;
    final player = _player!;
    final native = player.platform as dynamic;
    await player.seek(position);
    if (!await _until(() async => await native.getProperty('seeking') == 'no') || _disposed) return null;
    return player.screenshot();
  }

  Future<bool> _until(Future<bool> Function() done, {int seconds = 15}) async {
    final watch = Stopwatch()..start();
    while (!_disposed && watch.elapsed < Duration(seconds: seconds)) {
      if (await done()) return true;
      await Future.delayed(const Duration(milliseconds: 20));
    }
    return false;
  }

  void dispose() {
    _disposed = true;
    _player?.dispose();
  }
}
