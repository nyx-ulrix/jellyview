import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fladder/util/focus_provider.dart';

double scaleOf(WidgetTester t) => t
    .widget<ScaleTransition>(find.descendant(of: find.byType(FocusButton), matching: find.byType(ScaleTransition)))
    .scale
    .value;
BoxBorder? border(WidgetTester t) => ((t
        .widget<AnimatedContainer>(
            find.descendant(of: find.byType(FocusButton), matching: find.byType(AnimatedContainer)))
        .foregroundDecoration) as BoxDecoration)
    .border;
void main() {
  testWidgets('hover zooms slowly without an outline; the keyboard still gets one', (t) async {
    final node = FocusNode();
    await t.pumpWidget(ProviderScope(
        child: MaterialApp(
            home: Center(
                child: FocusButton(
                    zoom: true, focusNode: node, onTap: () {}, child: const SizedBox(width: 100, height: 100))))));
    final m = await t.createGesture(kind: PointerDeviceKind.mouse);
    await m.addPointer(location: Offset.zero);
    await m.moveTo(t.getCenter(find.byType(FocusButton)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    expect(scaleOf(t), closeTo(1.02, 0.002));
    await t.pumpAndSettle();
    expect(scaleOf(t), 1.04);
    expect((border(t) as Border).top.color.a, 0);
    node.requestFocus();
    await t.pumpAndSettle();
    expect((border(t) as Border).top.color.a, 1);
    await m.moveTo(Offset.zero);
    node.unfocus();
    await t.pumpAndSettle();
    expect(scaleOf(t), 1);
  });
}
