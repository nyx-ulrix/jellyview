import 'dart:async';

import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/screens/deluge/get_reorder.dart';
import 'package:fladder/screens/deluge/get_text.dart';
import 'package:fladder/screens/deluge/get_widgets.dart';
import 'package:fladder/widgets/shared/app_icon.dart';

/// Runs a request, says how it went, then reloads the queue.
typedef GetAct = Future<void> Function(Future<void> Function() action, String done);

/// The dashboard's Downloading list: one row per title, in download order. Open a title for its downloads.
class DownloadsList extends StatefulWidget {
  final List<DownloadGroup> groups;
  final DelugeApi api;
  final GetAct act;
  final ValueChanged<List<String>> onReorder;
  final bool keyboardReorder;
  const DownloadsList(
      {required this.groups,
      required this.api,
      required this.act,
      required this.onReorder,
      this.keyboardReorder = true,
      super.key});

  @override
  State<DownloadsList> createState() => _DownloadsListState();
}

class _DownloadsListState extends State<DownloadsList> {
  // By key, so both survive the 5 second refresh.
  final openGroups = <String>{};
  final openFiles = <String>{};

  void toggle(Set<String> open, String key) => setState(() => open.remove(key) || open.add(key));

  void moveFirst(DownloadGroup g) =>
      widget.onReorder([g.key, ...widget.groups.map((x) => x.key).where((key) => key != g.key)]);

  Future<void> cancelGroup(DownloadGroup g) async {
    final n = g.items.length;
    final ok = await askFirst(context, '${n > 1 ? 'Cancel all $n' : 'Cancel this'} and delete what has downloaded?',
        body: g.title, yes: 'Yes, cancel');
    if (ok) await widget.act(() => widget.api.cancel(group: g.key), 'Download cancelled');
  }

  Future<void> cancelItem(Json x) async {
    final ok = await askFirst(context, 'Cancel this and delete what has downloaded?',
        body: '${x['detail'] ?? x['title']}', yes: 'Yes, cancel');
    if (ok) await widget.act(() => widget.api.cancel(hash: x['hash']), 'Download cancelled');
  }

