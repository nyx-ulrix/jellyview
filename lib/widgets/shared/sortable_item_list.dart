import 'package:flutter/material.dart';

import 'package:fladder/screens/deluge/get_reorder.dart';

class SortableItemList<T> extends StatelessWidget {
  final T? selected;
  final List<T> items;
  final List<T>? included;
  final Function(T item) itemBuilder;

  /// What a screen reader calls a row's handle.
  final String Function(T item)? labelOf;
  final Function(List<T> items)? onReorder;
  final Function(List<T> items)? onIncludeChange;
  final double? maxHeight;
  const SortableItemList({
    this.selected,
    required this.items,
    this.included,
    required this.itemBuilder,
    this.labelOf,
    this.onReorder,
    this.onIncludeChange,
    this.maxHeight,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    Widget row(T item, [Widget? grip]) => ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              if (included != null)
                Checkbox(
                  value: included!.contains(item),
                  onChanged: (value) =>
                      onIncludeChange?.call([...included!.where((other) => other != item), if (value == true) item]),
                ),
              Expanded(child: itemBuilder(item)),
              if (grip != null) grip,
              const SizedBox(width: 16),
            ],
          ),
        );
    final list = onReorder != null && items.length > 1
        ? ReorderColumn<T>(
            items: items,
            keyOf: (item) => '${item.hashCode}',
            labelOf: labelOf ?? (item) => '$item',
            itemBuilder: (context, item, grip) => row(item, grip),
            onReorder: (reordered) => onReorder?.call(reordered),
          )
        : Column(children: items.map(row).toList());
    if (maxHeight == null) return list;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight!),
      child: SingleChildScrollView(child: list),
    );
  }
}
