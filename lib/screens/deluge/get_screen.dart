import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/screens/deluge/get_added_screen.dart';
import 'package:fladder/screens/deluge/get_downloads.dart';
import 'package:fladder/screens/deluge/get_find.dart';
import 'package:fladder/screens/deluge/get_library_screen.dart';
import 'package:fladder/screens/deluge/get_text.dart';
import 'package:fladder/screens/deluge/get_upcoming_screen.dart';
import 'package:fladder/screens/deluge/get_widgets.dart';
import 'package:fladder/screens/home_screen.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/sliver_list_padding.dart';
import 'package:fladder/widgets/shared/app_icon.dart';
import 'package:fladder/widgets/shared/pull_to_refresh.dart';

/// Hand-written route (build_runner can't run on this toolchain); mirrors the generated ones.
class GetRoute extends PageRouteInfo<void> {
  const GetRoute({List<PageRouteInfo>? children}) : super(GetRoute.name, initialChildren: children);

  static const String name = 'GetRoute';

  static PageInfo page = PageInfo(name, builder: (data) => const GetScreen());
}

/// The media-stack dashboard inside the app: find and request titles, watch the download queue,
/// see what airs this week. Same layout language as the rest of JellyView (rows, neutral chips, one red action).
class GetScreen extends ConsumerStatefulWidget {
  const GetScreen({super.key});

  @override
  ConsumerState<GetScreen> createState() => _GetScreenState();
}

class _GetScreenState extends ConsumerState<GetScreen> {
  final searchController = TextEditingController();
  final searchFocus = FocusNode();
  final pageFocus = FocusNode(skipTraversal: true);
  Timer? poll;
  Timer? typing;
  Timer? orderTimer;

  List<Map<String, dynamic>>? results;
  List<Map<String, dynamic>> queue = [];
  List<Map<String, dynamic>> upcoming = [];
  List<Map<String, dynamic>> recent = [];
  Map<String, dynamic>? pause;
  Map<String, dynamic>? library;
  Map<String, String> links = const {};
  DateTime? updated;
  String? error;
  bool searching = false;
  bool polling = false;

  /// What [results] is for, and which search is the latest (a slow older one must not replace it).
  String query = '';
  int searchNumber = 0;

  /// The order just chosen, shown until the server has it.
  List<String>? newOrder;

  DelugeApi get api => ref.read(delugeApiProvider);

  @override
  void initState() {
    super.initState();
    refresh();
    // Catch up on shows liked before auto-tracking existed (or liked while the server was unreachable).
    ref.read(trackLikedShowsProvider.future).then((titles) {
      if (titles.isNotEmpty && mounted) toast('Now tracking ${titles.join(', ')} (you liked them)');
    }).catchError((_) {});
    // ponytail: fixed 5 s poll while the tab is open; a push channel if the server ever grows one
    poll = Timer.periodic(const Duration(seconds: 5), (timer) async {
      // Not behind another page or the player, not while the app is out of sight, and one at a time.
      final app = WidgetsBinding.instance.lifecycleState;
      final hidden = app == AppLifecycleState.hidden || app == AppLifecycleState.paused;
      if (polling || hidden || !TickerMode.getValuesNotifier(context).value.enabled) return;
      if (timer.tick % 6 == 0) loadLibrary(); // the drive fills up while things download
      polling = true;
      await refreshQueue().whenComplete(() => polling = false);
    });
  }

  @override
  void dispose() {
    // orderTimer is left to run: it still has an order to send.
    poll?.cancel();
    typing?.cancel();
    searchController.dispose();
    searchFocus.dispose();
    pageFocus.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    await Future.wait([
      refreshQueue(),
      // Already-downloaded episodes aren't "coming up" any more.
      _load(() async => upcoming = (await api.upcoming()).where((u) => u['have'] != true).toList()),
      _load(() async => recent = await api.recent()),
      loadLibrary(),
      loadLinks(),
    ]);
  }

  /// Library totals and links are extras: without them the page still works, so a failure isn't shown.
  Future<void> loadLibrary() async {
    try {
      library = Map<String, dynamic>.from(await api.library() as Map);
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> loadLinks() async {
    String? ip;
    try {
      ip = (await api.site())['tailscaleIp'] as String?;
    } catch (_) {}
    if (mounted) setState(() => links = appLinks(api.base, ip));
  }

  Future<void> refreshQueue() => _load(() async {
        final q = await api.queue();
        final p = await api.pauseState();
        // Something left the queue (finished or cancelled): refresh "Recently added".
        if (q.length < queue.length) api.recent().then((r) => mounted ? setState(() => recent = r) : null).ignore();
        queue = q;
        pause = p;
        updated = DateTime.now();
      });

  Future<void> _load(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) setState(() => error = null);
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    }
  }

