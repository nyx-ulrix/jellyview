import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/util/refresh_state.dart';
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

  testWidgets('a refresh that failed does not count as fresh', (tester) async {
    var loads = 0;
    Future<void> open() async {
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          home: PullToRefresh(
            key: UniqueKey(),
            loadedTab: 'failing tab',
            onRefresh: () async {
              if (++loads == 1) throw Exception('server away');
            },
            child: (context) => ListView(),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    await open();
    expect(loads, 1);
    await open();
    expect(loads, 2, reason: 'tried again');
    await open();
    expect(loads, 2, reason: 'that one worked');
  });

  testWidgets('something changed while the page still loads: it loads once more', (tester) async {
    var liked = false, shown = false, loads = 0;
    late BuildContext page;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: PullToRefresh(
          onRefresh: () async {
            loads++;
            final answer = liked;
            await Future.delayed(const Duration(seconds: 1));
            shown = answer;
          },
          child: (context) => ListView(children: [
            Builder(builder: (context) {
              page = context;
              return const Text('heart');
            }),
          ]),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    liked = true;
    page.refreshData();
    await tester.pumpAndSettle();
    expect(shown, isTrue);
    expect(loads, 2);
    page.refreshData();
    await tester.pump(const Duration(milliseconds: 300)); // it waits a moment before asking
    await tester.pumpAndSettle();
    expect(loads, 3, reason: 'only once when nothing was loading');
  });
}
