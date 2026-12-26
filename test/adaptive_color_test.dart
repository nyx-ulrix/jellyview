import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/widgets/shared/adaptive_color.dart';

void main() {
  testWidgets('the system colour rebuilds the app only when no own theme is chosen', (tester) async {
    const channel = MethodChannel('io.material.plugins/dynamic_color');
    var accent = 0xFF336699;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'getAccentColor' ? accent : null,
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var builds = 0;
    late ThemeData dark;
    await tester.pumpWidget(ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: AdaptiveColor(child: (darkTheme, _) {
        builds++;
        dark = darkTheme;
        return const SizedBox();
      }),
    ));
    await tester.pumpAndSettle();
    expect(builds, 1);
    final own = dark.colorScheme.primary;

    final settings = ProviderScope.containerOf(tester.element(find.byType(AdaptiveColor)));
    settings.read(clientSettingsProvider.notifier).setThemeColor(null);
    await tester.pumpAndSettle();
    final first = dark.colorScheme.primary;
    expect(first, isNot(own));

    accent = 0xFFCC2200;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(dark.colorScheme.primary, isNot(first));
    await tester.pump(const Duration(seconds: 5)); // the settings are saved a moment later
  });
}
