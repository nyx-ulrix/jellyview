/// A title without what tells its sequels apart: "Dune: Part Two" and "Dune" both give "dune".
String titleStem(String title) {
  final base = title.toLowerCase().split(RegExp(r':| [-–—] ')).first.trim();
  final stem = base
      .replaceFirst(
        RegExp(r'\s+(?:(?:part|chapter|volume|vol\.?)\s+)?'
            r'(?:\d+|ii|iii|iv|v|vi|vii|viii|ix|one|two|three|four|five|six|seven|eight|nine|ten)$'),
        '',
      )
      .trim();
  return stem;
}

typedef TitleEntry = ({String id, String name, String? collection, DateTime? premiere});

/// Ids of the other titles in the same film series as [id], oldest first.
List<String> sameSeriesIds(String id, List<TitleEntry> library) {
  final item = library.where((e) => e.id == id).firstOrNull;
  if (item == null) return const [];
  final stem = titleStem(item.name);
  final matches = library
      .where((e) =>
          e.id != id &&
          ((item.collection != null && e.collection == item.collection) ||
              // A stem is always the start of its title: that rules out nearly all of them before the slow pattern.
              (stem.isNotEmpty && e.name.toLowerCase().trimLeft().startsWith(stem) && titleStem(e.name) == stem)))
      .toList()
    ..sort((a, b) => (a.premiere ?? DateTime(0)).compareTo(b.premiere ?? DateTime(0)));
  return matches.map((e) => e.id).toList();
}
