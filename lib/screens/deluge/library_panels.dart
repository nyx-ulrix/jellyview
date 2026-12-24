import 'dart:async';

import 'package:flutter/material.dart';

import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/screens/deluge/library_tools.dart';
import 'package:fladder/screens/deluge/library_widgets.dart';

/// Which seasons of a show download. [onSaved] gets the result message, even if the panel was closed meanwhile.
class SeasonsPanel extends StatefulWidget {
  final DelugeApi api;
  final Json show;
  final num? free;
  final void Function(String message) onSaved;
  const SeasonsPanel({required this.api, required this.show, required this.free, required this.onSaved, super.key});

  @override
  State<SeasonsPanel> createState() => _SeasonsPanelState();
}

class _SeasonsPanelState extends State<SeasonsPanel> {
  late final seasons = seasonsOf(widget.show).where((r) => (r['n'] as int) > 0).toList();
  late final before = {
    for (final r in seasons)
      if (r['on'] == true) r['n'] as int
  };
  late final chosen = {...before};
  bool saving = false;
  String? message;

  bool get dirty => chosen.length != before.length || !chosen.containsAll(before);

  Future<void> save() async {
    final picked = {...chosen};
    if (!await confirmSize(context, seasonsEstimate(widget.show, picked), 'episode', widget.free)) return;
    if (!mounted) return;
    setState(() {
      saving = true;
      message = null;
    });
    try {
      final res = await widget.api.setSeasons(widget.show['id'] as int, picked.toList()..sort());
      final searching = intOf(res['searching']), cancelled = intOf(res['cancelled']);
      widget.onSaved([
        'Saved.',
        if (searching > 0) 'Searching for ${plural(searching, 'missing episode')}.',
        if (cancelled > 0) 'Cancelled ${plural(cancelled, 'download')} from seasons you switched off.',
      ].join(' '));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return widget.onSaved('Not saved: ${errorText(e)}');
      setState(() {
        saving = false;
        message = 'Not saved: ${errorText(e)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: saving || !dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await askYesNo(context,
            title: 'Discard your season choice?', text: "It hasn't been saved.", yes: 'Discard', no: 'Keep editing');
        if (leave && context.mounted) Navigator.pop(context);
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text('Choose the seasons to download. Episodes you already have are kept either way.',
                style: mutedStyle(context)),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final r in seasons)
                  FocusRing(
                    child: SwitchListTile(
                      dense: true,
                      title: Text('Season ${r['n']}'),
                      subtitle: Text('${r['have']}/${r['aired']}'),
                      value: chosen.contains(r['n']),
                      onChanged: saving
                          ? null
                          : (on) => setState(() => on ? chosen.add(r['n'] as int) : chosen.remove(r['n'])),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton(onPressed: saving ? null : save, child: Text(saving ? 'Saving…' : 'Save')),
                TextButton(
                  onPressed: saving ? null : () => setState(() => chosen.addAll(seasons.map((r) => r['n'] as int))),
                  child: const Text('All'),
                ),
                TextButton(onPressed: saving ? null : () => setState(chosen.clear), child: const Text('None')),
                if (message != null) Semantics(liveRegion: true, child: Text(message!)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-season packs on the trackers, including ones Sonarr turns down on its own.
class PacksPanel extends StatefulWidget {
  final DelugeApi api;
  final Json show;
  final num? free;
  const PacksPanel({required this.api, required this.show, required this.free, super.key});

  @override
  State<PacksPanel> createState() => _PacksPanelState();
}

class _PacksPanelState extends State<PacksPanel> {
  List<Json>? packs;
  String seasons = '';
  String? error;

  int get id => widget.show['id'] as int;

  @override
  void initState() {
    super.initState();
    search();
  }

  Future<void> search() async {
    setState(() => error = null);
    try {
      final d = await widget.api.packs(id);
      if (!mounted) return;
      setState(() {
        packs = List<Json>.from(d['packs'] as List);
        seasons = List<int>.from(d['searched'] as List).map((n) => ranges('S', [n])).join(', ');
      });
    } catch (e) {
      if (mounted) setState(() => error = "Couldn't search: ${errorText(e)}");
    }
  }

  /// The row's own 'status' (a pill) and 'problem' (a line under it) follow its download.
  Future<void> grab(Json p) async {
    final size = (p['size'] as num? ?? 0).toDouble();
    if (!await confirmSize(context, SizeEstimate(1, size), 'pack', widget.free) || !mounted) return;
    setState(() {
      p['status'] = 'Starting…';
      p['problem'] = null;
    });
    try {
      final res = await widget.api.grabPack(id, '${p['guid']}', p['indexerId'] as int);
      p['status'] = res['locked'] == true ? 'Downloading · source locked' : 'Downloading';
    } on TimeoutException {
      // The server waits up to three minutes for the download to appear, and carries on without us.
      p['status'] = 'Still starting';
      p['problem'] = 'The server has the request. The pack shows under Downloading once it starts.';
    } catch (e) {
      p['status'] = null;
      p['problem'] = errorText(e);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final muted = mutedStyle(context);
    final found = packs;
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            FilledButton.tonal(onPressed: search, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (found == null) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Text('Searching every tracker for full-season packs. This can take a minute or two…'),
            LinearProgressIndicator(),
          ],
        ),
      );
    }
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      children: [
        Text(
            found.isEmpty
                ? 'No full-season packs found for $seasons.'
                : 'Packs for $seasons, the ones that fill the most missing episodes first. '
                    "Episodes you already have are kept; a pack's other episodes are added.",
            style: muted),
        for (final p in found)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text('${p['title']}'),
                Text(_details(p), style: muted),
                if ((p['problems'] as List? ?? const []).isNotEmpty)
                  Text((p['problems'] as List).join(' · '),
                      style: muted?.copyWith(color: Theme.of(context).colorScheme.error)),
                if (p['status'] != null || p['downloading'] == true)
                  LibraryTag('${p['status'] ?? 'Downloading'}', positive: true)
                else
                  FilledButton.tonal(
                    onPressed: () => grab(p),
                    child: Text(p['problem'] != null ? 'Try again' : 'Download pack'),
                  ),
                if (p['problem'] != null) Semantics(liveRegion: true, child: Text('${p['problem']}', style: muted)),
              ],
            ),
          ),
      ],
    );
  }

