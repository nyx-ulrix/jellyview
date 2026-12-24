import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/screens/deluge/get_widgets.dart';
import 'package:fladder/screens/settings/customize_page.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';

void main() {
  for (final (title, page) in [
    ('Added recently', GetPage(title: 'Added recently', onRefresh: () async {}, children: const [Text('row')])),
    ('Customize', const CustomizePage()),
  ]) {
    testWidgets('$title starts beside the side bar, not under it', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: AdaptiveLayout(
          data: const AdaptiveLayoutModel(
            viewSize: ViewSize.desktop,
            layoutMode: LayoutMode.dual,
            inputDevice: InputDevice.pointer,
            platform: TargetPlatform.windows,
            isDesktop: true,
            posterDefaults: PosterDefaults(size: 200, ratio: 0.67),
            controller: {},
            sideBarWidth: 80,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: page,
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      for (final text in find.byType(Text).evaluate()) {
        expect(tester.getTopLeft(find.byWidget(text.widget).first).dx, greaterThanOrEqualTo(80));
      }
    });
  }
}
