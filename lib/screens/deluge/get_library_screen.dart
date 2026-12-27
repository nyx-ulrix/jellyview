import 'dart:async';
import 'dart:async' as async show AsyncError;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/screens/deluge/library_panels.dart';
import 'package:fladder/screens/deluge/library_tools.dart';
import 'package:fladder/screens/deluge/library_upload.dart';
import 'package:fladder/screens/deluge/library_widgets.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/widgets/shared/app_icon.dart';

/// The dashboard's Library page, native: every show and movie on the drive, with what is missing season by season,
/// tracking, quality, subtitles, packs, your own files and delete.
class GetLibraryScreen extends ConsumerStatefulWidget {
  const GetLibraryScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GetLibraryScreen()));

  @override
  ConsumerState<GetLibraryScreen> createState() => _GetLibraryScreenState();
}

enum _Filter {
  all('All'),
  incomplete('Incomplete'),
  tracked('Tracked', showsOnly: true),
  untracked('Not tracked', showsOnly: true),
  upgrade('Can upgrade'),
  nosubs('No subtitles');

  final String label;
  final bool showsOnly;
  const _Filter(this.label, {this.showsOnly = false});

  bool matches(Json x, bool isShow) => switch (this) {
        all => true,
        incomplete => isShow ? intOf(x['haveOn']) < intOf(x['airedOn']) : x['released'] == true && x['have'] != true,
        tracked => x['monitored'] == true,
        untracked => x['monitored'] != true,
        upgrade => intOf(x['lowres']) > 0,
        nosubs => intOf(x['subsMissing']) > 0,
      };

  String empty(bool isShow) => switch (this) {
        all => isShow ? 'No shows yet.' : 'No movies yet. Find one and press Get.',
        incomplete => 'Every ${isShow ? 'show' : 'movie'} is complete.',
        tracked => 'No shows are tracked. Press Track on a show to get its new episodes.',
        untracked => 'Every show is tracked.',
        upgrade => 'Every ${isShow ? 'show' : 'movie'} is already 1080p or better.',
        nosubs => 'Everything has English subtitles.',
      };
}

class _GetLibraryScreenState extends ConsumerState<GetLibraryScreen> {
  final search = TextEditingController();
  final searchFocus = FocusNode();
  final pageFocus = FocusScopeNode();
  Timer? jobsTimer;
  Timer? driveTimer;

  bool showsTab = true;
  _Filter filter = _Filter.all;
  List<Json> shows = [];
  List<Json> movies = [];
  Json jobs = {};
  Json? drive;
  num? free;
  num? total;
  bool loading = true;
  String? error;

  DelugeApi get api => ref.read(delugeApiProvider);
  String get kind => showsTab ? 'show' : 'movie';

