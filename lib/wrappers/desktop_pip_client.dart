import 'package:flutter/widgets.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'package:fladder/wrappers/pip_manager.dart';

/// The mini viewer on a computer: the app's window made small, kept on top and optionally see-through.
class DesktopPipClient implements PipClient {
  static const minOpacity = 0.2;
  static const _opacityKey = 'miniViewerOpacity';

  /// True while the window is the mini viewer, so its size and place aren't saved as the app's own.
  static bool active = false;
  static final opacity = ValueNotifier<double>(1);

  static Future<void> setOpacity(double value) async {
    opacity.value = value.clamp(minOpacity, 1.0);
    if (active) await windowManager.setOpacity(opacity.value);
  }

  static Future<void> saveOpacity() async =>
      (await SharedPreferences.getInstance()).setDouble(_opacityKey, opacity.value);

  void Function(bool isInPip)? _observer;
  Rect? _bounds;
  bool _wasMaximized = false;
  double _aspect = 16 / 9;

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<bool> isAutoEnterSupported() async => false;

  @override
  Future<void> setup({
    required double aspectWidth,
    required double aspectHeight,
    required bool autoEnterEnabled,
  }) async =>
      _aspect = aspectWidth / aspectHeight;

  @override
  Future<void> disableAutoEnter() async {}

  @override
  Future<bool> start() async {
    if (active) return true;
    active = true;
    if (await windowManager.isFullScreen()) await windowManager.setFullScreen(false);
    _wasMaximized = await windowManager.isMaximized();
    if (_wasMaximized) {
      await windowManager.unmaximize();
      // Windows does this a moment later; resizing before then leaves the picture at the old size.
      for (var i = 0; i < 40 && await windowManager.isMaximized(); i++) {
        await Future.delayed(const Duration(milliseconds: 25));
      }
    }
    _bounds = await windowManager.getBounds();
    // The small layout goes up first, so the full controls never get squeezed into the small window.
    _observer?.call(true);
    await windowManager.setMinimumSize(Size(240, 240 / _aspect));
    await windowManager.setSize(Size(480, 480 / _aspect));
    await windowManager.setAlignment(Alignment.bottomRight);
    await windowManager.setAspectRatio(_aspect);
    await windowManager.setAlwaysOnTop(true);
    await setOpacity((await SharedPreferences.getInstance()).getDouble(_opacityKey) ?? 1);
    return true;
  }

  @override
  Future<void> stop() async {
    if (!active) return;
    // First, so a second call can't resize a window that is already going back to maximised.
    active = false;
    await windowManager.setOpacity(1);
    await windowManager.setAlwaysOnTop(false);
    await windowManager.setAspectRatio(0);
    await windowManager.setMinimumSize(Size.zero);
    if (_bounds != null) await windowManager.setBounds(_bounds);
    if (_wasMaximized) await windowManager.maximize();
    _observer?.call(false);
  }

  @override
  void registerStateChangedObserver(void Function(bool isInPip) observer) => _observer = observer;

  @override
  Future<void> dispose() => stop();
}
