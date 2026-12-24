import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/screens/deluge/get_text.dart';
import 'package:fladder/screens/deluge/get_widgets.dart';

/// The dashboard's Added page: the latest additions and what takes up the drive.
class GetAddedScreen extends ConsumerStatefulWidget {
  const GetAddedScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GetAddedScreen()));

  @override
  ConsumerState<GetAddedScreen> createState() => _GetAddedScreenState();
}

class _GetAddedScreenState extends ConsumerState<GetAddedScreen> {
  List<Json>? recent;
  List<Json>? shows;
  List<Json>? movies;
  Json? library;
  String? recentError;
  String? driveError;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() => Future.wait([loadRecent(), loadDrive()]);

  Future<void> loadRecent() async {
    try {
      recent = await ref.read(delugeApiProvider).recent(20);
      recentError = null;
    } catch (e) {
      recentError = errorText(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> loadDrive() async {
    final api = ref.read(delugeApiProvider);
    try {
      final (s, m, l) = await (api.shows(), api.movies(), api.library()).wait;
      shows = s;
      movies = m;
      library = Json.from(l as Map);
      driveError = null;
    } catch (_) {
      driveError = "Couldn't reach Radarr or Sonarr.";
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => GetPage(
        title: 'Added recently',
        onRefresh: load,
        children: [
          const DriveAlert(),
          GetColumns(
            main: [
              if (recentError != null)
                GetFailed("Couldn't load recent additions: $recentError", onRetry: loadRecent)
              else if (recent == null)
                const LinearProgressIndicator()
              else if (recent!.isEmpty)
                const GetEmpty('Finished downloads appear here.'),
              for (final x in recent ?? const <Json>[]) recentRow(context, x),
            ],
            side: drive(),
          ),
        ],
      );

  List<Widget> drive() {
    final free = library?['free'], total = library?['total'];
    final parts = [
      ('TV shows', shows?.where((x) => x['anime'] != true)),
      ('Anime', shows?.where((x) => x['anime'] == true)),
      ('Movies', movies),
    ].map((p) => (p.$1, p.$2?.length ?? 0, p.$2?.fold<num>(0, (n, x) => n + (x['size'] as num? ?? 0)) ?? 0)).toList();
    final biggest = parts.fold<num>(1, (n, p) => p.$3 > n ? p.$3 : n);
    return [
      GetHeading('On the drive', note: free is num && total is num ? '${gb(free)} free of ${gb(total)}' : null),
      if (driveError != null)
        GetFailed(driveError!, onRetry: loadDrive)
      else if (library == null)
        const LinearProgressIndicator()
      else ...[
        for (final (label, count, size) in parts)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              spacing: 6,
              children: [
                Row(children: [Expanded(child: Text(label)), Text('${gb(size)} · $count', style: mutedStyle(context))]),
                LinearProgressIndicator(
                  value: size / biggest,
                  minHeight: 4,
                  borderRadius: BorderRadius.circular(2),
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                ),
              ],
            ),
          ),
        Text('Everything here is on the external drive. Downloads in progress sit on the laptop until they finish.',
            style: mutedStyle(context)),
      ],
      const SizedBox(height: 12),
      const RemountButton(),
    ];
  }
}