  @override
  void initState() {
    super.initState();
    load();
    loadDrive();
    jobsTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      final app = WidgetsBinding.instance.lifecycleState;
      if (app != AppLifecycleState.hidden && app != AppLifecycleState.paused) loadJobs();
    });
  }

  @override
  void dispose() {
    jobsTimer?.cancel();
    driveTimer?.cancel();
    search.dispose();
    searchFocus.dispose();
    pageFocus.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (!mounted) return;
    setState(() => loading = true);
    try {
      final (s, m, j, l) = await (
        api.shows(),
        api.movies(),
        api.jobs().catchError((_) => jobs),
        api.library().catchError((_) => null),
      ).wait;
      if (!mounted) return;
      setState(() {
        shows = s;
        movies = m;
        jobs = j;
        if (l is Map) {
          free = l['free'] as num?;
          total = l['total'] as num?;
        }
        error = null;
      });
    } on ParallelWaitError catch (e) {
      final (s, m, _, _) = e.errors as (async.AsyncError?, async.AsyncError?, async.AsyncError?, async.AsyncError?);
      if (mounted) setState(() => error = errorText((s ?? m)?.error ?? e));
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// Live status of what was asked for. A job that disappears is finished, so the counts changed too.
  Future<void> loadJobs() async {
    try {
      final now = await api.jobs();
      if (!mounted) return;
      final finished = jobs.keys.any((k) => !now.containsKey(k));
      setState(() => jobs = now);
      if (finished) await load();
    } catch (_) {/* keep the last known state */}
  }

  bool get remounting =>
      drive?['requested'] == true || (drive?['status'] is Map && drive!['status']['state'] == 'running');

  Future<void> loadDrive() async {
    try {
      final d = await api.drive();
      if (mounted) setState(() => drive = d);
    } catch (_) {/* keep the last known state */}
    driveTimer?.cancel();
    if (mounted) driveTimer = Timer(Duration(seconds: remounting ? 3 : 60), loadDrive);
  }

  void toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> act(Future<dynamic> Function() call, String done) async {
    try {
      await call();
      toast(done);
      await load();
    } catch (e) {
      toast(errorText(e));
    }
  }

  /// Starts a search, after the size check when it downloads. Its button shows the live status from then on.
  Future<void> run(Json x, String what, {int? season}) async {
    final kind = this.kind, id = x['id'] as int, key = jobKey(kind, id, what, season);
    if (what != 'subs') {
      final est = libEstimate(kind, x, what, season: season);
      if (!await confirmSize(context, est, kind == 'show' ? 'episode' : 'movie', free) || !mounted) return;
    }
    final before = jobs[key];
    setState(() => jobs = {
          ...jobs,
          key: {'state': 'getting', 'text': what == 'subs' ? 'Finding subtitles…' : 'Searching…'}
        });
    try {
      await switch (what) {
        'missing' => api.missing(kind, id, season: season),
        'upgrade' => api.upgrade(kind, id),
        'upgrade4k' => api.get4k(kind, id),
        'dub' => api.setDub(kind, id, true),
        _ => api.subtitles(kind, id),
      };
      if (what == 'dub') await load();
      Timer(Duration(seconds: what == 'subs' ? 8 : 4), () => mounted ? loadJobs() : null);
    } catch (e) {
      if (!mounted) return;
      setState(() => jobs = {...jobs}..remove(key));
      if (before != null) setState(() => jobs[key] = before);
      toast(errorText(e));
    }
  }

  Future<void> remount() async {
    setState(() => drive = {...?drive, 'requested': true});
    try {
      await api.remount();
    } catch (e) {
      toast(errorText(e));
    }
    await loadDrive();
  }

  Future<void> menu(Json x, String action) async {
    final id = x['id'] as int, title = '${x['title']}', kind = this.kind;
    final tracked = x['monitored'] == true, uhd = x['uhd'] == true;
    switch (action) {
      case 'track':
        await act(() => api.track(id, !tracked), tracked ? 'Stopped tracking $title' : 'Tracking $title');
      case 'seasons':
        await showLibraryPanel(context,
            title: '$title: seasons',
            child: SeasonsPanel(
                api: api,
                show: x,
                free: free,
                onSaved: (message) {
                  toast(message);
                  load();
                }));
      case 'packs':
        await showLibraryPanel(context, title: '$title: full packs', child: PacksPanel(api: api, show: x, free: free));
        await loadJobs();
      case 'upload':
        await showLibraryPanel(context,
            title: 'Upload to $title', child: UploadPanel(api: api, kind: kind, item: x, onChanged: load));
      case 'noupgrade':
        await act(() => api.noUpgrade(kind, id), "$title won't be upgraded");
      case 'allowupgrade':
        await act(() => api.allowUpgrades(kind, id), '$title can be upgraded again');
      case 'uhd':
        await act(() => api.setUhd(kind, id, !uhd), uhd ? '$title set to 1080p' : '$title set to 4K');
      case 'dub':
        if (x['dub'] != true) return run(x, 'dub');
        await act(() => api.setDub(kind, id, false), '$title set to subtitles only. Your files are kept');
      case 'delete':
        final gone =
            await showDialog<bool>(context: context, builder: (_) => DeleteDialog(api: api, kind: kind, item: x));
        if (gone == true) toast('$title was deleted. Its files are gone from the drive.');
        if (gone != null) await load();
    }
  }

  /// Esc empties the search first, then leaves its box, then the page. Dialogs and menus handle their own.
  void escape() {
    if (!searchFocus.hasFocus) {
      Navigator.maybePop(context);
    } else if (search.text.isNotEmpty) {
      setState(search.clear);
    } else {
      searchFocus.unfocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = showsTab ? shows : movies;
    final query = search.text.trim().toLowerCase();
    final items =
        all.where((x) => filter.matches(x, showsTab) && '${x['title']}'.toLowerCase().contains(query)).toList();
    final wide = MediaQuery.sizeOf(context).width >= 1000;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): escape,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): searchFocus.requestFocus,
      },
      child: FocusScope(
        node: pageFocus,
        autofocus: true,
        child: ChipFocusRing(
          child: Padding(
            padding: EdgeInsetsDirectional.only(start: AdaptiveLayout.maybeOf(context)?.data.sideBarWidth ?? 0),
            child: Scaffold(
              appBar: AppBar(title: const Text('Manage library')),
              body: SafeArea(
                  top: false,
                  bottom: false,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: RefreshIndicator(
                          onRefresh: load,
                          child: CustomScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            slivers: [
                              SliverPadding(
                                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                                sliver: SliverToBoxAdapter(child: header(all, items, wide)),
                              ),
                              SliverList.builder(
                                itemCount: items.length,
                                itemBuilder: (context, i) => _LibraryRow(
                                    key: ValueKey('$kind:${items[i]['id']}'),
                                    item: items[i],
                                    isShow: showsTab,
                                    state: this),
                              ),
                              SliverPadding(
                                  padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom)),
                            ],
                          ),
                        ),
                      ),
                      if (wide)
                        SizedBox(
                          width: 320,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(8, 8, 24, 24),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text('On the drive', style: Theme.of(context).textTheme.titleLarge),
                                Text(driveTotal, style: mutedStyle(context)),
                                ...driveRows(),
                              ],
                            ),
                          ),
                        ),
                    ],
                  )),
            ),
          ),
        ),
      ),
    );
  }

  Widget header(List<Json> all, List<Json> items, bool wide) {
    final theme = Theme.of(context);
    final empty = shows.isEmpty && movies.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (drive != null && (drive!['reachable'] == false || remounting)) driveAlert(),
        if (!empty) summary(),
        Align(
          alignment: Alignment.centerLeft,
          child: FocusRing(
            child: SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: true, label: Text('Shows (${shows.length})')),
                ButtonSegment(value: false, label: Text('Movies (${movies.length})')),
              ],
              selected: {showsTab},
              onSelectionChanged: (v) => setState(() {
                showsTab = v.first;
                if (!showsTab && filter.showsOnly) filter = _Filter.all;
              }),
            ),
          ),
        ),
        SearchBar(
          controller: search,
          focusNode: searchFocus,
          hintText: 'Search your library',
          leading: const AppIcon(AppGlyph.search),
          onChanged: (_) => setState(() {}),
          trailing: [
            if (search.text.isNotEmpty)
              IconButton(
                tooltip: 'Clear',
                onPressed: () => setState(search.clear),
                icon: const AppIcon(AppGlyph.close),
              ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final f in _Filter.values)
              if (showsTab || !f.showsOnly)
                ChoiceChip(
                  label: Text(filterLabel(f, all)),
                  selected: filter == f,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => filter = f),
                ),
          ],
        ),
        if (!wide && !empty) LibraryFold(title: 'On the drive', detail: driveTotal, children: driveRows),
        if (error != null)
          Row(
            spacing: 12,
            children: [
              Expanded(
                child: Text("Couldn't load the library: $error", style: TextStyle(color: theme.colorScheme.error)),
              ),
              FilledButton.tonal(onPressed: loading ? null : load, child: const Text('Retry')),
            ],
          ),
        if (loading && empty)
          const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
        else if (items.isEmpty && !(error != null && empty))
          Padding(
            padding: const EdgeInsets.all(32),
            child: Center(
              child: Text(search.text.trim().isEmpty
                  ? filter.empty(showsTab)
                  : 'Nothing here matches “${search.text.trim()}”.'),
            ),
          ),
      ],
    );
  }

  String filterLabel(_Filter f, List<Json> all) {
    final n = f == _Filter.all ? 0 : all.where((x) => f.matches(x, showsTab)).length;
    return n == 0 ? f.label : '${f.label} ($n)';
  }

  Widget summary() {
    final used = [...shows, ...movies].fold<num>(0, (n, x) => n + (x['size'] as num? ?? 0));
    final gaps = shows.where((x) => _Filter.incomplete.matches(x, true)).toList();
    final missing = gaps.fold<int>(0, (n, x) => n + intOf(x['airedOn']) - intOf(x['haveOn']));
    return Text([
      '${plural(shows.length, 'show')} and ${plural(movies.length, 'movie')}',
      '${gb(used)} on the drive',
      '${shows.where((x) => x['monitored'] == true).length} tracked',
      if (gaps.isNotEmpty) '${plural(gaps.length, 'show')} missing ${plural(missing, 'episode')}',
    ].join(' · '));
  }

  // ---- On the drive ----
  String get driveTotal => (total ?? 0) == 0 ? '' : '${gb(free ?? 0)} free of ${gb(total!)}';

  List<Widget> driveRows() {
    final parts = {
      'TV shows': shows.where((x) => x['anime'] != true),
      'Anime': shows.where((x) => x['anime'] == true),
      'Movies': movies,
    }.map((label, xs) => MapEntry(label, (xs.length, xs.fold<num>(0, (n, x) => n + (x['size'] as num? ?? 0)))));
    final biggest = parts.values.fold<num>(1, (n, p) => p.$2 > n ? p.$2 : n);
    return [
      for (final MapEntry(key: label, value: (count, size)) in parts.entries)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Row(children: [
                Expanded(child: Text(label)),
                Text('${size > 0 ? gb(size) : '0 GB'} · $count', style: mutedStyle(context)),
              ]),
              _Bar(size / biggest),
            ],
          ),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
            'Everything here is on the external drive. Downloads in progress sit on the laptop until they finish.',
            style: mutedStyle(context)),
      ),
      if (drive != null) driveTools(),
    ];
  }

  Widget driveAlert() {
    final theme = Theme.of(context);
    final reachable = drive!['reachable'] == true;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: FladderTheme.smallShape.borderRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(reachable ? 'Remounting the drive' : "The external drive can't be reached.",
              style: theme.textTheme.titleMedium),
          if (!reachable)
            const Text('Nothing can play, download into the library or be filed until it is back. '
                'Plug it in, then remount.'),
          driveTools(),
        ],
      ),
    );
  }

  Widget driveTools() {
    final status = Json.from(drive!['status'] as Map? ?? const {});
    final recent = DateTime.now().millisecondsSinceEpoch / 1000 - (status['at'] as num? ?? 0) < 600;
    final note = switch (status['state']) {
      _ when remounting =>
        status['message'] != null ? '${status['message']}…' : 'Asking the laptop to remount the drive…',
      'failed' when recent => 'Remount failed: ${status['message']}.',
      'done' when recent => 'Remounted. The apps can see the drive again.',
      _ => '',
    };
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (drive!['helper'] == true)
          FilledButton.tonal(
              onPressed: remounting ? null : remount, child: Text(remounting ? 'Remounting…' : 'Remount drive'))
        else
          Text('To use the Remount button, run once: sudo bash ~/media-stack/install-drive-helper.sh',
              style: mutedStyle(context)),
        if (note.isNotEmpty) Semantics(liveRegion: true, child: Text(note, style: mutedStyle(context))),
      ],
    );
  }
}

