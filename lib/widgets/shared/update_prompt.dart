import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/providers/update_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/screens/settings/widgets/settings_update_information.dart';
import 'package:fladder/util/localization_helper.dart';

/// Asks to update once per sign-in or app start, as soon as a newer release is known.
class UpdatePrompt extends ConsumerStatefulWidget {
  final Widget child;

  const UpdatePrompt({required this.child, super.key});

  @override
  ConsumerState<UpdatePrompt> createState() => _UpdatePromptState();
}

class _UpdatePromptState extends ConsumerState<UpdatePrompt> {
  String? _askedFor;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      updateProvider.select((value) => value.latestRelease?.version),
      (_, __) => WidgetsBinding.instance.addPostFrameCallback((_) => _ask()),
      fireImmediately: true,
    );
    // Found while something was playing: ask once it stops.
    ref.listenManual(playBackModel.select((value) => value == null), (_, stopped) {
      if (stopped) _ask();
    });
  }

  void _ask() {
    if (!mounted) return;
    final version = ref.read(updateProvider).latestRelease?.version;
    if (version == null || version == _askedFor || ref.read(playBackModel) != null) return;
    _askedFor = version;
    showDialog(
      context: context,
      useRootNavigator: true,
      builder: (context) => AlertDialog(
        title: const Text('Update JellyView'),
        content: const SizedBox(
          width: 420,
          child: SingleChildScrollView(child: SettingsUpdateInformation(showAutoCheck: false)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.localized.close)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
