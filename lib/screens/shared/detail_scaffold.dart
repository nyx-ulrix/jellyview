import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:palette_generator_master/palette_generator_master.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/images_models.dart';
import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/sync/sync_provider_helpers.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/providers/window_title_provider.dart';
import 'package:fladder/routes/auto_router.gr.dart';
import 'package:fladder/screens/syncing/sync_button.dart';
import 'package:fladder/shaders/fade_edges.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/fladder_image.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/util/refresh_state.dart';
import 'package:fladder/util/router_extension.dart';
import 'package:fladder/widgets/navigation_scaffold/components/settings_user_icon.dart';
import 'package:fladder/widgets/shared/app_icon.dart';
import 'package:fladder/widgets/shared/item_actions.dart';
import 'package:fladder/widgets/shared/modal_bottom_sheet.dart';
import 'package:fladder/widgets/shared/pull_to_refresh.dart';
import 'package:fladder/widgets/shared/theme_overwrite.dart';

Future<Color?> getDominantColor(ImageProvider imageProvider) async {
  final paletteGenerator = await PaletteGeneratorMaster.fromImageProvider(
    ResizeImage(imageProvider, width: 64, height: 64, policy: ResizeImagePolicy.fit),
    size: const Size(16, 16),
    maximumColorCount: 3,
  );

  return paletteGenerator.dominantColor?.color ?? paletteGenerator.vibrantColor?.color;
}