class _Bar extends StatelessWidget {
  final double value;
  const _Bar(this.value);

  @override
  Widget build(BuildContext context) => LinearProgressIndicator(
        value: value.clamp(0, 1),
        minHeight: 4,
        borderRadius: BorderRadius.circular(2),
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      );
}

class _LibraryRow extends StatelessWidget {
  final Json item;
  final bool isShow;
  final _GetLibraryScreenState state;
  const _LibraryRow({required this.item, required this.isShow, required this.state, super.key});

  String get kind => isShow ? 'show' : 'movie';
  bool get uhd => item['uhd'] == true;
  bool get dub => item['dub'] == true;
  int get lowres => intOf(item['lowres']);
  int get noUpgrade => intOf(item['noUpgrade']);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Text('${item['title']}${item['year'] == null ? '' : ' (${item['year']})'}',
            style: theme.textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
        Text(_meta, style: mutedStyle(context)),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            if (isShow)
              item['monitored'] == true ? const LibraryTag('Tracked', positive: true) : const LibraryTag('Not tracked'),
            LibraryTag('Up to ${uhd ? '4K' : '1080p'}'),
            if (dub)
              LibraryTag('English dub${isShow ? ' ${intOf(item['dubHave'])}/${intOf(item['have'])}' : ''}',
                  positive: intOf(item['dubNeed']) == 0),
            if (noUpgrade > 0) LibraryTag('Not upgradable${isShow ? ' · $noUpgrade' : ''}'),
          ],
        ),
        if (isShow) ..._seasons(context),
        if (!wide) _side(context),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 48,
              height: 72,
              child: item['poster'] != null
                  ? Image.network('${item['poster']}',
                      fit: BoxFit.cover, cacheWidth: 144, errorBuilder: (_, __, ___) => const SizedBox())
                  : ColoredBox(color: theme.colorScheme.surfaceContainerHighest),
            ),
          ),
          Expanded(child: body),
          if (wide) SizedBox(width: 220, child: _side(context)),
          _menu(context),
        ],
      ),
    );
  }

  String get _meta => [
        if (isShow) item['anime'] == true ? 'Anime' : 'TV show' else item['anime'] == true ? 'Anime movie' : 'Movie',
        if (item['by'] != null) '${item['by']}',
        if (isShow && intOf(item['size']) > 0) gb(item['size'] as num),
        if (isShow && item['status'] == 'ended') 'ended',
        if (!isShow && item['res'] != null) '${item['res']} file',
      ].join(' · ');

  /// Season by season: complete, off, on its way, or a button for its missing episodes. Then exactly what is missing.
  List<Widget> _seasons(BuildContext context) {
    final aired = seasonsOf(item).where((r) => intOf(r['aired']) > 0).toList();
    final off = [
      for (final r in aired)
        if (r['on'] != true) r['n'] as int
    ];
    final missing = missingText(item);
    return [
      if (aired.isEmpty)
        Text('Nothing has aired yet', style: mutedStyle(context))
      else
        Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [for (final r in aired) _season(r)]),
      if (missing.isNotEmpty) ...[
        Text('Missing $missing', style: mutedStyle(context)),
        TextButton(
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          onPressed: () => state.menu(item, 'packs'),
          child: const Text('Full packs'),
        ),
      ],
      if (off.isNotEmpty) Text('Not downloading ${ranges('S', off)}', style: mutedStyle(context)),
    ];
  }

  Widget _season(Json r) {
    final n = r['n'] as int, have = intOf(r['have']), aired = intOf(r['aired']);
    if (r['on'] != true) {
      return Tooltip(message: 'Season $n is not downloaded. Change it under Seasons.', child: LibraryTag('S$n · off'));
    }
    if (have >= aired) {
      return Tooltip(message: 'Season $n complete', child: LibraryTag('S$n $have/$aired', positive: true));
    }
    final job = jobOf(state.jobs, kind, item, 'missing', n);
    if (job?['state'] == 'getting') return LibraryTag('S$n · ${'${job!['text']}'.toLowerCase()}');
    final failed = job?['state'] == 'failed';
    return ActionChip(
      visualDensity: VisualDensity.compact,
      label: Text('S$n $have/$aired${failed ? ' · retry' : ''}'),
      tooltip: failed
          ? '${job!['text']}. Press to try again'
          : 'Get the ${plural(aired - have, 'missing episode')} of season $n',
      onPressed: () => state.run(item, 'missing', season: n),
    );
  }

  /// How much is here, and the buttons that get the rest.
  Widget _side(BuildContext context) {
    final haveOn = intOf(item['haveOn']), airedOn = intOf(item['airedOn']);
    final have = item['have'] == true, released = item['released'] == true;
    final subs = intOf(item['subsMissing']), below4k = intOf(item['below4k']);
    final dubs = isShow ? dubsWanted(item) : 0;
    final missing = isShow ? airedOn - haveOn + dubs : (!have && released ? 1 : 0);
    String n(String label, int count) => isShow ? '$label · $count' : label;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        if (isShow) ...[
          Text('$haveOn of $airedOn episodes${airedOn < intOf(item['aired']) ? ' chosen' : ''}'),
          _Bar(airedOn == 0 ? 0 : haveOn / airedOn),
          if (missing <= 0) Text('Complete', style: mutedStyle(context)),
        ] else
          Text(have
              ? gb(item['size'] as num? ?? 0)
              : released
                  ? 'Not downloaded'
                  : 'Not released yet'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (missing > 0)
              _job(
                  'missing',
                  !isShow
                      ? 'Search again'
                      : dubs == missing
                          ? 'Get ${plural(dubs, 'English dub')}'
                          : 'Get $missing missing'),
            if (lowres > 0) _job('upgrade', isShow ? 'Upgrade $lowres to 1080p' : 'Upgrade to 1080p'),
            if (subs > 0) _job('subs', n('Get subtitles', subs)),
            if (uhd && below4k > 0 && (isShow || have)) _job('upgrade4k', n('Get 4K', below4k)),
          ],
        ),
      ],
    );
  }

  /// Remembers it was pressed: live status while getting, offered again only if it failed.
  Widget _job(String what, String label) {
    final job = jobOf(state.jobs, kind, item, what);
    final text = '${job?['text'] ?? ''}';
    void run() => state.run(item, what);
    return switch (job?['state']) {
      'getting' => FilledButton.tonal(onPressed: null, child: Text(text)),
      'failed' when what == 'subs' =>
        Tooltip(message: text, child: TextButton(onPressed: run, child: const Text('Retry subtitles'))),
      'failed' =>
        FilledButton.tonal(onPressed: run, child: Text('Try again · ${text.replaceFirst(RegExp('^N'), 'n')}')),
      _ => FilledButton.tonal(onPressed: run, child: Text(label)),
    };
  }

  Widget _menu(BuildContext context) {
    final tracked = item['monitored'] == true;
    final danger = Theme.of(context).colorScheme.error;
    return PopupMenuButton<String>(
      useRootNavigator: true,
      tooltip: 'More for ${item['title']}',
      icon: const AppIcon(AppGlyph.more),
      onSelected: (action) => state.menu(item, action),
      itemBuilder: (context) => [
        if (isShow) ...[
          PopupMenuItem(
              value: 'track', child: Text(tracked ? 'Stop tracking (no new episodes)' : 'Track (get new episodes)')),
          const PopupMenuItem(value: 'seasons', child: Text('Seasons')),
          const PopupMenuItem(value: 'packs', child: Text('Full packs')),
        ],
        const PopupMenuItem(value: 'upload', child: Text('Upload your own files')),
        PopupMenuItem(value: 'uhd', child: Text(uhd ? 'Use 1080p' : 'Allow 4K')),
        if (item['animeProfile'] == true)
          PopupMenuItem(value: 'dub', child: Text(dub ? 'Subtitles only' : 'English dub for every episode')),
        if (lowres > 0) const PopupMenuItem(value: 'noupgrade', child: Text('Not upgradable (stop offering upgrades)')),
        if (noUpgrade > 0) const PopupMenuItem(value: 'allowupgrade', child: Text('Allow upgrades')),
        PopupMenuItem(
          value: 'delete',
          child: Row(
            spacing: 8,
            children: [
              AppIcon(AppGlyph.trash, color: danger, size: 20),
              Text('Delete', style: TextStyle(color: danger)),
            ],
          ),
        ),
      ],
    );
  }
}
