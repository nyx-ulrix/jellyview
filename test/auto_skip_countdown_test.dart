import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/util/auto_skip_countdown.dart';

void main() {
  late AutoSkipCountdown countdown;
  late int skips;
  void update(String? segment, {bool eligible = true}) =>
      countdown.update(segment, eligible: eligible, onSkip: () => skips++);

  setUp(() {
    countdown = AutoSkipCountdown();
    skips = 0;
  });

  testWidgets('skips once after 5 seconds, however often playback updates', (tester) async {
    for (var second = 0; second < 5; second++) {
      update('ep1/intro');
      expect(skips, 0);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(skips, 1);
    update('ep1/intro');
    await tester.pump(const Duration(seconds: 10));
    expect(skips, 1);
  });

  testWidgets('input keeps this segment, but not the same one in the next episode', (tester) async {
    update('ep1/intro');
    await tester.pump(const Duration(seconds: 4));
    countdown.decline();
    update('ep1/intro');
    await tester.pump(const Duration(seconds: 10));
    expect(skips, 0);

    update('ep2/intro');
    await tester.pump(const Duration(seconds: 5));
    expect(skips, 1);
  });

  testWidgets('input before the segment starts does not decline it', (tester) async {
    countdown.decline();
    update('ep1/intro');
    await tester.pump(const Duration(seconds: 5));
    expect(skips, 1);
  });

  testWidgets('pausing, leaving the segment or another skip setting stops the countdown', (tester) async {
    update('ep1/intro');
    await tester.pump(const Duration(seconds: 4));
    update('ep1/intro', eligible: false);
    await tester.pump(const Duration(seconds: 10));
    update('ep1/intro');
    await tester.pump(const Duration(seconds: 4));
    update(null);
    await tester.pump(const Duration(seconds: 10));
    expect(skips, 0);
  });
}
