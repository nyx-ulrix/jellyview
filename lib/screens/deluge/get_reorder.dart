import 'dart:async';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A column whose rows are reordered by dragging their grip: the row lifts and follows the pointer while the others
/// slide aside to show where it lands. Up/Down on the focused grip does the same from the keyboard, Esc puts it back.
///
/// Not Flutter's ReorderableListView: that one can't sit in a page that already scrolls without losing edge
/// scrolling, and it always animates, even with reduced motion on.
class ReorderColumn<T> extends StatefulWidget {
  final List<T> items;
  final String Function(T item) keyOf;
  final String Function(T item) labelOf;
  final Widget Function(BuildContext context, T item, Widget grip) itemBuilder;
  final ValueChanged<List<T>> onReorder;

  /// Off for TV remotes, where Up/Down has to keep moving the focus.
  final bool keyboard;

  const ReorderColumn({
    required this.items,
    required this.keyOf,
    required this.labelOf,
    required this.itemBuilder,
    required this.onReorder,
    this.keyboard = true,
    super.key,
  });

  @override
  State<ReorderColumn<T>> createState() => _ReorderColumnState<T>();
}

class _ReorderColumnState<T> extends State<ReorderColumn<T>> {
  final rowKeys = <String, GlobalKey>{};
  late List<T> items = widget.items;

  // The drag in progress. [items] stays as it was until the row lands, whatever arrives from the server meanwhile.
  int? from;
  int to = 0;
  double dy = 0;
  bool landing = false;
  List<double> heights = const [];
  List<double> tops = const [];
  Offset start = Offset.zero;
  Offset pointer = Offset.zero;
  double startScroll = 0;
  ScrollableState? scrollable;
  EdgeDraggingAutoScroller? scroller;
  Timer? landTimer;

