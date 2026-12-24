import 'package:fladder/theme.dart';
import 'package:fladder/widgets/shared/app_icon.dart';
import 'package:flutter/material.dart';

/// The one play / pause button: a square pink block with a dark glyph, a dark keyline and the green offset edge.
/// It paints its own background, so it reads the same over a bright or a dark picture.
class PlayPauseButton extends StatelessWidget {
  final bool playing;
  final VoidCallback? onPressed;
  final double size;
  final String? tooltip;

  /// Drawn over the block, for example how far you've watched.
  final Widget? overlay;

  const PlayPauseButton({
    required this.onPressed,
    this.playing = false,
    this.size = 48,
    this.tooltip,
    this.overlay,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = FladderTheme.smallShape.borderRadius;
    final enabled = onPressed != null;
    return Container(
      width: size,
      height: size,
      // Room for the offset edge, so nothing clips it.
      margin: const EdgeInsets.only(right: 3, bottom: 3),
      decoration: BoxDecoration(borderRadius: radius, boxShadow: enabled ? FladderTheme.printOffset(scheme) : null),
      child: Stack(
        fit: StackFit.expand,
        children: [
          IconButton(
            tooltip: tooltip ?? (playing ? 'Pause' : 'Play'),
            onPressed: onPressed,
            padding: EdgeInsets.zero,
            iconSize: size * 0.62,
            style: ButtonStyle(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: WidgetStatePropertyAll(enabled ? scheme.primary : scheme.surfaceContainerHighest),
              foregroundColor: WidgetStatePropertyAll(enabled ? scheme.onPrimary : scheme.outline),
              overlayColor: WidgetStatePropertyAll(scheme.onPrimary.withValues(alpha: 0.12)),
              shape: WidgetStatePropertyAll(FladderTheme.smallShape),
              side: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? BorderSide(width: 4, color: scheme.secondary, strokeAlign: BorderSide.strokeAlignOutside)
                    : BorderSide(width: 1.5, color: Colors.black.withValues(alpha: 0.85)),
              ),
            ),
            icon: AppIcon(playing ? AppGlyph.pause : AppGlyph.play),
          ),
          if (overlay != null) overlay!,
        ],
      ),
    );
  }
}
