import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/screens/shared/media/components/media_play_button.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/item_base_model/play_item_helpers.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/widgets/shared/app_icon.dart';

class BannerPlayButton extends ConsumerWidget {
  final ItemBaseModel item;
  const BannerPlayButton({
    super.key,
    required this.item,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final radius = FladderTheme.smallShape.borderRadius;
    return Align(
      alignment: Alignment.bottomRight,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: radius, boxShadow: FladderTheme.printOffset(scheme)),
          child: Material(
            color: scheme.primary,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: SizedBox.square(
              dimension: 60,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  IconButton(
                    tooltip: context.localized.play(item.name),
                    onPressed: () => item.play(context, ref),
                    color: scheme.onPrimary,
                    icon: const AppIcon(AppGlyph.play, size: 30),
                  ),
                  WatchedStrip(item.userData.progress / 100),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
