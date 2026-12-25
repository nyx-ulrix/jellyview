import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/settings/key_combinations.dart';
import 'package:fladder/models/settings/video_player_settings.dart';
import 'package:fladder/providers/settings/video_player_settings_provider.dart';

/// The player's keys. `currentShortcuts` is a new map each time, so watching it redrew the player for every settings
/// change, such as each step of a volume swipe. `hotKeys`, which it is made from, compares by content.
Map<VideoHotKeys, KeyCombination> videoShortcuts(WidgetRef ref) {
  ref.watch(videoPlayerSettingsProvider.select((value) => value.hotKeys));
  return ref.read(videoPlayerSettingsProvider).currentShortcuts;
}
