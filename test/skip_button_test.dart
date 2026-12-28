import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/models/items/media_segments_model.dart';
import 'package:fladder/screens/video_player/components/video_player_controls_extras.dart';
import 'package:fladder/theme.dart';

void main() {
  testWidgets('the skip button starts hollow and fills up while it counts down', (tester) async {
    var pressed = 0;
    Future<void> show({required bool counting}) => tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.fidelity),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Center(
                child: SkipSegmentButton(
                  segment:
                      MediaSegment(type: MediaSegmentType.intro, start: Duration.zero, end: const Duration(minutes: 1)),
                  skipType: SegmentSkip.askToSkip,
                  visibility: SegmentVisibility.visible,
                  pressedSkip: () => pressed++,
                  counting: counting,
                ),
              ),
            ),
          ),
        );
    final fill = find.descendant(of: find.byType(SkipSegmentButton), matching: find.byType(ClipRect));
    // The filled part is the last of the two.
    double filled() => tester.widgetList<ClipRect>(fill).last.clipper!.getClip(const Size(100, 10)).width;

    await show(counting: true);
    expect(filled(), 0);
    await tester.pump(const Duration(milliseconds: 2500));
    expect(filled(), closeTo(50, 1));
    await tester.pump(const Duration(milliseconds: 2500));
    expect(filled(), 100);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    // Kept by a tap elsewhere: hollow again, and still a button.
    await show(counting: false);
    await tester.pumpAndSettle();
    expect(filled(), 0);
    await tester.tap(find.byType(OutlinedButton));
    expect(pressed, 1);
  });
}
