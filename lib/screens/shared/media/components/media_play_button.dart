import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/screens/shared/animated_fade_size.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/theme/fonts.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/focus_provider.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/widgets/shared/app_icon.dart';
import 'package:fladder/widgets/shared/ensure_visible.dart';

class MediaPlayButton extends ConsumerWidget {
  final ItemBaseModel? item;
  final bool forceFocusOutline;
  final bool showRestartOption;
  final Function(bool restart)? onPressed;
  final Function(bool restart)? onLongPressed;

  const MediaPlayButton({
    required this.item,
    this.forceFocusOutline = false,
    this.showRestartOption = true,
    this.onPressed,
    this.onLongPressed,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = (item?.progress ?? 0) / 100.0;
    final scheme = Theme.of(context).colorScheme;
    final radius = FladderTheme.smallShape.borderRadius;

    return AnimatedFadeSize(
      duration: const Duration(milliseconds: 250),
      child: onPressed == null
          ? const SizedBox.shrink(key: ValueKey('empty'))
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Flexible(
                  // Room for the offset green edge, so nothing clips it.
                  child: Container(
                    margin: const EdgeInsets.only(right: 3, bottom: 3),
                    decoration: BoxDecoration(borderRadius: radius, boxShadow: FladderTheme.printOffset(scheme)),
                    child: FocusButton(
                      onTap: () => onPressed?.call(false),
                      onLongPress: () => onLongPressed?.call(false),
                      autoFocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
                      borderRadius: radius,
                      forceFocusOutline: forceFocusOutline,
                      darkOverlay: false,
                      child: ColoredBox(
                        color: scheme.primary,
                        child: Stack(
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 8,
                                children: [
                                  AppIcon(AppGlyph.play, color: scheme.onPrimary),
                                  Flexible(
                                    child: Text(
                                      item?.playButtonLabel(context.localized) ?? "",
                                      maxLines: 1,
                                      overflow: TextOverflow.fade,
                                      softWrap: false,
                                      style: monoLabel.copyWith(fontSize: 15, color: scheme.onPrimary),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            WatchedStrip(progress),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (progress != 0 && showRestartOption)
                  FocusButton(
                    onTap: () => onPressed?.call(true),
                    onLongPress: () => onLongPressed?.call(true),
                    borderRadius: radius,
                    forceFocusOutline: forceFocusOutline,
                    onFocusChanged: (value) {
                      if (value) {
                        context.ensureVisible(alignment: 1.0);
                      }
                    },
                    child: Container(
                      color: scheme.primaryContainer,
                      padding: const EdgeInsets.all(12),
                      child: Icon(IconsaxPlusBold.refresh, color: scheme.onPrimaryContainer),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// How far you've watched, as a dark strip along the bottom of a pink Play button. Goes in a [Stack].
class WatchedStrip extends StatelessWidget {
  final double progress;
  const WatchedStrip(this.progress, {super.key});

  @override
  Widget build(BuildContext context) => progress <= 0
      ? const SizedBox.shrink()
      : Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              color: Theme.of(context).colorScheme.onPrimary,
              backgroundColor: Colors.transparent,
            ),
          ),
        );
}
