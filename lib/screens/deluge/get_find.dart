import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/screens/deluge/get_text.dart';
import 'package:fladder/screens/deluge/get_widgets.dart';
import 'package:fladder/widgets/shared/app_icon.dart';

/// One search result with everything the dashboard's Find page offers: which seasons, anime or not (and so where it
/// goes), 4K, dub, and the watchlist for movies that aren't out.
class ResultRow extends StatefulWidget {
  final Json item;
  final DelugeApi api;

  /// Free bytes on the drive, when known.
  final num? free;
  final VoidCallback onDone;
  const ResultRow({required this.item, required this.api, required this.free, required this.onDone, super.key});

  @override
  State<ResultRow> createState() => _ResultRowState();
}

class _ResultRowState extends State<ResultRow> {
  String scope = 'all';
  final picked = {1};
  late bool anime = x['anime'] == true;
  bool uhd = false;
  late bool dub = x['dub'] == true;
  bool busy = false;
  String? problem;
  String? done;

  Json get x => widget.item;
  bool get isShow => x['kind'] == 'show';
  bool get have => x['have'] == true;
  bool get hasFiles => (x['files'] as num? ?? 0) > 0;
  int get seasons => (x['seasons'] as num? ?? 0).toInt();

  /// Not out yet: it goes on the watchlist instead of being searched for.
  bool get watch => x['upcoming'] == true && !have;

  /// A tracked show already has its seasons chosen; Get only looks for what is missing.
  bool get choosesScope => isShow && !(have && x['monitored'] == true);

  Future<void> get() async {
    final seasonsPicked = choosesScope && scope == 'pick' ? (picked.toList()..sort()) : null;
    if (seasonsPicked?.isEmpty ?? false) return setState(() => problem = 'Choose at least one season.');
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      if (!watch && !await confirm(seasonsPicked)) return;
      final res = await widget.api.request(x['kind'], x['id'],
          anime: anime,
          scope: choosesScope ? scope : null,
          uhd: uhd,
          dub: anime && dub,
          watch: watch,
          seasons: seasonsPicked);
      final searching = !(choosesScope && scope == 'future');
      done = watch
          ? 'On your watchlist'
          : '${res['again'] == true ? 'Turned on' : 'Added'}${searching ? ' · searching' : ''}';
      widget.onDone();
    } catch (e) {
      problem = errorText(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> confirm(List<int>? seasonsPicked) async {
    Json? estimate;
    try {
      estimate = await widget.api
          .estimate(x['kind'], x['id'], choosesScope ? scope : 'all', uhd, dub: anime && dub, seasons: seasonsPicked);
    } catch (_) {/* no estimate: ask without a size */}
    if (!mounted) return false;
    final size = sizeNotice(estimate, !isShow, widget.free);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Get ${x['title']}?'),
        content: Text([
          [
            if (choosesScope) seasonsPicked == null ? scopes[scope] : 'Seasons ${seasonsPicked.join(', ')}',
            uhd ? '4K' : '1080p',
            if (anime) dub ? 'English dub' : 'Subtitles only',
          ].join(' · '),
          if (size != null) '${size.title}\n${size.detail}',
        ].join('\n\n')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
              onPressed: size?.fits ?? true ? () => Navigator.pop(context, true) : null, child: const Text('Download')),
        ],
      ),
    );
    return ok == true;
  }

  String get meta {
    final runtime = (x['runtime'] as num? ?? 0).toInt();
    return [
      isShow ? 'Show' : 'Movie',
      if (x['year'] != null) '${x['year']}',
      if (x['by'] != null) '${x['by']}',
      if (!isShow && runtime > 0) '${runtime ~/ 60} h ${runtime % 60} min',
      if (isShow && seasons > 0) plural(seasons, 'season'),
      if (x['language'] != null && x['language'] != 'English') '${x['language']}',
    ].join(' · ');
  }

  String get libraryLabel {
    if (x['upcoming'] == true && !hasFiles) return 'On your watchlist';
    if (!isShow) return hasFiles ? 'In library' : 'Added, not downloaded';
    return hasFiles ? 'In library · ${plural(x['files'], 'episode')}' : 'In library';
  }

  String get buttonLabel {
    if (watch) return 'Add to watchlist';
    if (!have) return 'Get';
    if (isShow) return 'Get missing';
    return hasFiles ? 'Get again' : 'Search again';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = mutedStyle(context);
    final ring = chipRing(context);
    final open = done == null;
    // Waiting for its release: nothing to press until it is out.
    final waiting = have && x['upcoming'] == true && !hasFiles;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          GetPoster(x['poster']),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text('${x['title'] ?? ''}',
                    style: theme.textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                Text(meta, style: muted),
                if ((x['overview'] ?? '').isNotEmpty)
                  Text(x['overview'], style: muted, maxLines: 2, overflow: TextOverflow.ellipsis),
                Text(routeText(x['kind'], anime, done != null ? 'Going to' : (have ? 'In' : 'Goes to')),
                    style: theme.textTheme.bodySmall),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (have && open) GetPill(libraryLabel, positive: x['monitored'] == true),
                    if (open && !waiting) ...[
                      if (choosesScope) scopeMenu(),
                      if (choosesScope && scope == 'pick')
                        for (var n = 1; n <= seasons; n++)
                          FilterChip(
                            label: Text('S$n'),
                            tooltip: 'Season $n',
                            side: ring,
                            selected: picked.contains(n),
                            onSelected: (on) => setState(() => on ? picked.add(n) : picked.remove(n)),
                          ),
                      if (!have)
                        FilterChip(
                          label: const Text('Anime'),
                          side: ring,
                          selected: anime,
                          onSelected: (on) => setState(() => anime = on),
                        ),
                      // A title you have keeps its quality, unless the dub moves it to another profile.
                      if (!have || (anime && dub))
                        FilterChip(
                          label: const Text('4K'),
                          tooltip: 'Off: 1080p only. On: 4K when it exists, 1080p otherwise',
                          side: ring,
                          selected: uhd,
                          onSelected: (on) => setState(() => uhd = on),
                        ),
                      // Every episode with both English and Japanese audio, instead of Japanese with English subtitles.
                      if (anime)
                        FilterChip(
                          label: const Text('English dub'),
                          tooltip: 'Every episode with English audio as well as Japanese',
                          side: ring,
                          selected: dub,
                          onSelected: (on) => setState(() => dub = on),
                        ),
                      FilledButton.tonalIcon(
                        onPressed: busy ? null : get,
                        icon: busy
                            ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const AppIcon(AppGlyph.plus, size: 18),
                        label: Text(problem != null && !busy ? 'Try again' : buttonLabel),
                      ),
                    ],
                    if (done != null) GetPill(done!, positive: true),
                  ],
                ),
                if (problem != null) Text(problem!, style: muted?.copyWith(color: theme.colorScheme.error)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget scopeMenu() => MenuAnchor(
        menuChildren: [
          for (final e in scopes.entries)
            if (e.key != 'pick' || seasons > 1)
              MenuItemButton(onPressed: () => setState(() => scope = e.key), child: Text(e.value)),
        ],
        builder: (context, menu, _) => Tooltip(
          message: 'Which episodes',
          child: FilledButton.tonal(
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [Flexible(child: Text(scopes[scope]!)), const Icon(IconsaxPlusLinear.arrow_down_1, size: 16)],
            ),
          ),
        ),
      );
}