class DetailScaffold extends ConsumerStatefulWidget {
  final String label;
  final String? windowTitle;
  final ItemBaseModel? item;
  final List<ItemAction>? Function(BuildContext context)? actions;
  final Color? backgroundColor;
  final ImagesData? backDrops;
  final List<Widget> Function(BuildContext context, EdgeInsets padding) content;
  final Future<void> Function()? onRefresh;
  final bool posterFillsContent;
  final Color? dominantColor;
  const DetailScaffold({
    required this.label,
    this.windowTitle,
    this.item,
    this.actions,
    this.backgroundColor,
    required this.content,
    this.backDrops,
    this.onRefresh,
    this.posterFillsContent = false,
    this.dominantColor,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _DetailScaffoldState();
}

class _DetailScaffoldState extends ConsumerState<DetailScaffold> {
  late ItemBaseModel? item = widget.item;
  List<ImageData>? lastImages;
  ImageData? backgroundImage;
  Color? dominantColor;
  final ScrollController _scrollController = ScrollController();

  /// Colours already worked out, by picture: a page opened again has its colour from the first frame.
  // ponytail: never emptied, one small entry per title opened
  static final _colors = <String, Color>{};
  String? _colorKey;

  WindowTitleNotifier? _windowTitleNotifier;

  void _pushTitle() {
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? false;
    if (!isCurrent) return;

    final newTitle = widget.windowTitle ?? widget.item?.windowTitle(context.localized) ?? widget.label;
    if (newTitle.isNotEmpty) {
      ref.read(windowTitleProvider.notifier).updateTitle(this, newTitle);
    }
  }

  @override
  void initState() {
    super.initState();
    dominantColor = widget.dominantColor;
    if (dominantColor == null && ref.read(clientSettingsProvider).deriveColorsFromItem) {
      dominantColor = _colors[_colorImage?.colorKey];
    }
  }

  ImageData? get _colorImage => widget.item?.getPosters?.primary ?? widget.item?.getPosters?.logo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _windowTitleNotifier = ref.read(windowTitleProvider.notifier);
    _pushTitle();
  }

  @override
  void dispose() {
    _windowTitleNotifier?.removeTitle(this);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant DetailScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    _pushTitle();
    updateImage();
    _updateDominantColor();
    if (widget.backDrops != oldWidget.backDrops) {
      lastImages = widget.backDrops?.backDrop;
      _keepOrPickBackdrop();
    }
    if (widget.item != null && widget.item?.id != item?.id) {
      item = widget.item;
    }
  }

  /// Refreshing the page keeps its picture; a new one is only picked when the old one is gone.
  void _keepOrPickBackdrop() {
    if (widget.backDrops?.backDrop?.contains(backgroundImage) == true) return;
    backgroundImage = widget.backDrops?.randomBackDrop;
  }

  void updateImage() {
    if (lastImages == null) {
      lastImages = widget.backDrops?.backDrop;
      backgroundImage = widget.backDrops?.randomBackDrop;
    }
  }

  Future<void> _updateDominantColor() async {
    if (widget.dominantColor != null) {
      setState(() {
        dominantColor = widget.dominantColor;
      });
      return;
    }
    if (!ref.read(clientSettingsProvider.select((value) => value.deriveColorsFromItem))) {
      return;
    }
    final newImage = _colorImage;
    if (newImage == null || newImage.colorKey == _colorKey) return;
    final key = _colorKey = newImage.colorKey;

    final newColor = _colors[key] ?? await getDominantColor(newImage.imageProvider);
    if (newColor != null) _colors[key] = newColor;
    // Not while the page is still sliding in: a new colour rebuilds all of it.
    while (mounted && ModalRoute.of(context)?.animation?.isCompleted == false) {
      await Future.delayed(const Duration(milliseconds: 50));
    }

    if (!mounted || key != _colorKey || newColor == dominantColor) {
      return;
    }

    setState(() {
      dominantColor = newColor;
    });
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final horizontalBasePadding = size.width / 25;
    final safeArea = MediaQuery.paddingOf(context);
    final minHeight = 450.0.clamp(0, size.height).toDouble();
    final maxHeight = size.height - 10;
    // The artwork fills a tall area on an upright phone: use the portrait poster there instead of
    // cropping a landscape backdrop down to a sliver. Wide screens / landscape keep the backdrop.
    final heroArt = size.height > size.width ? (widget.backDrops?.primary ?? backgroundImage) : backgroundImage;
    final sideBarPadding = AdaptiveLayout.of(context).sideBarWidth;
    final topBarPadding = AdaptiveLayout.of(context).topBarHeight;
    final directionalSidePadding = EdgeInsetsDirectional.only(start: sideBarPadding);
    final horizontalPadding = 16.0;
    final contentPadding = EdgeInsets.only(
      left: isRtl ? horizontalBasePadding : sideBarPadding + horizontalPadding + safeArea.left,
      right: isRtl ? sideBarPadding + horizontalPadding + safeArea.right : horizontalBasePadding,
    );
    final topRowPadding = safeArea
        .add(directionalSidePadding.resolve(Directionality.of(context)))
        .add(EdgeInsets.only(top: topBarPadding))
        .add(EdgeInsets.symmetric(horizontal: horizontalPadding, vertical: 12));

    return ThemeOverwrite(
      color: dominantColor,
      child: (context) => PullToRefresh(
        serverUpdateItemId: widget.item?.id,
        onRefresh: () async {
          await widget.onRefresh?.call();
          if (mounted) {
            setState(() {
              _keepOrPickBackdrop();
            });
          }
        },
        refreshOnStart: true,
        child: (context) => Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          extendBodyBehindAppBar: true,
          body: Stack(
            children: [
              // Below the artwork: a blurred copy of it that fades in as you scroll, so the page keeps its colour.
              if (backgroundImage != null)
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _scrollController,
                      builder: (context, child) => Opacity(
                        opacity: _scrollController.hasClients
                            ? (_scrollController.offset / (maxHeight * 0.75)).clamp(0.0, 1.0)
                            : 0,
                        child: child,
                      ),
                      child: RepaintBoundary(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            // BlurHash: already blurred, so nothing is re-blurred per scroll frame.
                            FladderImage(image: backgroundImage, fit: BoxFit.cover, blurOnly: true),
                            ColoredBox(color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.8)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              AnimatedBuilder(
                animation: _scrollController,
                builder: (context, child) => Transform.translate(
                  offset: Offset(0, _scrollController.hasClients ? -_scrollController.offset : 0),
                  child: RepaintBoundary(child: child),
                ),
                child: Stack(
                  children: [
                    SizedBox(
                      height: maxHeight,
                      width: size.width,
                      child: FladderImage(
                        image: heroArt,
                        blurOnly: !widget.posterFillsContent,
                      ),
                    ),
                    if (backgroundImage != null && !widget.posterFillsContent)
                      Align(
                        alignment: Alignment.topCenter,
                        child: Padding(
                          padding: EdgeInsetsDirectional.only(
                            top: topBarPadding / 1.5,
                          ),
                          child: RepaintBoundary(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minWidth: double.infinity,
                                minHeight: minHeight - 22,
                                maxHeight: maxHeight.clamp(minHeight, 2500) - (20 + topBarPadding),
                              ),
                              child: FadeEdges(
                                topFade: topBarPadding > 0 ? 0.1 : 0.0,
                                bottomFade: 0.2,
                                child: FladderImage(
                                  image: heroArt,
                                  fit: BoxFit.cover,
                                  alignment: Alignment.topCenter,
                                  disableBlur: true,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Container(
                      width: double.infinity,
                      height: maxHeight + 10,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: widget.posterFillsContent
                              ? [
                                  Theme.of(context).colorScheme.surface.withValues(alpha: 0),
                                  Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
                                  Theme.of(context).colorScheme.surface.withValues(alpha: 1),
                                ]
                              : [
                                  Theme.of(context).colorScheme.surface.withValues(alpha: 0),
                                  Theme.of(context).colorScheme.surface.withValues(alpha: 0.10),
                                  Theme.of(context).colorScheme.surface.withValues(alpha: 0.6),
                                  Theme.of(context).colorScheme.surface.withValues(alpha: 0.85),
                                  Theme.of(context).colorScheme.surface,
                                ],
                        ),
                      ),
                    ),
                    Container(
                      height: size.height,
                      width: size.width,
                      color: widget.backgroundColor,
                    ),
                  ],
                ),
              ),
              FocusScope(
                autofocus: true,
                child: CustomScrollView(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  scrollCacheExtent: ScrollCacheExtent.pixels(size.height),
                  slivers: [
                    ..._slivers(widget.content(context, contentPadding)),
                    SliverToBoxAdapter(child: SizedBox(height: 64 + safeArea.bottom)),
                  ],
                ),
              ),
              // Scrim that fades in as the page scrolls so content never runs behind the top buttons.
              if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _scrollController,
                      builder: (context, _) {
                        // Always some shade, so the buttons stay visible over a bright picture.
                        final scrolled =
                            _scrollController.hasClients ? (_scrollController.offset / 200).clamp(0.0, 1.0) : 0.0;
                        final surface = Theme.of(context).colorScheme.surface;
                        double shade(double resting) => resting + (1 - resting) * scrolled;
                        return Container(
                          height: topRowPadding.resolve(Directionality.of(context)).top + 120,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: const [0, 0.55, 1],
                              colors: [
                                surface.withValues(alpha: shade(0.75)),
                                surface.withValues(alpha: shade(0.5)),
                                surface.withValues(alpha: 0),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              //Top row buttons
              if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad)
                IconTheme(
                  data: IconThemeData(color: Theme.of(context).colorScheme.onSurface),
                  child: Padding(
                    padding: topRowPadding,
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                          onPressed: () => context.router.popBack(),
                          icon: Padding(
                            padding:
                                EdgeInsets.all(AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer ? 0 : 4),
                            child: const BackButtonIcon(),
                          ),
                        ),
                        const Spacer(),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 250),
                          child: Container(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (item != null) ...[
                                  ref.watch(syncedItemProvider(item)).when(
                                        error: (error, stackTrace) => const SizedBox.shrink(),
                                        data: (stored) {
                                          // A download that was cancelled or failed keeps its record but has no
                                          // file and no task: offer Download again (it reuses the record) instead
                                          // of a "Not Found" panel with no way to restart it.
                                          final stream = ref.watch(downloadTasksProvider(item!.id));
                                          final stale = stored != null &&
                                              stored.hasVideoFile &&
                                              !stored.videoFile.existsSync() &&
                                              (stream.task == null || stream.status.isFinalState);
                                          final syncedItem = stale ? null : stored;
                                          if (syncedItem == null &&
                                              ref.read(userProvider.select(
                                                (value) => value?.canDownload ?? false,
                                              )) &&
                                              item?.syncAble == true) {
                                            return IconButton(
                                              tooltip: 'Download',
                                              onPressed: () =>
                                                  ref.read(syncProvider.notifier).addSyncItem(context, item!),
                                              icon: const AppIcon(
                                                AppGlyph.download,
                                              ),
                                            );
                                          } else if (syncedItem != null) {
                                            return IconButton(
                                              tooltip: 'Download options',
                                              onPressed: () => onDownloadIcon(context, ref, syncedItem),
                                              icon: SyncButton(item: item!, syncedItem: syncedItem),
                                            );
                                          }
                                          return const SizedBox.shrink();
                                        },
                                        loading: () => const SizedBox.shrink(),
                                      ),
                                  Builder(
                                    builder: (context) {
                                      final newActions = widget.actions?.call(context);
                                      if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer) {
                                        return PopupMenuButton(
                                          useRootNavigator: true,
                                          tooltip: context.localized.moreOptions,
                                          enabled: newActions?.isNotEmpty == true,
                                          icon: Icon(
                                            item!.type.icon,
                                            color: Theme.of(context).colorScheme.onSurface,
                                          ),
                                          itemBuilder: (context) => newActions?.popupMenuItems(useIcons: true) ?? [],
                                        );
                                      } else {
                                        return IconButton(
                                          onPressed: () => showBottomSheetPill(
                                            context: context,
                                            content: (context, scrollController) => ListView(
                                              controller: scrollController,
                                              shrinkWrap: true,
                                              children: newActions?.listTileItems(context, useIcons: true) ?? [],
                                            ),
                                          ),
                                          icon: Icon(
                                            item!.type.icon,
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                ],
                                if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer)
                                  Tooltip(
                                    message: context.localized.refresh,
                                    child: IconButton(
                                      onPressed: () => context.refreshData(),
                                      icon: const Icon(IconsaxPlusLinear.refresh),
                                    ),
                                  ),
                                if (AdaptiveLayout.layoutModeOf(context) == LayoutMode.single ||
                                    AdaptiveLayout.viewSizeOf(context) == ViewSize.phone)
                                  Container(
                                    margin: const EdgeInsets.symmetric(horizontal: 6),
                                    child: const SizedBox(
                                      height: 30,
                                      width: 30,
                                      child: SettingsUserIcon(),
                                    ),
                                  ),
                                if (AdaptiveLayout.layoutModeOf(context) == LayoutMode.single)
                                  Tooltip(
                                      message: context.localized.home,
                                      child: IconButton(
                                        onPressed: () => context.navigateTo(const DashboardRoute()),
                                        icon: const Icon(IconsaxPlusLinear.home),
                                      )),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Page content that is a sliver itself, for a list too long to build at once. Everything else is an ordinary widget.
class SliverContent extends StatelessWidget {
  final Widget sliver;
  const SliverContent(this.sliver, {super.key});

  @override
  Widget build(BuildContext context) => sliver;
}

extension on ImageData {
  String get colorKey => key.isEmpty ? path : key;
}

List<Widget> _slivers(List<Widget> content) {
  final slivers = <Widget>[];
  var widgets = <Widget>[];
  void flush() {
    if (widgets.isNotEmpty) slivers.add(SliverList.list(children: widgets));
    widgets = [];
  }

  for (final child in content) {
    if (child is SliverContent) {
      flush();
      slivers.add(child);
    } else {
      widgets.add(_KeepAlive(child));
    }
  }
  flush();
  return slivers;
}

class _KeepAlive extends StatefulWidget {
  final Widget child;
  const _KeepAlive(this.child);

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