  Future<void> chooseSource(Json x) async {
    final hash = '${x['hash']}';
    final pick = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SourcesSheet(title: '${x['detail'] ?? x['title']}', load: () => widget.api.sources(hash)),
    );
    if (pick == null) return;
    await widget.act(() => widget.api.useSource(hash, pick), 'Switched. The new copy appears in the list shortly.');
  }

  @override
  Widget build(BuildContext context) => ReorderColumn<DownloadGroup>(
        items: widget.groups,
        keyOf: (g) => g.key,
        labelOf: (g) => g.title,
        keyboard: widget.keyboardReorder,
        onReorder: (groups) => widget.onReorder([for (final g in groups) g.key]),
        itemBuilder: (context, g, grip) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [grip, Expanded(child: header(g))]),
              if (openGroups.contains(g.key)) body(g),
            ],
          ),
        ),
      );

  Widget header(DownloadGroup g) {
    final theme = Theme.of(context);
    final muted = mutedStyle(context);
    final open = openGroups.contains(g.key);
    final stuck = g.problems > 0 && g.active == 0;
    return Semantics(
      expanded: open,
      child: RingTap(
        onTap: () => toggle(openGroups, g.key),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Row(
            spacing: 12,
            children: [
              GetPoster(g.poster, width: 40),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Row(spacing: 8, children: [
                      Expanded(
                          child: Text(g.title,
                              style: theme.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Text('${(g.progress * 100).round()}%', style: theme.textTheme.labelLarge),
                    ]),
                    Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
                      Expanded(child: Text(g.meta, style: muted, maxLines: 2, overflow: TextOverflow.ellipsis)),
                      Text(g.size > 0 ? '${gb(g.left)} left' : '—', style: muted),
                    ]),
                    LinearProgressIndicator(
                      value: g.progress,
                      minHeight: 4,
                      borderRadius: BorderRadius.circular(2),
                      color: stuck ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.primary,
                      backgroundColor: theme.colorScheme.surfaceContainerHighest,
                    ),
                  ],
                ),
              ),
              Icon(open ? IconsaxPlusLinear.arrow_up_1 : IconsaxPlusLinear.arrow_down_1, size: 18),
            ],
          ),
        ),
      ),
    );
  }

  Widget body(DownloadGroup g) {
    final n = g.items.length;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 40, top: 4, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 4,
            children: [
              if (widget.groups.isNotEmpty && widget.groups.first.key != g.key)
                TextButton(onPressed: () => moveFirst(g), child: const Text('Download this first')),
              TextButton(
                onPressed: () => cancelGroup(g),
                style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                child: Text(n > 1 ? 'Cancel all $n' : 'Cancel'),
              ),
            ],
          ),
          for (final x in g.items) download(x, n > 1),
        ],
      ),
    );
  }

  Widget download(Json x, bool cancellable) {
    final theme = Theme.of(context);
    final muted = mutedStyle(context);
    final hash = '${x['hash'] ?? ''}';
    final filesKey = '$hash|${x['detail'] ?? ''}';
    final showFiles = openFiles.contains(filesKey);
    final paused = isPaused(x);
    final locked = x['locked'] == true;

    Widget icon(Widget glyph, String label, String action, String done) => IconButton(
          tooltip: label,
          onPressed: () => widget.act(() => widget.api.itemAction(hash, action), done),
          icon: glyph,
        );

    return Padding(
      key: ValueKey(filesKey),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('${x['detail'] ?? ''}'.isEmpty ? '${x['title'] ?? ''}' : '${x['detail']}',
                        style: theme.textTheme.titleSmall),
                    GetPill(kindLabel(x)),
                  ],
                ),
              ),
              Text('${((x['progress'] as num? ?? 0) * 100).round()}%', style: theme.textTheme.labelLarge),
            ],
          ),
          Text(itemState(x), style: showsProblem(x) ? muted?.copyWith(color: theme.colorScheme.error) : muted),
          if (hash.isNotEmpty) ...[
            Text(swarmText(x), style: muted),
            if (x['sourceName'] != null)
              Tooltip(
                message: 'The release this is downloading',
                child: Text('${x['sourceName']}', style: muted, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton(
                    onPressed: () => toggle(openFiles, filesKey), child: Text(showFiles ? 'Hide files' : 'Files')),
                TextButton(onPressed: () => chooseSource(x), child: const Text('Choose source')),
                if (isUnfinished(x)) ...[
                  icon(
                      Icon(locked ? IconsaxPlusLinear.lock : IconsaxPlusLinear.unlock),
                      locked
                          ? 'Unlock source: hand this download back to the automatic slow rule'
                          : 'Lock source: the automatic slow rule will not switch, move or cancel it',
                      locked ? 'unlock' : 'lock',
                      locked ? 'Unlocked' : 'Locked'),
                  icon(
                      AppIcon(paused ? AppGlyph.play : AppGlyph.pause),
                      paused ? 'Resume this download' : 'Pause this download',
                      paused ? 'resume' : 'pause',
                      paused ? 'Resumed' : 'Paused'),
                  TextButton(
                      onPressed: () => widget.act(() => widget.api.itemAction(hash, 'front'), 'Moved to the front'),
                      child: const Text('Move to front')),
                  if (x['atEnd'] != true)
                    TextButton(
                        onPressed: () => widget.act(() => widget.api.itemAction(hash, 'last'), 'Moved to the end'),
                        child: const Text('Move to end')),
                ],
                if (cancellable)
                  IconButton(
                    tooltip: 'Cancel this download',
                    color: theme.colorScheme.error,
                    onPressed: () => cancelItem(x),
                    icon: const AppIcon(AppGlyph.close),
                  ),
              ],
            ),
            if (showFiles) FilesPanel(load: () => widget.api.files(hash)),
          ],
        ],
      ),
    );
  }
}

/// What one download contains, refreshed while it is open.
class FilesPanel extends StatefulWidget {
  final Future<List<Json>> Function() load;
  const FilesPanel({required this.load, super.key});

  @override
  State<FilesPanel> createState() => _FilesPanelState();
}

class _FilesPanelState extends State<FilesPanel> {
  List<Json>? files;
  String? error;
  late final Timer poll;

  @override
  void initState() {
    super.initState();
    load();
    poll = Timer.periodic(const Duration(seconds: 5), (_) => load());
  }

  @override
  void dispose() {
    poll.cancel();
    super.dispose();
  }

