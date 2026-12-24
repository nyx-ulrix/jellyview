import 'package:flutter/material.dart';

/// Done once the server knows where the video that was just closed stopped: a page loaded before that shows old progress.
Future<void> stopReported = Future.value();

class RefreshState extends InheritedWidget {
  final GlobalKey<RefreshIndicatorState> refreshKey;
  final bool refreshAble;

  const RefreshState({
    super.key,
    required this.refreshKey,
    this.refreshAble = true,
    required super.child,
  });

  Future<void> refresh() async {
    if (refreshAble) return await refreshKey.currentState?.show();
    return;
  }

  static RefreshState? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<RefreshState>();
  }

  static RefreshState of(BuildContext context) {
    final RefreshState? result = maybeOf(context);
    return result!;
  }

  @override
  bool updateShouldNotify(RefreshState oldWidget) {
    return refreshKey != oldWidget.refreshKey;
  }
}

extension RefreshContextExtension on BuildContext {
  Future<void> refreshData() async {
    //Small delay to fix server not updating response based on successful query
    await Future.delayed(const Duration(milliseconds: 250));
    await stopReported.timeout(const Duration(seconds: 4), onTimeout: () {});
    if (mounted) {
      await RefreshState.maybeOf(this)?.refresh();
    }
  }
}
