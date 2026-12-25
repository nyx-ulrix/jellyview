import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:fladder/models/settings/subtitle_settings_model.dart';

class SubtitlePositionCalculator {
  static const double _fallbackMenuHeightPercentage = 0.15;
  static const double _maxSubtitleOffset = 0.85;

  static double calculateOffset({
    required SubtitleSettingsModel settings,
    required bool showOverlay,
    required double screenHeight,
    double? menuHeight,
  }) {
    if (!showOverlay) {
      return settings.verticalOffset;
    }

    double menuHeightPercentage;

    if (menuHeight != null && screenHeight > 0) {
      menuHeightPercentage = menuHeight / screenHeight;
    } else {
      menuHeightPercentage = _fallbackMenuHeightPercentage;
    }

    final minSafeOffset = menuHeightPercentage;

    if (settings.verticalOffset >= minSafeOffset) {
      return math.min(settings.verticalOffset, _maxSubtitleOffset);
    }

    return math.max(0.0, math.min(minSafeOffset, _maxSubtitleOffset));
  }

  /// mpv's `sub-pos` (100 = bottom of the picture) that keeps subtitles drawn into the picture above the controls.
  /// Counted from the picture, not the window: black bars under it already give the controls room.
  static double burnedInPosition({
    required Size screen,
    required double aspectRatio,
    required BoxFit fit,
    required double menuHeight,
  }) {
    final byWidth = screen.width / aspectRatio;
    final picture = switch (fit) {
      BoxFit.fill || BoxFit.fitHeight => screen.height,
      BoxFit.fitWidth => byWidth,
      BoxFit.cover => math.max(screen.height, byWidth),
      _ => math.min(screen.height, byWidth),
    };
    if (picture <= 0) return 100;
    final covered = math.max(0, menuHeight - (screen.height - picture) / 2);
    return (100 * (1 - covered / picture)).clamp(20, 100).roundToDouble();
  }
}
