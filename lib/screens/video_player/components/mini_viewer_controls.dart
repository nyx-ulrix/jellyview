import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/providers/pip_provider.dart';
import 'package:fladder/providers/settings/video_player_settings_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/screens/video_player/components/video_progress_bar.dart';
import 'package:fladder/screens/video_player/components/video_volume_slider.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/widgets/shared/app_icon.dart';
import 'package:fladder/wrappers/desktop_pip_client.dart';

/// Controls of the mini viewer on a computer. They show while the mouse moves over it or a key is pressed;
/// dragging anywhere else moves the window.
class MiniViewerControls extends ConsumerStatefulWidget {
  final VoidCallback onClose;

  const MiniViewerControls({required this.onClose, super.key});

  @override
  ConsumerState<MiniViewerControls> createState() => _MiniViewerControlsState();
}

class _MiniViewerControlsState extends ConsumerState<MiniViewerControls> {
  bool _visible = true;
  bool _showSlider = false;
  double? _seeking;
  double _lastVolume = 100;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _show() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () => _set(false));
    _set(true);
  }

  void _set(bool visible) {
    if (!mounted || visible == _visible) return;
    setState(() {
      _visible = visible;
      if (!visible) _showSlider = false;
    });
  }

  void _toggleSlider() {
    _show();
    setState(() => _showSlider = !_showSlider);
  }

  /// Esc closes the transparency slider first, then the mini viewer.
  void _escape() => _showSlider ? _toggleSlider() : _back();

  void _mute() {
    final volume = ref.read(videoPlayerSettingsProvider).volume;
    if (volume != 0) _lastVolume = volume;
    ref.read(videoPlayerSettingsProvider.notifier).setVolume(volume == 0 ? _lastVolume : 0);
  }

  void _back() => ref.read(pipManagerProvider).leave();

  void _playPause() => ref.read(videoPlayerProvider).playOrPause();

  Future<void> _close() async {
    // Leaving removes this widget, so take the callback first.
    final onClose = widget.onClose;
    await ref.read(pipManagerProvider).leave();
    onClose();
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _escape,
        const SingleActivator(LogicalKeyboardKey.space): _playPause,
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, __) {
          _show();
          return KeyEventResult.ignored;
        },
        child: MouseRegion(
          onHover: (_) => _show(),
          onExit: (_) => _set(false),
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => windowManager.startDragging(),
                onTap: _showSlider ? _toggleSlider : _show,
                onDoubleTap: _back,
              ),
              IgnorePointer(
                ignoring: !_visible,
                child: AnimatedOpacity(
                  opacity: _visible ? 1 : 0,
                  duration: const Duration(milliseconds: 150),
                  child: IconTheme.merge(
                    data: const IconThemeData(color: Colors.white, size: 20),
                    child: Stack(
                      children: [
                        const Positioned.fill(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  stops: [0, 0.3, 0.55, 1],
                                  colors: [Colors.black54, Colors.transparent, Colors.transparent, Colors.black87],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 4,
                          left: 4,
                          right: 4,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _button(
                                tooltip: context.localized.miniViewerReturn,
                                onPressed: _back,
                                icon: const Icon(Icons.picture_in_picture_alt_rounded),
                              ),
                              _button(
                                tooltip: context.localized.close,
                                onPressed: _close,
                                icon: const Icon(Icons.close_rounded),
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          left: 4,
                          right: 4,
                          bottom: 4,
                          child: Column(mainAxisSize: MainAxisSize.min, children: [_seekBar(), _bottomRow()]),
                        ),
                        if (_showSlider) Positioned(right: 4, bottom: 58, child: _transparencySlider()),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _button({String? tooltip, VoidCallback? onPressed, required Widget icon, bool selected = false}) => IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        iconSize: 20,
        color: Colors.white,
        style: IconButton.styleFrom(
          fixedSize: const Size.square(36),
          minimumSize: const Size.square(36),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          disabledForegroundColor: Colors.white38,
          backgroundColor: selected ? Colors.white24 : Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
        icon: icon,
      );

  SliderThemeData _thin(double thumb) => SliderThemeData(
        trackHeight: 3,
        trackShape: CustomTrackShape(),
        activeTrackColor: Colors.white,
        inactiveTrackColor: Colors.white30,
        thumbColor: Colors.white,
        overlayShape: SliderComponentShape.noOverlay,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: thumb, elevation: 0, pressedElevation: 0),
      );

  Widget _seekBar() => Consumer(builder: (context, ref, _) {
        final (position, duration) = ref.watch(mediaPlaybackProvider.select((v) => (v.position, v.duration)));
        final length = duration.inMilliseconds.toDouble();
        return Container(
          height: 14,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: SliderTheme(
            data: _thin(4),
            child: Slider(
              max: length > 0 ? length : 1,
              value: length > 0 ? (_seeking ?? position.inMilliseconds.toDouble()).clamp(0, length) : 0,
              // Until the length is known a click would mean 0:00.
              onChanged: length > 0
                  ? (value) {
                      _show();
                      setState(() => _seeking = value);
                    }
                  : null,
              onChangeEnd: (value) {
                setState(() => _seeking = null);
                ref.read(videoPlayerProvider).seek(Duration(milliseconds: value.round()));
              },
            ),
          ),
        );
      });

  Widget _bottomRow() {
    final next = ref.watch(playBackModel.select((value) => value?.nextVideo));
    final buffering = ref.watch(mediaPlaybackProvider.select((value) => value.buffering));
    final playing = ref.watch(mediaPlaybackProvider.select((value) => value.playing));
    final volume = ref.watch(videoPlayerSettingsProvider.select((value) => value.volume));
    return Row(
      children: [
        _button(
          onPressed: _playPause,
          icon: AppIcon(playing ? AppGlyph.pause : AppGlyph.play, size: 26),
        ),
        if (next != null)
          _button(
            tooltip: next.detailedName(context.localized),
            onPressed: buffering ? null : () => ref.read(playbackModelHelper).loadNewVideo(next),
            icon: const Icon(Icons.skip_next_rounded, size: 24),
          ),
        _button(onPressed: _mute, icon: Icon(volumeIcon(volume))),
        const Spacer(),
        // Click switches it, right-click (or the menu key) shows how much.
        CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.contextMenu): _toggleSlider},
          child: GestureDetector(
            onSecondaryTap: _toggleSlider,
            child: ValueListenableBuilder(
              valueListenable: DesktopPipClient.transparent,
              builder: (context, on, _) => Semantics(
                toggled: on,
                child: _button(
                  tooltip: context.localized.miniViewerTransparency,
                  onPressed: DesktopPipClient.toggleTransparent,
                  selected: on,
                  icon: _TransparencyIcon(on: on),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _transparencySlider() => Container(
        width: 100,
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: SliderTheme(
          data: _thin(5),
          child: ValueListenableBuilder(
            valueListenable: DesktopPipClient.opacity,
            builder: (context, opacity, _) => Slider(
              min: 1 - DesktopPipClient.maxOpacity,
              max: 1 - DesktopPipClient.minOpacity,
              value: (1 - opacity).clamp(1 - DesktopPipClient.maxOpacity, 1 - DesktopPipClient.minOpacity),
              semanticFormatterCallback: (value) =>
                  '${context.localized.miniViewerTransparency} ${(value * 100).round()}%',
              onChanged: (value) {
                _show();
                DesktopPipClient.setOpacity(1 - value);
              },
              onChangeEnd: (_) => DesktopPipClient.save(),
            ),
          ),
        ),
      );
}

/// A window in a frame, see-through when transparency is on.
class _TransparencyIcon extends StatelessWidget {
  final bool on;
  const _TransparencyIcon({required this.on});

  @override
  Widget build(BuildContext context) => Container(
        width: 18,
        height: 18,
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.white, width: 1.5),
          borderRadius: BorderRadius.circular(3),
        ),
        child: ColoredBox(color: on ? Colors.white38 : Colors.white),
      );
}