  Duration get slide => MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150);

  @override
  void didUpdateWidget(ReorderColumn<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (from != null) return;
    items = widget.items;
    final live = items.map(widget.keyOf).toSet();
    rowKeys.removeWhere((key, _) => !live.contains(key));
  }

  @override
  void dispose() {
    landTimer?.cancel();
    scroller?.stopAutoScroll();
    super.dispose();
  }

  void lift(int index, Offset position) {
    if (from != null) return;
    heights = [for (final x in items) rowKeys[widget.keyOf(x)]!.currentContext!.size!.height];
    var top = 0.0;
    tops = [for (final h in heights) (top += h) - h];
    start = pointer = position;
    scrollable = Scrollable.maybeOf(context);
    startScroll = scrollable?.position.pixels ?? 0;
    scroller = scrollable == null
        ? null
        : EdgeDraggingAutoScroller(scrollable!, velocityScalar: 20, onScrollViewScrolled: follow);
    setState(() {
      from = to = index;
      dy = 0;
      landing = false;
    });
  }

  void follow() {
    final i = from;
    if (i == null || landing || !mounted) return;
    final scrolled = (scrollable?.position.pixels ?? 0) - startScroll;
    final end = tops.last + heights.last - heights[i];
    final moved = (pointer.dy - start.dy + scrolled).clamp(-tops[i], end - tops[i]).toDouble();
    final top = tops[i] + moved, bottom = top + heights[i];
    double middle(int j) => tops[j] + heights[j] / 2;
    var target = i;
    while (target > 0 && top < middle(target - 1)) {
      target--;
    }
    if (target == i) {
      while (target < items.length - 1 && bottom > middle(target + 1)) {
        target++;
      }
    }
    setState(() {
      dy = moved;
      to = target;
    });
    scroller?.startAutoScrollIfNecessary(Rect.fromCenter(center: pointer, width: 1, height: 96));
  }

  void land({bool cancel = false}) {
    final i = from;
    if (i == null || landing) return;
    scroller?.stopAutoScroll();
    setState(() {
      landing = true;
      if (cancel) to = i;
      dy = to > i ? tops[to] + heights[to] - heights[i] - tops[i] : tops[to] - tops[i];
    });
    landTimer = Timer(slide, () {
      final moved = to != i;
      setState(() {
        if (moved) items = _moved(i, to);
        from = null;
        landing = false;
      });
      if (moved) widget.onReorder(items);
    });
  }

  List<T> _moved(int index, int target) {
    final list = [...items];
    list.insert(target, list.removeAt(index));
    return list;
  }

  /// Returns false at either end, so the key can still move the focus out of the list.
  bool step(int index, int by) {
    final target = index + by;
    if (from != null) return true;
    if (target < 0 || target >= items.length) return false;
    final key = widget.keyOf(items[index]);
    setState(() => items = _moved(index, target));
    widget.onReorder(items);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = rowKeys[key]?.currentContext;
      if (row != null && row.mounted) Scrollable.ensureVisible(row, alignment: 0.5, duration: slide);
    });
    return true;
  }

  double offsetOf(int j) {
    final i = from;
    if (i == null) return 0;
    if (j > i && j <= to) return -heights[i];
    if (j < i && j >= to) return heights[i];
    return 0;
  }

  Widget row(int i) => KeyedSubtree(
        key: rowKeys.putIfAbsent(widget.keyOf(items[i]), GlobalKey.new),
        child: widget.itemBuilder(
          context,
          items[i],
          _Grip(
            label: widget.labelOf(items[i]),
            keyboard: widget.keyboard,
            onStart: (position) => lift(i, position),
            onMove: (position) {
              pointer = position;
              follow();
            },
            onEnd: land,
            onCancel: () {
              if (from == null) return false;
              land(cancel: true);
              return true;
            },
            onStep: (by) => step(i, by),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final lifted = from;
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var j = 0; j < items.length; j++)
              if (j == lifted)
                SizedBox(key: ValueKey(widget.keyOf(items[j])), height: heights[j])
              else
                AnimatedContainer(
                  key: ValueKey(widget.keyOf(items[j])),
                  duration: lifted == null ? Duration.zero : slide,
                  curve: Curves.easeOut,
                  transform: Matrix4.translationValues(0, offsetOf(j), 0),
                  child: row(j),
                ),
          ],
        ),
        // The row itself moves up here (its key carries its state along), so it paints over the others.
        if (lifted != null)
          AnimatedPositioned(
            duration: landing ? slide : Duration.zero,
            curve: Curves.easeOut,
            left: 0,
            right: 0,
            top: tops[lifted] + dy,
            child: Material(
              elevation: 8,
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
              child: row(lifted),
            ),
          ),
      ],
    );
  }
}

class _Grip extends StatelessWidget {
  final String label;
  final bool keyboard;
  final ValueChanged<Offset> onStart;
  final ValueChanged<Offset> onMove;
  final VoidCallback onEnd;
  final bool Function() onCancel;
  final bool Function(int by) onStep;
  const _Grip({
    required this.label,
    required this.keyboard,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.onCancel,
    required this.onStep,
  });

  KeyEventResult onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final handled = switch (event.logicalKey) {
      LogicalKeyboardKey.escape => onCancel(),
      LogicalKeyboardKey.arrowUp => onStep(-1),
      LogicalKeyboardKey.arrowDown => onStep(1),
      _ => false,
    };
    return handled ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: keyboard,
      onKeyEvent: onKey,
      child: Builder(builder: (context) {
        final colors = Theme.of(context).colorScheme;
        final focus = Focus.of(context);
        return Semantics(
          label: 'Reorder $label',
          hint: 'Drag, or press Up or Down',
          child: MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onTap: focus.requestFocus,
              onVerticalDragStart: (d) {
                focus.requestFocus(); // so Esc reaches the row being dragged
                onStart(d.globalPosition);
              },
              onVerticalDragUpdate: (d) => onMove(d.globalPosition),
              onVerticalDragEnd: (_) => onEnd(),
              child: Container(
                width: 40,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(width: 3, color: focus.hasFocus ? colors.onPrimaryContainer : Colors.transparent),
                ),
                child: Icon(Icons.drag_indicator_rounded, color: colors.onSurfaceVariant),
              ),
            ),
          ),
        );
      }),
    );
  }
}
