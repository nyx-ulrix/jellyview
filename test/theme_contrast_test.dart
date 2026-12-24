import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/models/settings/client_settings_model.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/custom_color_themes.dart';

double contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

void main() {
  for (final brightness in Brightness.values) {
    test('neon scheme is readable in ${brightness.name}', () {
      final s = FladderTheme.theme(FladderTheme.defaultScheme(brightness), DynamicSchemeVariant.fidelity).colorScheme;
      final backgrounds = {
        if (brightness == Brightness.dark) 'black': Colors.black, // the "pure black" setting, on by default
        'surface': s.surface,
        'containerLow': s.surfaceContainerLow,
        'container': s.surfaceContainer,
        'containerHigh': s.surfaceContainerHigh,
        'containerHighest': s.surfaceContainerHighest,
      };
      void check(String name, Color fg, Color bg, double min) {
        final ratio = contrast(fg, bg);
        printOnFailure('${brightness.name} $name ${ratio.toStringAsFixed(2)}');
        expect(ratio, greaterThanOrEqualTo(min), reason: '$name is ${ratio.toStringAsFixed(2)}, needs $min');
      }

      for (final MapEntry(key: name, value: bg) in backgrounds.entries) {
        check('text on $name', s.onSurface, bg, 7);
        check('muted text on $name', s.onSurfaceVariant, bg, 4.5);
        check('pink text on $name', s.primary, bg, 4.5);
        check('green text on $name', s.secondary, bg, 4.5);
        check('error text on $name', s.error, bg, 4.5);
        check('outline on $name', s.outline, bg, 3);
      }
      check('pink button', s.onPrimary, s.primary, 4.5);
      check('green fill', s.onSecondary, s.secondary, 4.5);
      check('tertiary fill', s.onTertiary, s.tertiary, 4.5);
      check('error fill', s.onError, s.error, 4.5);
      check('neutral button', s.onPrimaryContainer, s.primaryContainer, 4.5);
      check('tonal button', s.onSecondaryContainer, s.secondaryContainer, 4.5);
      check('tertiary chip', s.onTertiaryContainer, s.tertiaryContainer, 4.5);
      check('error box', s.onErrorContainer, s.errorContainer, 4.5);

      // Errors stay apart from the pink accent by hue, not just by shade.
      final hues = [s.primary, s.error].map((c) => HSVColor.fromColor(c).hue).toList();
      final gap = (hues[0] - hues[1]).abs();
      expect(gap > 180 ? 360 - gap : gap, greaterThan(35));
    });
  }

  test('installs on the old red default move to neon, other picks stay', () {
    final settings = ClientSettingsModel.defaultModel();
    Map<String, dynamic> stored() => jsonDecode(jsonEncode(settings)) as Map<String, dynamic>;
    ColorThemes? load(String? saved) => ClientSettingsModel.fromJson(stored()..['themeColor'] = saved).themeColor;
    expect(load('netflix'), ColorThemes.neon);
    expect(load('purple'), ColorThemes.purple);
    expect(load(null), isNull); // "Dynamic"
    expect(settings.themeColor, ColorThemes.neon);
    expect(ClientSettingsModel.fromJson(stored()).themeColor, ColorThemes.neon);
  });
}
