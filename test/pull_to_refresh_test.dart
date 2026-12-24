import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/widgets/shared/pull_to_refresh.dart';

void main() {
  testWidgets('a main tab opened again right away keeps what it has; an empty one loads', (tester) async {
    var loads = 0;
    Future<void> open(Object? loadedTab) async {
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          home: PullToRefresh(
            key: UniqueKey(),
            loadedTab: loadedTab,
            onRefresh: () async => loads++,
            child: (context) => ListView(),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    await open('tab');
    expect(loads, 1, reason: 'first time');
    await open('tab');
    expect(loads, 1, reason: 'still fresh');
    await open(null);
    expect(loads, 2, reason: 'nothing to show yet');
  });
}
