import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/jellyfin_websocket_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/util/app_log.dart';
import 'package:fladder/util/refresh_state.dart';

class PullToRefresh extends ConsumerStatefulWidget {
  final GlobalKey<RefreshIndicatorState>? refreshKey;
  final double? displacement;
  final bool refreshOnStart;

  /// Set on a main tab that already has something to show: opened again within a minute of its last refresh, it
  /// doesn't load everything again (live updates from the server keep it current).
  final Object? loadedTab;
  final bool autoFocus;
  final bool contextRefresh;
  final String? serverUpdateItemId;
  final Future<void> Function()? onRefresh;
  final Widget Function(BuildContext context) child;
  const PullToRefresh({
    required this.child,
    this.displacement,
    this.autoFocus = true,
    this.refreshOnStart = true,
    this.loadedTab,
    this.contextRefresh = true,
    this.serverUpdateItemId,
    required this.onRefresh,
    this.refreshKey,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _PullToRefreshState();
}

class _PullToRefreshState extends ConsumerState<PullToRefresh> {
  final GlobalKey<RefreshIndicatorState> _refreshIndicatorKey = GlobalKey<RefreshIndicatorState>();
  final FocusNode focusNode = FocusNode();
  static final _tabRefreshed = <Object, DateTime>{};
  Timer? _serverUpdateTimer;
  DateTime? _lastRefreshStart;
  bool _refreshing = false;
  bool _again = false;
  bool _changedWhileWatching = false;
  Future<void>? _firstLoad;

  GlobalKey<RefreshIndicatorState> get refreshKey {
    return (widget.refreshKey ?? _refreshIndicatorKey);
  }

  @override
  void initState() {
    super.initState();
    final last = _tabRefreshed[widget.loadedTab];
    final fresh = last != null && DateTime.now().difference(last) < const Duration(minutes: 1);
    if (widget.refreshOnStart && !fresh) {
      Future.microtask(() {
        final spinner = refreshKey.currentState;
        if (!mounted || spinner == null || widget.onRefresh == null) return;
        // The spinner takes a moment to slide in before it asks: start loading right away and hand it that.
        _firstLoad = _load();
        spinner.show();
      });
    }
  }

  Future<void> _load() async {
    _lastRefreshStart = DateTime.now();
    _refreshing = true;
    try {
      do {
        _again = false;
        await widget.onRefresh!();
      } while (_again && mounted);
      // A refresh that failed doesn't make the tab fresh: coming back tries again.
      if (mounted && !ref.read(offlineStateProvider)) {
        if (widget.loadedTab case final tab?) _tabRefreshed[tab] = DateTime.now();
      }
    } catch (error) {
      log('Refresh failed: $error');
    } finally {
      _refreshing = false;
    }
  }

  @override
  void dispose() {
    _serverUpdateTimer?.cancel();
    focusNode.dispose();
    super.dispose();
  }

  void _handleWebSocketEvent(JellyfinWebSocketEvent event) {
    final id = widget.serverUpdateItemId;
    if (id == null) return;
    final affected = switch (event) {
      JellyfinUserDataChanged() =>
        event.isForUser(ref.read(userProvider)?.id) && event.userDataByItemId.containsKey(id),
      JellyfinLibraryChanged() => event.affectedIds.contains(id),
      JellyfinWebSocketReconnected() => true,
    };
    if (!affected) return;
    _refreshSoon(const Duration(milliseconds: 750));
  }

  void _refreshSoon(Duration delay) {
    final eventTime = DateTime.now();
    _serverUpdateTimer?.cancel();
    _serverUpdateTimer = Timer(delay, () {
      if (ref.read(watchingVideoProvider)) {
        _changedWhileWatching = true;
        return;
      }
      final lastRefreshStart = _lastRefreshStart;
      final recentlyRefreshed =
          lastRefreshStart != null && eventTime.difference(lastRefreshStart) < const Duration(milliseconds: 1500);
      if (_refreshing || recentlyRefreshed) return;
      refreshKey.currentState?.show();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.serverUpdateItemId != null) {
      ref.listen(jellyfinWebSocketProvider, (previous, next) {
        next.whenData(_handleWebSocketEvent);
      });
      ref.listen(watchingVideoProvider, (_, watching) {
        if (watching || !_changedWhileWatching) return;
        _changedWhileWatching = false;
        _refreshSoon(const Duration(seconds: 2)); // Also longer than the gap between two episodes.
      });
    }
    return RefreshState(
      refreshKey: refreshKey,
      refreshAble: widget.contextRefresh,
      onAsked: () => _again = _refreshing,
      child: Focus(
        focusNode: focusNode,
        autofocus: true,
        skipTraversal: true,
        descendantsAreFocusable: true,
        descendantsAreTraversable: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent) {
            if (event.logicalKey == LogicalKeyboardKey.f5) {
              refreshKey.currentState?.show();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }
          return KeyEventResult.ignored;
        },
        child: widget.onRefresh != null
            ? RefreshIndicator(
                displacement: widget.displacement ?? 80 + MediaQuery.of(context).viewPadding.top,
                key: refreshKey,
                onRefresh: () {
                  final first = _firstLoad;
                  _firstLoad = null;
                  return first ?? _load();
                },
                color: Theme.of(context).colorScheme.onPrimaryContainer,
                backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                child: Builder(
                  builder: (context) => widget.child(context),
                ),
              )
            : widget.child(context),
      ),
    );
  }
}
