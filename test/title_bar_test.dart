import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/screens/shared/default_title_bar.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:fladder/util/poster_defaults.dart';

void main() {
  for (final state in ['maximized', 'fullscreen', 'window']) {
    testWidgets('middle window button from $state', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      var maximized = state == 'maximized', fullScreen = state == 'fullscreen';
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('window_manager'),
          (call) async {
        switch (call.method) {
          case 'isMaximized':
            return maximized;
          case 'isFullScreen':
            return fullScreen;
          case 'isMinimized':
            return false;
          case 'setFullScreen':
            fullScreen = (call.arguments as Map)['isFullScreen'] as bool;
          case 'maximize':
            maximized = true;
          case 'unmaximize':
            maximized = false;
        }
        return null;
      });
      await tester.pumpWidget(const ProviderScope(
        child: AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: ViewSize.desktop,
            layoutMode: LayoutMode.dual,
            inputDevice: InputDevice.pointer,
            platform: TargetPlatform.windows,
            isDesktop: true,
            posterDefaults: PosterDefaults(size: 1, ratio: 1),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: DefaultTitleBar()),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
      final small = state == 'window';
      expect(find.byIcon(Icons.filter_none_rounded), small ? findsNothing : findsOneWidget);
      await tester.tap(find.byIcon(small ? Icons.crop_square_rounded : Icons.filter_none_rounded));
      await tester.pump(const Duration(milliseconds: 500));
      expect(fullScreen, isFalse);
      expect(maximized, small);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
