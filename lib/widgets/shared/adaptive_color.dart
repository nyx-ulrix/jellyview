import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/themes_data.dart';

class AdaptiveColor extends ConsumerStatefulWidget {
  final Widget Function(ThemeData dark, ThemeData light) child;
  const AdaptiveColor({required this.child, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => AdaptiveColorState();
}

class AdaptiveColorState extends ConsumerState<AdaptiveColor> with WidgetsBindingObserver {
  ColorScheme? _light;
  ColorScheme? _dark;
  Color? _accent;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fetchColors();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _fetchColors();
    }
  }

  /// The system's colours only show without a theme of the app's own: with one they are just kept for later, because a
  /// rebuild here makes a new theme and restyles every widget in the app.
  void _keep(VoidCallback change) {
    ref.read(clientSettingsProvider).themeColor == null ? setState(change) : change();
  }

  Future<void> _fetchColors() async {
    try {
      final corePalette = await DynamicColorPlugin.getCorePalette();
      if (corePalette != null) {
        final light = corePalette.toColorScheme(brightness: Brightness.light);
        final dark = corePalette.toColorScheme(brightness: Brightness.dark);
        if (light == _light && dark == _dark) return;
        if (mounted) {
          _keep(() {
            _light = light;
            _dark = dark;
          });
        }
        return;
      }
    } on PlatformException {
      if (kDebugMode) debugPrint('dynamic_color: Failed to obtain core palette.');
    }

    try {
      final accentColor = await DynamicColorPlugin.getAccentColor();
      if (accentColor != null && accentColor == _accent) return;
      if (accentColor != null && mounted) {
        _keep(() {
          _accent = accentColor;
          _light = _dark = null;
        });
        return;
      }
    } on PlatformException {
      if (kDebugMode) debugPrint('dynamic_color: Failed to obtain accent color.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLinux = defaultTargetPlatform == TargetPlatform.linux;
    final themeColor = ref.watch(clientSettingsProvider.select((value) => value.themeColor));
    final schemeVariant = ref.watch(clientSettingsProvider.select((value) => value.schemeVariant));

    final accent = _accent;
    if (themeColor == null && accent != null) {
      _light ??= ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.light);
      _dark ??= ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark);
    }

    final baseLightTheme = themeColor == null
        ? FladderTheme.theme(_light ?? FladderTheme.defaultScheme(Brightness.light), schemeVariant)
        : FladderTheme.theme(themeColor.schemeLight, schemeVariant);

    final baseDarkTheme = themeColor == null
        ? FladderTheme.theme(_dark ?? FladderTheme.defaultScheme(Brightness.dark), schemeVariant)
        : FladderTheme.theme(themeColor.schemeDark, schemeVariant);

    // Apply fonts
    final lightTheme = isLinux
        ? baseLightTheme
        : FladderTheme.applyChineseFontToTheme(lightTheme: baseLightTheme, darkTheme: baseDarkTheme);

    final darkTheme = isLinux ? baseDarkTheme : FladderTheme.applyChineseFontToDarkTheme(darkTheme: baseDarkTheme);

    return ThemesData(
      light: lightTheme,
      dark: darkTheme,
      child: widget.child(darkTheme, lightTheme),
    );
  }
}
