import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/util/related_titles.dart';

TitleEntry entry(String id, String name, {String? collection, int? year}) =>
    (id: id, name: name, collection: collection, premiere: year == null ? null : DateTime(year));

void main() {
  test('sequels share a stem', () {
    for (final title in ['Dune', 'Dune: Part Two', 'Dune Part Two', 'Dune - Part Two', 'Dune 2', 'Dune: Prophecy']) {
      expect(titleStem(title), 'dune', reason: title);
    }
    expect(titleStem('1917'), '1917');
    expect(titleStem('Rocky IV'), 'rocky');
    expect(titleStem('Before Sunset'), 'before sunset');
  });

  test('a series is found by name or by its collection, oldest first', () {
    final library = [
      entry('d2', 'Dune: Part Two', year: 2024),
      entry('s', 'Before Sunset', collection: '9', year: 2004),
      entry('r', 'Before Sunrise', collection: '9', year: 1995),
      entry('m', 'Before Midnight', collection: '9', year: 2013),
      entry('d1', 'Dune', year: 2021),
      entry('x', 'Dunkirk', year: 2017),
    ];
    expect(sameSeriesIds('d1', library), ['d2']);
    expect(sameSeriesIds('d2', library), ['d1']);
    expect(sameSeriesIds('s', library), ['r', 'm']);
    expect(sameSeriesIds('x', library), isEmpty);
    expect(sameSeriesIds('gone', library), isEmpty);
  });
}
