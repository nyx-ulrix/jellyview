import 'dart:async';

/// Presses the skip button by itself after [delay] of playback without any input.
class AutoSkipCountdown {
  static const delay = Duration(seconds: 5);

  /// Whether it is counting down to a skip right now.
  bool get running => _timer?.isActive == true;

  Timer? _timer;
  String? _segment;
  String? _declined;

  /// Call on every playback update. [segment] must differ between episodes, or an intro kept in one
  /// episode would also be kept in the next.
  void update(String? segment, {required bool eligible, required void Function() onSkip}) {
    if (!eligible || segment == null || segment == _declined) return cancel();
    if (_timer != null && _segment == segment) return;
    _timer?.cancel();
    _segment = segment;
    _timer = Timer(delay, onSkip);
  }

  /// Any input while the countdown runs keeps the segment; the button stays.
  void decline() {
    if (_timer?.isActive != true) return;
    cancel();
    _declined = _segment;
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}