  Future<void> load() async {
    try {
      files = await widget.load();
      error = null;
    } catch (e) {
      error = errorText(e);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final muted = mutedStyle(context);
    final list = files;
    if (error != null) {
      return Text("Couldn't read the file list: $error",
          style: muted?.copyWith(color: Theme.of(context).colorScheme.error));
    }
    if (list == null) return Text('Loading the file list…', style: muted);
    if (list.isEmpty) {
      return Text('The file list appears once this download has connected to someone.', style: muted);
    }
    final wanted = list.where((f) => f['skipped'] != true);
    final total = wanted.fold<num>(0, (n, f) => n + (f['size'] as num));
    final skipped = list.length - wanted.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text([plural(wanted.length, 'file'), fileSize(total), if (skipped > 0) '$skipped skipped'].join(' · '),
            style: muted),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 260),
          child: ListView.builder(
            shrinkWrap: true,
            primary: false,
            padding: EdgeInsets.zero,
            itemCount: list.length,
            itemBuilder: (context, i) {
              final f = list[i];
              final skip = f['skipped'] == true;
              return Opacity(
                opacity: skip ? 0.6 : 1,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    spacing: 12,
                    children: [
                      Expanded(
                        child: Tooltip(
                          message: '${f['path']}',
                          child: Text('${f['name']}', maxLines: 2, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      Text(
                          '${fileSize(f['size'] as num)} · '
                          '${skip ? 'Skipped' : '${((f['progress'] as num) * 100).floor()}%'}',
                          style: muted),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Other copies of a download. Pops with the index of the one picked.
class SourcesSheet extends StatefulWidget {
  final String title;
  final Future<Json> Function() load;
  const SourcesSheet({required this.title, required this.load, super.key});

  @override
  State<SourcesSheet> createState() => _SourcesSheetState();
}

class _SourcesSheetState extends State<SourcesSheet> {
  late final found = widget.load();

  @override
  Widget build(BuildContext context) {
    final muted = mutedStyle(context);
    Widget text(String s, [TextStyle? style]) =>
        Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(s, style: style));
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: FutureBuilder<Json>(
          future: found,
          builder: (context, snapshot) {
            final d = snapshot.data;
            final now = d == null ? '' : currentSource(Json.from(d['current'] as Map? ?? const {}));
            final list = List<Json>.from(d?['list'] as List? ?? const []);
            final rejected = d?['rejected'] as num? ?? 0;
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                Text(widget.title,
                    style: Theme.of(context).textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                if (snapshot.hasError)
                  text("Couldn't search: ${errorText(snapshot.error!)}",
                      muted?.copyWith(color: Theme.of(context).colorScheme.error))
                else if (d == null) ...[
                  text('Searching every tracker. This can take a minute or two…', muted),
                  const LinearProgressIndicator(),
                ] else if (d['pack'] != null) ...[
                  text(now, muted),
                  text("This is a season pack covering ${d['pack']} episodes, so it can't be swapped for one episode. "
                      'Cancel it instead, then use Get missing.'),
                ] else if (d['untracked'] == true) ...[
                  text(now, muted),
                  text("Sonarr and Radarr don't list this download, so there are no other sources to show."),
                ] else ...[
                  text('$now. Real speed shows once a copy starts; more seeders usually means faster.', muted),
                  if (list.isEmpty) text('No other copy passes your rules right now.'),
                  for (final (i, r) in list.indexed) source(r, () => Navigator.pop(context, i)),
                  if (rejected > 0) text("$rejected other results didn't pass your rules.", muted),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget source(Json r, VoidCallback onUse) {
    final muted = mutedStyle(context);
    final blockedAt = r['blockedAt'] as num?;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text('${r['title']}', maxLines: 3, overflow: TextOverflow.ellipsis),
                if (blockedAt != null)
                  Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    const GetPill('Blocked once'),
                    Text(
                        [
                          if ((r['blockedWhy'] ?? '') != '') '${r['blockedWhy']}',
                          shortDate(DateTime.fromMillisecondsSinceEpoch((blockedAt * 1000).round())),
                        ].join(' · '),
                        style: muted),
                  ]),
                Text(
                    [
                      '${r['seeders'] ?? 0} seeders',
                      '${r['leechers'] ?? 0} peers',
                      gb(r['size'] as num? ?? 0),
                      if (r['quality'] != null) '${r['quality']}',
                      if ((r['indexer'] ?? '') != '') '${r['indexer']}',
                    ].join(' · '),
                    style: muted),
              ],
            ),
          ),
          FilledButton.tonal(onPressed: onUse, child: const Text('Use this')),
        ],
      ),
    );
  }
}
