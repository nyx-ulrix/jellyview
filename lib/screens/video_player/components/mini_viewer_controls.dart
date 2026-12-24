import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'package:fladder/providers/pip_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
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
    if (mounted && visible != _visible) setState(() => _visible = visible);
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
        const SingleActivator(LogicalKeyboardKey.escape): _back,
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
                onTap: _show,
                onDoubleTap: _back,
              ),
              IgnorePointer(
                ignoring: !_visible,
                child: AnimatedOpacity(
                  opacity: _visible ? 1 : 0,
                  duration: const Duration(milliseconds: 150),
                  child: Stack(
                    children: [
                      const Positioned.fill(child: IgnorePointer(child: ColoredBox(color: Colors.black54))),
                      Align(
                        alignment: Alignment.topRight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: context.localized.miniViewerReturn,
                              onPressed: _back,
                              icon: const Icon(Icons.open_in_full_rounded, size: 20),
                            ),
                            IconButton(
                              tooltip: context.localized.close,
                              onPressed: _close,
                              icon: const Icon(Icons.close_rounded, size: 20),
                            ),
                          ],
                        ),
                      ),
                      Center(
                        child: IconButton(
                          iconSize: 38,
                          onPressed: _playPause,
                          icon: AppIcon(
                            ref.watch(mediaPlaybackProvider.select((value) => value.playing))
                                ? AppGlyph.pause
                                : AppGlyph.play,
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.bottomCenter,
                        // A slider fills any height it is given, which would cover the buttons above.
                        child: SizedBox(
                          height: 40,
                          child: Row(
                            children: [
                              const SizedBox(width: 12),
                              Tooltip(
                                message: context.localized.miniViewerTransparency,
                                child: const Icon(Icons.opacity_rounded, size: 18),
                              ),
                              Expanded(
                                child: ValueListenableBuilder(
                                  valueListenable: DesktopPipClient.opacity,
                                  builder: (context, opacity, _) => Slider(
                                    max: 1 - DesktopPipClient.minOpacity,
                                    value: 1 - opacity,
                                    semanticFormatterCallback: (value) =>
                                        '${context.localized.miniViewerTransparency} ${(value * 100).round()}%',
                                    onChanged: (value) {
                                      _show();
                                      DesktopPipClient.setOpacity(1 - value);
                                    },
                                    onChangeEnd: (_) => DesktopPipClient.saveOpacity(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