  Future<void> runSearch(String text) async {
    typing?.cancel();
    final q = text.trim();
    final number = ++searchNumber;
    if (q.isEmpty) {
      return setState(() {
        results = null;
        searching = false;
      });
    }
    setState(() => searching = true);
    await _load(() async {
      final found = await api.search(q);
      if (number != searchNumber) return;
      results = found;
      query = q;
    });
    if (mounted && number == searchNumber) setState(() => searching = false);
  }

  /// Search as you type, once you pause.
  void onTyping(String text) {
    typing?.cancel();
    final length = text.trim().length;
    if (length == 1) return;
    typing = Timer(const Duration(milliseconds: 450), () => runSearch(text));
  }

  void clearSearch() {
    searchController.clear();
    runSearch('');
  }

  /// Esc leaves the search field, then the results. Ctrl+F goes to the search field.
  KeyEventResult onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.keyF && HardwareKeyboard.instance.isControlPressed) {
      searchFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
    if (searchFocus.hasFocus) {
      pageFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (results == null) return KeyEventResult.ignored;
    clearSearch();
    return KeyEventResult.handled;
  }

  void toast(String text) {
    if (mounted) getToast(context, text);
  }

  /// Shows the new order at once and sends it after a short pause, so several key presses make one request.
  void reorder(List<String> keys) {
    setState(() => newOrder = keys);
    orderTimer?.cancel();
    final api = this.api;
    orderTimer = Timer(const Duration(milliseconds: 500), () async {
      try {
        // Only these are titles the server can move.
        await api.setOrder(keys.where(RegExp(r'^((s|m)\d+|other)$').hasMatch).toList());
      } catch (e) {
        toast("Couldn't change the order: ${errorText(e)}");
      }
      // qBittorrent takes a moment to renumber its line; the old order would flash back.
      await Future.delayed(const Duration(milliseconds: 1500));
      if (!mounted) return;
      await refreshQueue();
      // Unless it was changed again meanwhile.
      if (mounted && identical(newOrder, keys)) setState(() => newOrder = null);
    });
  }

  Future<void> act(Future<void> Function() action, String done) async {
    try {
      await action();
      toast(done);
      await refreshQueue();
    } catch (e) {
      toast(errorText(e));
    }
  }

  /// Tap on a "Coming up" episode: search the trackers for it (and any other aired, missing episode of that season).
  Future<void> searchUpcoming(Map<String, dynamic> u) async {
    final air = DateTime.tryParse(u['air'] ?? '')?.toLocal();
    if (u['have'] == true) return toast('${u['ep']} is already downloaded');
    if (air != null && air.isAfter(DateTime.now())) {
      return toast("${u['ep']} isn't out yet. It downloads automatically once it airs.");
    }
    final id = u['seriesId'];
    if (id is! int) {
      // Older dashboard without seriesId: show the title's search result instead.
      searchController.text = u['title'] ?? '';
      return runSearch(searchController.text);
    }
    var found = 0;
    await act(
        () async =>
            found = ((await api.missing('show', id, season: u['season'] as int?))['episodes'] as num? ?? 0).toInt(),
        'Searching for ${u['title']} ${u['ep']}');
    if (found == 0) toast('No release found to search for yet. Try again later.');
  }

  /// How many downloads run at the same time.
  Future<void> setActiveDownloads() async {
    var n = (pause?['active'] as num?)?.toInt() ?? 3;
    final result = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Downloads at once'),
          content: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(onPressed: n > 1 ? () => setLocal(() => n--) : null, icon: const Icon(Icons.remove)),
              Text('$n', style: Theme.of(context).textTheme.headlineSmall),
              IconButton(onPressed: n < 30 ? () => setLocal(() => n++) : null, icon: const AppIcon(AppGlyph.plus)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, n), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (result == null) return;
    await act(() async => pause = await api.setActive(result), '$result downloads at once');
  }

  Future<void> openDashboard() async {
    final base = ref.read(delugeUrlProvider);
    if (base.isEmpty) return editUrl();
    await openLink('$base/#find', 'the dashboard');
  }

  /// In a browser panel over JellyView where the platform has one (a Chrome Custom Tab on Android).
  Future<void> openLink(String url, String name) async {
    final uri = Uri.tryParse(url);
    var opened = false;
    try {
      opened = uri != null && await launcher.launchUrl(uri, mode: launcher.LaunchMode.inAppBrowserView);
    } catch (_) {}
    if (!opened) toast("Couldn't open $name.");
  }

  /// Opens one of the tab's pages, then catches up with whatever was changed there.
  Future<void> openPage(Future<void> Function(BuildContext context) open) async {
    await open(context);
    if (mounted) await refresh();
  }

  Future<void> editUrl() async {
    final home = TextEditingController(text: ref.read(delugeUrlProvider));
    final away = TextEditingController(text: ref.read(delugeAwayUrlProvider));
    String? awayError;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          void save() {
            if (!saveDelugeAwayUrl(ref, away.text)) {
              return setState(() => awayError = 'This address has to start with https://');
            }
            saveDelugeUrl(ref, home.text);
            Navigator.pop(context, true);
          }

          return AlertDialog(
            scrollable: true,
            title: const Text('Media server address'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 16,
              children: [
                TextField(
                  controller: home,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'At home or on Tailscale',
                    hintText: 'https://wehavedelugeathome.<tailnet>.ts.net',
                    helperText: 'With https, your Jellyfin sign-in is shared with it to track the shows you like.',
                    helperMaxLines: 2,
                  ),
                ),
                TextField(
                  controller: away,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  onSubmitted: (_) => save(),
                  decoration: InputDecoration(
                    labelText: 'Away, without Tailscale (optional)',
                    helperText: 'Your Jellyfin sign-in is sent to this address, so only enter your own.',
                    helperMaxLines: 2,
                    errorText: awayError,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              FilledButton(onPressed: save, child: const Text('Save')),
            ],
          );
        },
      ),
    );
    home.dispose();
    away.dispose();
    if (saved == true) await refresh();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(delugeUrlProvider, (_, __) => refresh());
    final padding = AdaptiveLayout.adaptivePadding(context);
    final theme = Theme.of(context);

    final paused = pause?['paused'] == true;
    final pauseLabel = paused ? 'Resume all' : 'Pause all';
    final pauseIcon = AppIcon(paused ? AppGlyph.play : AppGlyph.pause, size: 18);
    void togglePause() =>
        act(() async => pause = await api.setPaused(!paused), paused ? 'Downloads resumed' : 'Downloads paused');

    final header = Row(
      spacing: 8,
      children: [
        Expanded(
          child: SearchBar(
            controller: searchController,
            focusNode: searchFocus,
            hintText: 'Movie or show name',
            leading: const AppIcon(AppGlyph.search),
            textInputAction: TextInputAction.search,
            onChanged: onTyping,
            onSubmitted: runSearch,
            trailing: [
              if (searching)
                const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
              else if (results != null)
                IconButton(
                  tooltip: 'Clear',
                  onPressed: clearSearch,
                  icon: const AppIcon(AppGlyph.close),
                ),
            ],
          ),
        ),
        if (pause != null && (pause!['paused'] == true || (pause!['unfinished'] ?? 0) > 0))
          IconButton(tooltip: pauseLabel, onPressed: togglePause, icon: pauseIcon),
        PopupMenuButton<String>(
          useRootNavigator: true,
          tooltip: 'More',
          icon: const AppIcon(AppGlyph.more),
          onSelected: (choice) => switch (choice) {
            'upcoming' => openPage(GetUpcomingScreen.open),
            'added' => openPage(GetAddedScreen.open),
            'manage' => openPage(GetLibraryScreen.open),
            'active' => setActiveDownloads(),
            'dashboard' => openDashboard(),
            _ => openLink(links[choice]!, choice),
          },
          itemBuilder: (context) => [
            const PopupMenuItem(value: 'upcoming', child: Text('Upcoming')),
            const PopupMenuItem(value: 'added', child: Text('Added recently')),
            const PopupMenuItem(value: 'manage', child: Text('Manage library (tracking, upgrades, subtitles, delete)')),
            const PopupMenuItem(value: 'active', child: Text('Downloads at once')),
            const PopupMenuDivider(),
            const PopupMenuItem(value: 'dashboard', child: Text('Open the full dashboard')),
            for (final name in links.keys) PopupMenuItem(value: name, child: Text('Open $name')),
          ],
        ),
        IconButton(tooltip: 'Media server address', onPressed: editUrl, icon: const AppIcon(AppGlyph.gear)),
      ],
    );

    final active = pause?['active'];
    final free = library?['free'], total = library?['total'];
    final main = <Widget>[
      if (error != null) _ErrorCard(message: error!, onRetry: refresh, onEdit: editUrl),
      const DriveAlert(),
      if (results != null) ...[
        GetHeading('Results for “$query”', note: results!.isEmpty ? null : plural(results!.length, 'match', 'matches')),
        if (results!.isEmpty) GetEmpty('Nothing found for “$query”. Try the original title or fewer words.'),
        for (final r in results!)
          ResultRow(
            key: ValueKey('${r['kind']} ${r['id']}'),
            item: r,
            api: api,
            free: library?['free'] as num?,
            onDone: () {
              refreshQueue();
              loadLibrary();
            },
          ),
      ] else ...[
        GetHeading(
          'Downloading',
          action: active is num
              ? TextButton(
                  onPressed: setActiveDownloads,
                  child: Text('At once: $active', semanticsLabel: 'Downloads at once: $active'))
              : null,
        ),
        if (updated != null) ...[
          Text(
              '${queueSummary(queue, paused: paused)} · '
              'Updated ${TimeOfDay.fromDateTime(updated!).format(context)}',
              style: mutedStyle(context)),
          const SizedBox(height: 12),
        ],
        DownloadsList(
          groups: groupsOf(queue, newOrder),
          api: api,
          act: act,
          onReorder: reorder,
          keyboardReorder: AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad,
        ),
        const SizedBox(height: 16),
        if (library != null) LibrariesPanel(library: library!, onOpenLibrary: () => openPage(GetLibraryScreen.open)),
      ],
    ];

    final side = <Widget>[
      GetHeading('Coming up',
          action: TextButton(onPressed: () => openPage(GetUpcomingScreen.open), child: const Text('Full schedule'))),
      if (upcoming.isEmpty) const GetEmpty('No tracked show has an episode this week.'),
      for (final u in upcoming) upcomingRow(u),
      const SizedBox(height: 16),
      GetHeading('Added recently',
          action: TextButton(onPressed: () => openPage(GetAddedScreen.open), child: const Text('View all'))),
      if (recent.isEmpty) const GetEmpty('Finished downloads appear here.'),
      for (final r in recent) recentRow(context, r),
    ];

    return Focus(
      focusNode: pageFocus,
      onKeyEvent: onKey,
      child: Scaffold(
        backgroundColor: theme.colorScheme.surface,
        body: PullToRefresh(
          onRefresh: refresh,
          child: (context) => CustomScrollView(
            controller: AdaptiveLayout.scrollOf(context, HomeTabs.get),
            slivers: [
              const DefaultSliverTopBadding(),
              SliverPadding(
                // Above the tab bar DefaultSliverTopBadding adds nothing, so clear the status bar here.
                padding: padding.copyWith(
                    top: 16 + (usesBottomNav(context) ? MediaQuery.paddingOf(context).top : 0), bottom: 16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      if (free is num && total is num && total > 0)
                        Text('${gb(free)} free of ${gb(total)}',
                            textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
                      header,
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: padding,
                sliver: SliverToBoxAdapter(
                  child: GetColumns(main: main, side: side),
                ),
              ),
              const DefaultSliverBottomPadding(),
            ],
          ),
        ),
      ),
    );
  }

  Widget upcomingRow(Map<String, dynamic> u) {
    final air = parseDate(u['air']);
    return GetRow(
      poster: u['poster'],
      title: '${u['title'] ?? ''}',
      detail: [u['ep'], u['name']].where((s) => s != null && s != '').join(' · '),
      onTap: () => searchUpcoming(u),
      end: air == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(shortDate(air), style: Theme.of(context).textTheme.labelLarge),
                Text(TimeOfDay.fromDateTime(air).format(context), style: mutedStyle(context)),
              ],
            ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onEdit;
  const _ErrorCard({required this.message, required this.onRetry, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: FladderTheme.smallShape.borderRadius,
      ),
      child: Row(
        spacing: 12,
        children: [
          Icon(IconsaxPlusLinear.cloud_cross, color: theme.colorScheme.onSurfaceVariant),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text("Can't reach the media server", style: theme.textTheme.titleMedium),
                Text('Check Tailscale is on. $message',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
          TextButton(onPressed: onEdit, child: const Text('Address')),
          FilledButton.tonal(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}
