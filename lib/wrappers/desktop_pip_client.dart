import 'package:flutter/widgets.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'package:fladder/wrappers/pip_manager.dart';

/// The mini viewer on a computer: the app's window made small, kept on top and optionally see-through.
class DesktopPipClient implements PipClient {
  static const minOpacity = 0.2;
  static const maxOpacity = 0.9;
  static const _opacityKey = 'miniViewerOpacity';
  static const _transparentKey = 'miniViewerTransparent';

  /// True while the window is the mini viewer, so its size and place aren't saved as the app's own.
  static bool active = false;

  /// How solid the window is while [transparent] is on; kept while it is off.
  static final opacity = ValueNotifier<double>(0.5);
  static final transparent = ValueNotifier<bool>(false);

  static Future<void> _apply() async {
    if (active) await windowManager.setOpacity(transparent.value ? opacity.value : 1);
  }

  /// Also turns transparency on, so the change can be seen.
  static Future<void> setOpacity(double value) {
    opacity.value = value.clamp(minOpacity, maxOpacity);
    transparent.value = true;
    return _apply();
  }

  static Future<void> toggleTransparent() async {
    transparent.value = !transparent.value;
    await _apply();
    await save();
  }

  static Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_opacityKey, opacity.value);
    await prefs.setBool(_transparentKey, transparent.value);
  }

  static Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getDouble(_opacityKey);
    // Older versions had no switch: anything below solid meant on.
    final seeThrough = saved != null && saved < 1;
    opacity.value = seeThrough ? saved.clamp(minOpacity, maxOpacity) : 0.5;
    transparent.value = prefs.getBool(_transparentKey) ?? seeThrough;
  }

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
    await _load();
    await _apply();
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
