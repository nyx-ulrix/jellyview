import 'dart:async';

import 'package:flutter/material.dart';

import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/util/refresh_state.dart';
import 'package:fladder/widgets/shared/adaptive_range_input.dart';

String yearLabel(BuildContext context, (int? minYear, int? maxYear) yearRange) {
  final minYear = yearRange.$1;
  final maxYear = yearRange.$2;

  if (minYear == null && maxYear == null) return context.localized.year(1);
  if (minYear != null && maxYear != null) return '${context.localized.year(1)}: $minYear-$maxYear';
  if (minYear != null) return '${context.localized.year(1)}: $minYear+';
  return '${context.localized.year(1)}: <=$maxYear';
}

Future<void> openYearDialog(
  BuildContext context,
  Function(int? first, int? last) onYearRangeSelected,
  (int? minYear, int? maxYear) yearRange, {
  (int? minYear, int? maxYear)? fullYearRange,
}) async {
  final currentYear = DateTime.now().year;
  final sliderMin = fullYearRange?.$1 ?? currentYear - 100;
  final sliderMax = fullYearRange?.$2 ?? currentYear + 10;

  return _showRangeDialog(
    context: context,
    title: context.localized.year(1),
    min: sliderMin.toDouble(),
    max: sliderMax.toDouble(),
    initialStart: yearRange.$1?.toDouble(),
    initialEnd: yearRange.$2?.toDouble(),
    divisions: 110,
    wholeNumbers: true,
    allowEmpty: true,
    labelsBuilder: (start, end) => RangeLabels(
      (start ?? sliderMin).toStringAsFixed(0),
      (end ?? sliderMax).toStringAsFixed(0),
    ),
    summaryBuilder: (start, end) => [
      start?.toStringAsFixed(0) ?? context.localized.none,
      end?.toStringAsFixed(0) ?? context.localized.none,
    ].join(' - '),
    onClear: () async {
      onYearRangeSelected(null, null);
      await context.refreshData();
    },
    onSave: (start, end) async {
      onYearRangeSelected(
        start?.round(),
        end?.round(),
      );
      await context.refreshData();
    },
  );
}

Future<void> _showRangeDialog({
  required BuildContext context,
  required String title,
  required double min,
  required double max,
  required double? initialStart,
  required double? initialEnd,
  required bool wholeNumbers,
  bool allowEmpty = false,
  int? divisions,
  RangeLabels Function(double? start, double? end)? labelsBuilder,
  String Function(double? start, double? end)? summaryBuilder,
  required Future<void> Function(double? start, double? end) onSave,
  Future<void> Function()? onClear,
}) {
  double? currentStart = initialStart;
  double? currentEnd = initialEnd;

  String defaultSummary(double? start, double? end) {
    if (wholeNumbers) {
      return '${(start ?? min).round()} - ${(end ?? max).round()}';
    }
    return '${(start ?? min).toStringAsFixed(1)} - ${(end ?? max).toStringAsFixed(1)}';
  }

  RangeLabels? buildLabels() {
    if (labelsBuilder == null) return null;
    return labelsBuilder(currentStart, currentEnd);
  }

  void handleRangeChange(double? start, double? end) {
    double? newStart = start;
    double? newEnd = end;

    if (newStart == null && allowEmpty) {
      currentStart = null;
    } else if (newStart != null) {
      newStart = newStart.clamp(min, max).toDouble();
      if (currentEnd != null && newStart > currentEnd!) {
        newStart = currentEnd;
      }
      currentStart = newStart;
    }

    if (newEnd == null && allowEmpty) {
      currentEnd = null;
    } else if (newEnd != null) {
      newEnd = newEnd.clamp(min, max).toDouble();
      if (newStart != null && newStart > newEnd) {
        newEnd = newStart;
      }
      currentEnd = newEnd;
    }
  }

  return showDialog(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: Text(title),
            content: SizedBox(
              width: MediaQuery.of(context).size.width * 0.65,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  Text((summaryBuilder ?? defaultSummary)(currentStart, currentEnd)),
                  AdaptiveRangeInput(
                    min: min,
                    max: max,
                    start: currentStart,
                    end: currentEnd,
                    divisions: divisions,
                    labels: buildLabels(),
                    wholeNumbers: wholeNumbers,
                    allowEmpty: allowEmpty,
                    onChanged: (start, end) {
                      setState(() {
                        handleRangeChange(start, end);
                      });
                    },
                  ),
                ],
              ),
            ),
            actions: [
              if (onClear != null)
                TextButton(
                  onPressed: () {
                    Navigator.pop(dialogContext);
                    unawaited(onClear());
                  },
                  child: Text(context.localized.clear),
                ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(context.localized.cancel),
              ),
              TextButton(
                onPressed: () {
                  Navigator.pop(dialogContext);
                  unawaited(onSave(currentStart, currentEnd));
                },
                child: Text(context.localized.save),
              ),
            ],
          );
        },
      );
    },
  );
}
