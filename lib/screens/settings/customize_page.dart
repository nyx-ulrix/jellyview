import 'package:flutter/material.dart';

import 'package:flutter_blurhash/flutter_blurhash.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/settings/home_settings_model.dart';
import 'package:fladder/models/settings/subtitle_settings_model.dart';
import 'package:fladder/providers/dashboard_provider.dart';
import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/settings/home_settings_provider.dart';
import 'package:fladder/providers/settings/subtitle_settings_provider.dart';
import 'package:fladder/providers/views_provider.dart';
import 'package:fladder/screens/settings/client_sections/client_settings_theme.dart';
import 'package:fladder/screens/settings/settings_list_tile.dart';
import 'package:fladder/screens/settings/widgets/settings_label_divider.dart';
import 'package:fladder/screens/settings/widgets/settings_list_group.dart';
import 'package:fladder/screens/video_player/components/video_subtitle_controls.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/fladder_image.dart';
import 'package:fladder/widgets/shared/fladder_slider.dart';

/// One place for how the app looks. Every control applies instantly, and the preview beside
/// them (above them on phones) shows the result (posters, accent colour and a subtitle line) while you change it.
class CustomizePage extends ConsumerWidget {
  const CustomizePage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CustomizePage()));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clientSettings = ref.watch(clientSettingsProvider);
    final showBanner = ref.watch(homeSettingsProvider.select((value) => value.homeBanner)) != HomeBanner.hide;
    final theme = Theme.of(context);

    Widget settings(EdgeInsets padding) => ListView(
          padding: padding.copyWith(bottom: 32 + MediaQuery.paddingOf(context).bottom),
          children: [
            ...buildClientSettingsTheme(context, ref),
            const SizedBox(height: 24),
            ...settingsListGroup(context, const SettingsLabelDivider(label: 'Home'), [
              SettingsListTile(
                label: const Text('Show slideshow'),
                subLabel: const Text('The big rotating banner at the top of Home'),
                onTap: () => ref
                    .read(homeSettingsProvider.notifier)
                    .update((s) => s.copyWith(homeBanner: showBanner ? HomeBanner.hide : HomeBanner.banner)),
                trailing: Switch(
                  value: showBanner,
                  onChanged: (on) => ref
                      .read(homeSettingsProvider.notifier)
                      .update((s) => s.copyWith(homeBanner: on ? HomeBanner.banner : HomeBanner.hide)),
                ),
              ),
              Column(
                children: [
                  SettingsListTile(
                    label: const Text('Poster size'),
                    trailing: Text('${(clientSettings.posterSize * 100).round()}%', style: theme.textTheme.bodyLarge),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: FladderSlider(
                      min: 0.5,
                      max: 1.5,
                      divisions: 20,
                      value: clientSettings.posterSize,
                      onChanged: (value) =>
                          ref.read(clientSettingsProvider.notifier).update((c) => c.copyWith(posterSize: value)),
                    ),
                  ),
                ],
              ),
            ]),
            const SizedBox(height: 24),
            ...settingsListGroup(
              context,
              const SettingsLabelDivider(label: 'Subtitles'),
              const [VideoSubtitleControls()],
            ),
          ],
        );

    return Padding(
      padding: EdgeInsetsDirectional.only(start: AdaptiveLayout.maybeOf(context)?.data.sideBarWidth ?? 0),
      child: Scaffold(
        appBar: AppBar(title: const Text('Customize')),
        body: SafeArea(
          top: false,
          bottom: false,
          child: LayoutBuilder(
            builder: (context, box) {
              // Room for both: the preview beside the settings instead of on top of them.
              if (box.maxWidth >= 720) {
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1280),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 2,
                          // A window too short to fill (a phone on its side) scrolls instead.
                          child: box.maxHeight >= 480
                              ? const _Preview(fill: true)
                              : const SingleChildScrollView(child: _Preview()),
                        ),
                        Expanded(flex: 3, child: settings(const EdgeInsets.fromLTRB(8, 12, 20, 0))),
                      ],
                    ),
                  ),
                );
              }
              return Column(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: box.maxHeight * 0.45),
                    child: const SingleChildScrollView(child: _Preview()),
                  ),
                  const Divider(height: 1),
                  Expanded(child: settings(const EdgeInsets.fromLTRB(8, 16, 8, 0))),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Preview extends ConsumerWidget {
  /// Takes all the room it is given; otherwise it is as small as it can be.
  final bool fill;
  const _Preview({this.fill = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final posterSize = ref.watch(clientSettingsProvider.select((value) => value.posterSize));
    final subtitles = ref.watch(subtitleSettingsProvider);
    final home = ref.watch(dashboardProvider);
    final newest = ref.watch(viewsProvider.select((value) => value.dashboardViews)).expand((v) => v.recentlyAdded);
    // Real artwork from Home when it's loaded; plain tiles otherwise.
    final posters = <ItemBaseModel?>[...home.nextUp, ...home.resumeVideo, ...newest].take(12).toList();
    while (posters.length < 12) {
      posters.add(null);
    }

    // A frame of "video" with a subtitle line drawn exactly as the player will draw it.
    final frame = ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const Image(image: BlurHashImage('LEF}}|0000~p8w~W%N4n~pIU4o%g'), fit: BoxFit.cover),
          SubtitleText(
            subModel: subtitles,
            padding: EdgeInsets.zero,
            offset: subtitles.verticalOffset,
            text: 'This is how subtitles will look.',
          ),
        ],
      ),
    );

    return Container(
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              // Filling: four across at 100%.
              final posterWidth = (fill ? (box.maxWidth - 24) / 4 : 84) * posterSize;
              return SizedBox(
                height: posterWidth * 1.5,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: posters.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, i) => ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: posterWidth,
                      child: posters[i]?.getPosters?.primary != null
                          ? FladderImage(image: posters[i]!.getPosters!.primary, fit: BoxFit.cover)
                          : ColoredBox(color: theme.colorScheme.surfaceContainerHighest),
                    ),
                  ),
                ),
              );
            },
          ),
          Row(
            spacing: 8,
            children: [
              FilledButton.icon(
                  onPressed: () {}, icon: const Icon(Icons.play_arrow_rounded), label: const Text('Play')),
              OutlinedButton(onPressed: () {}, child: const Text('My List')),
            ],
          ),
          if (fill)
            Flexible(child: AspectRatio(aspectRatio: 16 / 9, child: frame))
          else
            SizedBox(width: 240, height: 135, child: FittedBox(child: SizedBox(width: 480, height: 270, child: frame))),
        ],
      ),
    );
  }
}