  String _details(Json p) {
    final covers = List<int>.from(p['seasons'] as List? ?? const []), fills = intOf(p['fills']);
    return [
      if (covers.length > 1)
        'Seasons ${covers.first}–${covers.last}'
      else if (covers.isNotEmpty)
        'Season ${covers.first}',
      gb(p['size'] as num? ?? 0),
      plural(intOf(p['seeders']), 'seeder'),
      if (p['indexer'] != null) '${p['indexer']}',
      fills > 0 ? 'fills ${plural(fills, 'missing episode')}' : 'fills nothing you are missing',
    ].join(' · ');
  }
}

/// Says exactly what goes, and deletes only when its button is pressed. Pops true once it is gone.
class DeleteDialog extends StatefulWidget {
  final DelugeApi api;
  final String kind;
  final Json item;
  const DeleteDialog({required this.api, required this.kind, required this.item, super.key});

  @override
  State<DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<DeleteDialog> {
  bool deleting = false;
  String? error;

  Future<void> delete() async {
    setState(() {
      deleting = true;
      error = null;
    });
    try {
      await widget.api.delete(widget.kind, widget.item['id'] as int);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        deleting = false;
        error = e is TimeoutException
            ? 'The server took too long to answer and may still be deleting it. Refresh the library to check.'
            : 'Nothing was deleted: ${errorText(e)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final x = widget.item, show = widget.kind == 'show';
    final size = gb(x['size'] as num? ?? 0);
    Widget fact(String name, String value) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 80, child: Text(name, style: mutedStyle(context))),
              Expanded(child: Text(value)),
            ],
          ),
        );
    return PopScope(
      canPop: !deleting,
      child: AlertDialog(
        scrollable: true,
        title: Text('Delete ${x['title']}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(TextSpan(children: [
              TextSpan(text: 'This removes the ${show ? 'show' : 'movie'} from your library and '),
              const TextSpan(text: 'permanently deletes its files', style: TextStyle(fontWeight: FontWeight.bold)),
              const TextSpan(
                  text: ' from the external drive. They cannot be recovered. '
                      'Anything of it still downloading is cancelled.'),
            ])),
            const SizedBox(height: 8),
            fact(
                'Files',
                show
                    ? '${plural(intOf(x['have']), 'episode')} · $size'
                    : (x['have'] == true ? size : 'no file downloaded yet')),
            fact('Folder', '${x['path'] ?? ''}'.replaceFirst('/data/media', 'external drive › media')),
            if (show) fact('Tracking', x['monitored'] == true ? 'Tracked: new episodes stop too' : 'Not tracked'),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child:
                    Semantics(liveRegion: true, child: Text(error!, style: TextStyle(color: theme.colorScheme.error))),
              ),
          ],
        ),
        actions: [
          // Cancel has the focus, so Enter never deletes by accident.
          TextButton(
              autofocus: true,
              onPressed: deleting ? null : () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: deleting ? null : delete,
            child: Text(deleting ? 'Deleting…' : 'Delete ${x['title']} and its files'),
          ),
        ],
      ),
    );
  }
}