/// Library counts and free space: what the dashboard shows before a search.
class LibrariesPanel extends StatelessWidget {
  final Json library;
  final VoidCallback onOpenLibrary;
  const LibrariesPanel({required this.library, required this.onOpenLibrary, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = mutedStyle(context);
    final libraries = List<Json>.from(library['libraries'] as List? ?? const []);
    final free = library['free'], total = library['total'];
    final unfollowed = libraries
        .where((l) => l['kind'] == 'show')
        .fold<num>(0, (n, l) => n + (l['count'] as num) - (l['following'] as num));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GetHeading('Libraries', note: free is num && total is num ? '${gb(free)} free of ${gb(total)}' : null),
        for (final l in libraries)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              spacing: 12,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text('${l['label']}', style: theme.textTheme.titleSmall),
                      Text('${l['rule']} · 1080p or better', style: muted),
                      Text(
                          l['kind'] == 'show'
                              ? '${l['following']} of ${l['count']} getting new episodes'
                              : '${l['following']} waiting or watched for',
                          style: muted),
                    ],
                  ),
                ),
                Text(plural(l['count'], l['kind'] == 'movie' ? 'movie' : 'show'), style: theme.textTheme.titleMedium),
              ],
            ),
          ),
        Text(
            'Search a name above and press Get. Anime is spotted for you and goes to the anime libraries with English '
            'subtitles; everything else needs English audio.',
            style: muted),
        if (unfollowed > 0) ...[
          const SizedBox(height: 8),
          Text(
              '${plural(unfollowed, 'show')} you already have ${unfollowed == 1 ? 'is' : 'are'} not getting new '
              'episodes.',
              style: muted),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(onPressed: onOpenLibrary, child: const Text('Open Library')),
          ),
        ],
      ],
    );
  }
}
