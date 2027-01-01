import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:async/async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:volume_controller/volume_controller.dart';

import 'package:fladder/theme.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/media_segments_model.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/media_playback_model.dart';
import 'package:fladder/models/playback/offline_playback_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/models/settings/video_player_settings.dart';
import 'package:fladder/providers/pip_provider.dart';
import 'package:fladder/providers/settings/client_settings_provider.dart';
import 'package:fladder/providers/settings/video_player_settings_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/screens/shared/default_title_bar.dart';
import 'package:fladder/screens/shared/media/components/item_logo.dart';
import 'package:fladder/screens/video_player/components/mini_viewer_controls.dart';
import 'package:fladder/screens/video_player/components/video_playback_information.dart';
import 'package:fladder/screens/video_player/components/video_player_brightness_indicator.dart';
import 'package:fladder/screens/video_player/components/video_player_controls_extras.dart';
import 'package:fladder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:fladder/screens/video_player/components/video_player_quality_controls.dart';
import 'package:fladder/screens/video_player/components/video_player_screenshot_indicator.dart';
import 'package:fladder/screens/video_player/components/video_player_seek_indicator.dart';
import 'package:fladder/screens/video_player/components/video_player_speed_indicator.dart';
import 'package:fladder/screens/video_player/components/video_player_subtitle_offset_indicator.dart';
import 'package:fladder/screens/video_player/components/video_player_volume_indicator.dart';
import 'package:fladder/screens/video_player/components/video_progress_bar.dart';
import 'package:fladder/screens/video_player/components/video_volume_slider.dart';
import 'package:fladder/screens/video_player/video_shortcuts.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/auto_skip_countdown.dart';
import 'package:fladder/util/duration_extensions.dart';
import 'package:fladder/util/input_handler.dart';
import 'package:fladder/util/list_padding.dart';
import 'package:fladder/util/streams_selection.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/util/string_extensions.dart';
import 'package:fladder/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:fladder/widgets/shared/app_icon.dart';
import 'package:fladder/wrappers/pip_manager.dart';

class DesktopControls extends ConsumerStatefulWidget {
  final bool nextUpVisible;

  const DesktopControls({this.nextUpVisible = false, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _DesktopControlsState();
}

class _DesktopControlsState extends ConsumerState<DesktopControls> {
  final GlobalKey _bottomControlsKey = GlobalKey();

  late final initInputDevice = AdaptiveLayout.inputDeviceOf(context);

  late RestartableTimer timer = RestartableTimer(
    const Duration(seconds: 5),
    () => mounted ? toggleOverlay(value: false) : null,
  );

  double? previousVolume;

  final fadeDuration = const Duration(milliseconds: 350);
  bool showOverlay = true;

  /// The bars have finished fading out.
  bool _barsHidden = false;
  MediaPlaybackModel? _barPlayback;

  /// What the bottom bar shows. While nobody sees it, it isn't redrawn every second: only for what can change its
  /// height, on which the skip button rests, and for the video starting, which opens the frame preview.
  MediaPlaybackModel _playbackForBar(MediaPlaybackModel next) {
    final shown = _barPlayback;
    if (_barsHidden &&
        shown != null &&
        shown.duration == next.duration &&
        shown.buffering == next.buffering &&
        shown.position.inMinutes == next.position.inMinutes &&
        (shown.position > Duration.zero) == (next.position > Duration.zero)) {
      return shown;
    }
    return _barPlayback = next;
  }

  bool wasPlaying = false;
  SystemUiMode? _currentSystemUiMode;

  bool _speedBoostActive = false;
  double? _originalSpeed;

  Offset? _doubleTapPosition;
  (DateTime, Offset)? _lastTap;

  /// A tap just showed the bars: until a second one can no longer follow, they let it through to seek.
  Timer? _barsSettling;

  final SeekIndicatorController _seekController = SeekIndicatorController();

  late final double topPadding = MediaQuery.of(context).viewPadding.top;
  late final double bottomPadding = MediaQuery.of(context).viewPadding.bottom;

  EdgeInsets _stablePadding = EdgeInsets.zero;
  Orientation? _stablePaddingOrientation;

  String? _vDragSide;
  double? _vDragStartValue;
  double? _vDragLastValue;

  int? _lastSelectedSubtitleIndex;

  double _hDragRemainder = 0;

  final AutoSkipCountdown _autoSkip = AutoSkipCountdown();

  // Listens globally so that input on sheets and dialogs above the player counts too.
  void _onAnyPointer(PointerEvent event) {
    if (event is PointerDownEvent || event is PointerHoverEvent || event is PointerSignalEvent) _autoSkip.decline();
  }

  bool _onAnyKey(KeyEvent event) {
    if (event is KeyDownEvent) _autoSkip.decline();
    return false;
  }

  @override
  void initState() {
    super.initState();
    timer.reset();
    _lastSelectedSubtitleIndex = null;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onAnyPointer);
    HardwareKeyboard.instance.addHandler(_onAnyKey);
    WidgetsBinding.instance.addPostFrameCallback((_) => _noticeIfOffline(ref.read(playBackModel)));
  }

  String? _offlineNoticeFor;

  bool _showOfflineNotice = false;

  /// Small floating pill when the video plays from a local download rather than the server. Drawn inside the
  /// player (the route has no Scaffold, so a SnackBar would land behind it).
  void _noticeIfOffline(PlaybackModel? model) {
    if (!mounted || model is! OfflinePlaybackModel || _offlineNoticeFor == model.item.id) return;
    _offlineNoticeFor = model.item.id;
    setState(() => _showOfflineNotice = true);
    Future.delayed(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _showOfflineNotice = false);
    });
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onAnyPointer);
    HardwareKeyboard.instance.removeHandler(_onAnyKey);
    _autoSkip.cancel();
    _barsSettling?.cancel();
    _deactivateSpeedBoost();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(playBackModel, (_, next) => _noticeIfOffline(next));
    final isInPip = ref.watch(pipStateProvider).asData?.value ?? false;
    final player = ref.watch(videoPlayerProvider);
    if (isInPip) {
      // Keep only the subtitle widget so it's captured in the PiP frame.
      final pipSubtitleWidget = player.subtitleWidget(false, controlsKey: _bottomControlsKey);
      return Stack(
        children: [
          if (pipSubtitleWidget != null) Positioned.fill(child: pipSubtitleWidget),
          if (pipIsDesktopWindow) ...[
            Positioned.fill(child: MiniViewerControls(onClose: closePlayer)),
            Align(alignment: Alignment.centerRight, child: skipButton(context)),
          ],
        ],
      );
    }
    final subtitleWidget = player.subtitleWidget(showOverlay && !widget.nextUpVisible, controlsKey: _bottomControlsKey);
    final isDesktop = AdaptiveLayout.of(context).isDesktop || kIsWeb;
    final speedBoostEnabled = ref.watch(videoPlayerSettingsProvider.select((value) => value.enableSpeedBoost));
    final swipes = initInputDevice != InputDevice.dPad;

    return MediaQuery(
      data: _stableMediaQuery(context),
      child: Listener(
        onPointerSignal: setVolume,
        child: InputHandler(
          autoFocus: true,
          keyMap: videoShortcuts(ref),
          keyMapResult: _onKey,
          onKeyEvent: isDesktop && speedBoostEnabled
              ? (node, event) {
                  if (event.logicalKey == LogicalKeyboardKey.space) {
                    return _handleSpacebarEvent(event);
                  }
                  return KeyEventResult.ignored;
                }
              : null,
          child: PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop) {
                leavePlayer();
              }
            },
            child: MouseRegion(
              cursor: showOverlay ? SystemMouseCursors.basic : SystemMouseCursors.none,
              onExit: (event) => toggleOverlay(value: false),
              onEnter: (event) => toggleOverlay(value: true),
              onHover: AdaptiveLayout.of(context).isDesktop || kIsWeb ? (event) => toggleOverlay(value: true) : null,
              child: Stack(
                children: [
                  Positioned(
                    top: MediaQuery.paddingOf(context).top + 72,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 300),
                        opacity: _showOfflineNotice ? 1 : 0,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            decoration: ShapeDecoration(
                              color: Colors.black.withValues(alpha: 0.75),
                              shape: FladderTheme.buttonShape,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 8,
                              children: [
                                Icon(IconsaxPlusLinear.arrow_down_2,
                                    size: 18, color: Theme.of(context).colorScheme.primary),
                                const Text('Playing from downloads', style: TextStyle(color: Colors.white)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      ignoring: widget.nextUpVisible,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 250),
                        opacity: widget.nextUpVisible ? 0 : 1,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: SafeArea(
                                top: true,
                                bottom: false,
                                child: Listener(
                                  onPointerCancel: (_) => _deactivateSpeedBoost(),
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    // On a computer, fingers, pens and the touchpad swipe here; the mouse has its own below.
                                    supportedDevices: initInputDevice == InputDevice.pointer
                                        ? (PointerDeviceKind.values.toSet()..remove(PointerDeviceKind.mouse))
                                        : null,
                                    onTapUp: _handleTap,
                                    onLongPressStart: swipes ? _handleLongPressStart : null,
                                    onLongPressEnd: swipes ? _handleLongPressEnd : null,
                                    onVerticalDragStart: swipes ? _handleVerticalDragStart : null,
                                    onVerticalDragUpdate: swipes ? _handleVerticalDragUpdate : null,
                                    onVerticalDragEnd: swipes ? _handleVerticalDragEnd : null,
                                    onHorizontalDragUpdate: swipes ? _handleHorizontalDragUpdate : null,
                                    onHorizontalDragEnd: swipes ? (_) => _hDragRemainder = 0 : null,
                                    child: initInputDevice == InputDevice.pointer
                                        ? GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            supportedDevices: const {PointerDeviceKind.mouse},
                                            onDoubleTap: () => fullScreenHelper.toggleFullScreen(ref),
                                            //better play/pause handling on Desktop (works with dragging on click)
                                            onHorizontalDragDown: (_) => player.playOrPause(),
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                            if (AdaptiveLayout.of(context).isDesktop)
                              Consumer(builder: (context, ref, child) {
                                final playing = ref.watch(mediaPlaybackProvider.select((value) => value.playing));
                                final buffering = ref.watch(mediaPlaybackProvider.select((value) => value.buffering));
                                return playButton(playing, buffering);
                              }),
                            Column(
                              children: [
                                _fadeWithOverlay(topButtons(context)),
                                // Stays put when the controls fade out: their space is still laid out below it.
                                Expanded(
                                  child: Align(alignment: Alignment.bottomRight, child: skipButton(context)),
                                ),
                                _fadeWithOverlay(bottomButtons(context)),
                              ],
                            ),
                            VideoPlayerSeekIndicator(controller: _seekController),
                            const VideoPlayerVolumeIndicator(),
                            const VideoPlayerSubtitleOffsetIndicator(),
                            const VideoPlayerBrightnessIndicator(),
                            const VideoPlayerSpeedIndicator(),
                            const VideoPlayerScreenshotIndicator(),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // Keep the existing subtitle widget visible while Next-up hides the controls.
                  if (subtitleWidget != null) Positioned.fill(child: subtitleWidget),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fadeWithOverlay(Widget child) {
    return IgnorePointer(
      ignoring: !showOverlay || (_barsSettling?.isActive ?? false),
      child: AnimatedOpacity(
        duration: fadeDuration,
        opacity: showOverlay ? 1 : 0,
        onEnd: () => _barsHidden = !showOverlay,
        child: GestureDetector(
          onTap: initInputDevice == InputDevice.pointer ? null : () => toggleOverlay(),
          child: child,
        ),
      ),
    );
  }

  Widget skipButton(BuildContext context) {
    return Consumer(
      builder: (context, ref, child) {
        final itemId = ref.watch(playBackModel.select((value) => value?.item.id));
        final mediaSegments = ref.watch(playBackModel.select((value) => value?.mediaSegments));
        // Outside a segment the button is hidden, wherever the video is: no redraw every second.
        final position = ref.watch(mediaPlaybackProvider
            .select((value) => mediaSegments?.atPosition(value.position) == null ? null : value.position));
        final skippedSegments = ref.watch(mediaPlaybackProvider.select((value) => value.skippedSegments));
        final playing = ref.watch(mediaPlaybackProvider.select((value) => value.playing));
        final segment = position == null ? null : mediaSegments?.atPosition(position);
        final visibility = segment?.visibility(position!, force: showOverlay) ?? SegmentVisibility.hidden;
        final skipType =
            ref.watch(videoPlayerSettingsProvider.select((value) => value.segmentSkipSettings[segment?.type]));

        final segmentId = segment != null ? '${segment.type.name}_${segment.start.inMilliseconds}' : null;
        final wasSkipped = segmentId != null && skippedSegments.contains(segmentId);

        if (visibility != SegmentVisibility.hidden &&
            (skipType == SegmentSkip.skip || (skipType == SegmentSkip.skipOnce && !wasSkipped)) &&
            ref.read(videoPlayerProvider).lastState?.buffering == false) {
          skipToSegmentEnd(segment, segmentId);
        }
        _autoSkip.update(
          segmentId == null ? null : '$itemId/$segmentId',
          eligible:
              playing && !wasSkipped && visibility != SegmentVisibility.hidden && skipType == SegmentSkip.askToSkip,
          onSkip: () {
            if (mounted) skipToSegmentEnd(segment, segmentId);
          },
        );
        final isPhone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
        final safeArea = MediaQuery.paddingOf(context);
        return Padding(
          padding: EdgeInsets.only(
            left: safeArea.left + 16,
            right: safeArea.right + (isPhone ? 16 : 28),
            bottom: 8,
          ),
          child: SkipSegmentButton(
            segment: segment,
            skipType: skipType,
            visibility: visibility,
            pressedSkip: () => skipToSegmentEnd(segment, null),
            counting: _autoSkip.running,
          ),
        );
      },
    );
  }

  MediaQueryData _stableMediaQuery(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final current = mediaQuery.viewPadding;
    if (_stablePaddingOrientation != mediaQuery.orientation) {
      _stablePaddingOrientation = mediaQuery.orientation;
      _stablePadding = current;
    } else {
      _stablePadding = EdgeInsets.fromLTRB(
        math.max(_stablePadding.left, current.left),
        math.max(_stablePadding.top, current.top),
        math.max(_stablePadding.right, current.right),
        math.max(_stablePadding.bottom, current.bottom),
      );
    }
    return mediaQuery.copyWith(padding: _stablePadding, viewPadding: _stablePadding);
  }

  Widget playButton(bool playing, bool buffering) {
    return Align(
      alignment: Alignment.center,
      child: AnimatedScale(
        curve: Curves.easeInOutCubicEmphasized,
        scale: playing
            ? 0
            : buffering
                ? 0
                : 1,
        duration: const Duration(milliseconds: 250),
        child: IconButton(
          onPressed: () => ref.read(videoPlayerProvider).play(),
          tooltip: "Resume video",
          icon: const HollowPlayIcon(size: 72),
        ),
      ),
    );
  }

  /// Phones and tablets: slim bars over a light fade, so the video stays visible behind them.
  bool get _compact => !AdaptiveLayout.of(context).isDesktop;

  /// With the light fade, a dark edge is what keeps white text and icons readable over a white picture.
  List<Shadow>? get _edge => _compact ? List.filled(2, const Shadow(blurRadius: 4)) : null;

  /// Previous, next and both seek buttons.
  double get _sideIconSize => _compact || AdaptiveLayout.viewSizeOf(context) == ViewSize.phone ? 24 : 30;

  /// Fits the seconds inside the seek arrow.
  TextStyle? get _seekLabelStyle => Theme.of(context)
      .textTheme
      .bodySmall
      ?.copyWith(fontSize: _sideIconSize * 0.375, fontWeight: FontWeight.bold, height: 1, shadows: _edge);

  LinearGradient _barFade({required Alignment from, required Alignment to}) => LinearGradient(
        begin: from,
        end: to,
        stops: [0, _compact ? 0.5 : 0.8, 1],
        colors: [
          for (final alpha in _compact ? const [0.4, 0.25, 0.0] : const [0.85, 0.8, 0.0])
            Colors.black.withValues(alpha: alpha),
        ],
      );

  Widget topButtons(BuildContext context) {
    final currentItem = ref.watch(playBackModel.select((value) => value?.item));
    final maxHeight = _compact
        ? 56.0
        : 150.clamp(50, (MediaQuery.sizeOf(context).height * 0.25).clamp(51, double.maxFinite)).toDouble();
    final textTheme = Theme.of(context).textTheme;
    return Container(
      decoration: BoxDecoration(gradient: _barFade(from: Alignment.topCenter, to: Alignment.bottomCenter)),
      child: Padding(
        // The fade ends below the text, not behind it.
        padding: MediaQuery.paddingOf(context).copyWith(bottom: _compact ? 12 : 28, top: 0),
        child: Container(
          alignment: Alignment.topCenter,
          child: Column(
            children: [
              const Align(
                alignment: Alignment.topCenter,
                child: DefaultTitleBar(),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  spacing: 16,
                  mainAxisSize: MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Back arrow, top left: shrinks the video to the mini viewer, which has the close button.
                    IconButton(
                      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                      onPressed: leavePlayer,
                      icon: Icon(Icons.arrow_back_rounded, size: 26, shadows: _edge),
                    ),
                    if (currentItem != null)
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: maxHeight,
                                ),
                                child: ItemLogo(
                                  item: currentItem,
                                  imageAlignment: Alignment.topLeft,
                                  textStyle: (_compact ? textTheme.titleLarge : textTheme.headlineLarge)
                                      ?.copyWith(shadows: _edge),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget bottomButtons(BuildContext context) {
    return Consumer(builder: (context, ref, child) {
      final playing = ref.watch(mediaPlaybackProvider.select((state) => state.playing));
      final bitRateOptions = ref.watch(playBackModel.select((value) => value?.bitRateOptions));
      final size = MediaQuery.sizeOf(context);
      // Narrower, the full row of buttons runs into the middle ones.
      final isPhone = size.width < 720;
      final short = _compact || size.height < 420;
      return Container(
        key: _bottomControlsKey,
        decoration: BoxDecoration(gradient: _barFade(from: Alignment.bottomCenter, to: Alignment.topCenter)),
        child: Padding(
          padding: MediaQuery.paddingOf(context).copyWith(top: 0).add(
                EdgeInsets.symmetric(horizontal: isPhone ? 4 : 16)
                    .copyWith(top: short ? 8 : 36, bottom: short ? 0 : 12),
              ),
          child: IconTheme.merge(
            data: IconThemeData(shadows: _edge),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Consumer(
                    builder: (context, ref, child) {
                      return progressBar(ref.watch(mediaPlaybackProvider.select(_playbackForBar)));
                    },
                  ),
                ),
                if (!_compact) const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      flex: 2,
                      child: Row(
                        children: <Widget>[
                          IconButton(
                              tooltip: context.localized.moreOptions,
                              constraints:
                                  isPhone ? BoxConstraints(minWidth: size.width < 360 ? 32 : 48, minHeight: 48) : null,
                              style: isPhone
                                  ? IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap)
                                  : null,
                              padding: isPhone ? EdgeInsets.zero : null,
                              onPressed: () => showVideoPlayerOptions(context, () => minimizePlayer(context)),
                              icon: const AppIcon(AppGlyph.more)),
                          if (pipPlatformSupported &&
                              ((pipIsDesktopWindow && !isPhone) ||
                                  MediaQuery.orientationOf(context) == Orientation.landscape))
                            IconButton(
                              tooltip: context.localized.pictureInPictureTitle,
                              onPressed: () async {
                                final ok = await ref.read(pipManagerProvider).enter();
                                if (!ok && context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(context.localized.pictureInPictureNotSupported)),
                                  );
                                }
                              },
                              icon: const Icon(IconsaxPlusLinear.screenmirroring),
                            ),
                          if (!isPhone && AdaptiveLayout.layoutOf(context) == ViewSize.tablet) ...[
                            IconButton(
                              tooltip: context.localized.subtitles,
                              onPressed: () => showSubSelection(context),
                              icon: const Icon(IconsaxPlusLinear.subtitle),
                            ),
                            IconButton(
                              tooltip: context.localized.audio(1),
                              onPressed: () => showAudioSelection(context),
                              icon: const Icon(IconsaxPlusLinear.volume_high),
                            ),
                          ],
                          if (AdaptiveLayout.layoutOf(context) >= ViewSize.desktop) ...[
                            Flexible(
                              child: ElevatedButton.icon(
                                onPressed: () => showSubSelection(context),
                                icon: const Icon(IconsaxPlusLinear.subtitle),
                                label: Text(
                                  ref.watch(playBackModel.select((value) {
                                        final language = value?.mediaStreams?.currentSubStream?.language;
                                        return language?.isEmpty == true ? context.localized.off : language;
                                      }))?.capitalize() ??
                                      "",
                                  maxLines: 1,
                                ),
                              ),
                            ),
                            Flexible(
                              child: ElevatedButton.icon(
                                onPressed: () => showAudioSelection(context),
                                icon: const Icon(IconsaxPlusLinear.volume_high),
                                label: Text(
                                  ref.watch(playBackModel.select((value) {
                                        final language = value?.mediaStreams?.currentAudioStream?.language;
                                        return language?.isEmpty == true ? context.localized.off : language;
                                      }))?.capitalize() ??
                                      "",
                                  maxLines: 1,
                                ),
                              ),
                            )
                          ],
                        ].addInBetween(const SizedBox(
                          width: 4,
                        )),
                      ),
                    ),
                    previousButton,
                    seekBackwardButton(ref),
                    IconButton(
                      iconSize: isPhone || _compact ? 32 : 38,
                      onPressed: () {
                        ref.read(videoPlayerProvider).playOrPause();
                      },
                      icon: AppIcon(
                        playing ? AppGlyph.pause : AppGlyph.play,
                      ),
                    ),
                    seekForwardButton(ref),
                    nextVideoButton,
                    if (_compact || size.width >= 360)
                      Flexible(
                        flex: 2,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            const Spacer(),
                            if (_compact) const ChapterButton(iconOnly: true),
                            if (!isPhone &&
                                AdaptiveLayout.viewSizeOf(context) >= ViewSize.tablet &&
                                ref.read(videoPlayerProvider).hasPlayer) ...{
                              if (bitRateOptions?.isNotEmpty == true)
                                Tooltip(
                                  message: context.localized.qualityOptionsTitle,
                                  child: IconButton(
                                    onPressed: () => openQualityOptions(context),
                                    icon: const Icon(IconsaxPlusLinear.speedometer),
                                  ),
                                ),
                            },
                            if ((initInputDevice == InputDevice.pointer || AdaptiveLayout.of(context).isDesktop) &&
                                AdaptiveLayout.viewSizeOf(context) > ViewSize.phone) ...[
                              if (!isPhone)
                                VideoVolumeSlider(
                                  onChanged: () => resetTimer(),
                                ),
                              const FullScreenButton(),
                            ]
                          ].addInBetween(SizedBox(width: isPhone ? 0 : 8)),
                        ),
                      ),
                  ].addInBetween(SizedBox(width: isPhone ? 0 : 6)),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget progressBar(MediaPlaybackModel mediaPlayback) {
    return Consumer(
      builder: (context, ref, child) {
        final playbackModel = ref.watch(playBackModel);
        final item = playbackModel?.item;
        final endsAt = context.localized.endsAt(DateTime.now().add(Duration(
          milliseconds: (mediaPlayback.duration.inMilliseconds - mediaPlayback.position.inMilliseconds) ~/
              ref.read(playbackRateProvider),
        )));
        // No length yet: no time left or end time to show.
        final lengthKnown = mediaPlayback.duration > Duration.zero;
        final textTheme = Theme.of(context).textTheme;
        final titleStyle = (_compact ? textTheme.titleSmall : textTheme.titleMedium)?.copyWith(shadows: _edge);
        final timeStyle = textTheme.bodyMedium?.copyWith(
          shadows: _edge,
          // Digits of one width: beside the bar, its ends would move every second.
          fontFeatures: const [FontFeature.tabularFigures()],
        );
        final elapsed = Text(mediaPlayback.position.readAbleDuration, style: timeStyle);
        final left = Text(
          lengthKnown ? "-${(mediaPlayback.duration - mediaPlayback.position).readAbleDuration}" : "",
          style: timeStyle,
        );
        final bar = SizedBox(
          height: 25,
          child: VideoProgressBar(
            wasPlayingChanged: (value) => wasPlaying = value,
            wasPlaying: wasPlaying,
            duration: mediaPlayback.duration,
            position: mediaPlayback.position,
            buffer: mediaPlayback.buffer,
            buffering: mediaPlayback.buffering,
            timerReset: () => timer.reset(),
            onPositionChanged: (position) => ref.read(videoPlayerProvider).seek(position),
          ),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Row(
              children: [
                Expanded(
                  // The time drops to its own line when the title leaves no room for it.
                  child: Wrap(
                    spacing: 12,
                    children: [
                      if (item?.label(context.localized) case final label?)
                        Text(
                          label,
                          style: titleStyle?.copyWith(fontWeight: FontWeight.bold),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (lengthKnown) Text(endsAt, style: titleStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
                if (playbackModel != null)
                  InkWell(
                    onTap: () => showVideoPlaybackInformation(context),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Text(
                          playbackModel.label(context) ?? "",
                        ),
                      ),
                    ),
                  ),
                if (item != null) ...{
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Text(
                        item.streamModel?.mediaInfoTag ?? "",
                      ),
                    ),
                  ),
                },
              ].addPadding(const EdgeInsets.symmetric(horizontal: 4)),
            ),
            if (_compact)
              Row(spacing: 12, children: [elapsed, Expanded(child: bar), left])
            else ...[
              const SizedBox(height: 4),
              bar,
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [elapsed, const Flexible(child: ChapterButton()), left],
              ),
            ],
          ],
        );
      },
    );
  }

  Widget get previousButton {
    return Consumer(
      builder: (context, ref, child) {
        final previousVideo = ref.watch(playBackModel.select((value) => value?.previousVideo));
        return Tooltip(
          message: previousVideo?.detailedName(context.localized) ?? "",
          textAlign: TextAlign.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
          ),
          textStyle: Theme.of(context).textTheme.labelLarge,
          child: IconButton(
            onPressed: loadPreviousVideo(ref, video: previousVideo),
            iconSize: _sideIconSize,
            icon: const Icon(
              IconsaxPlusLinear.backward,
            ),
          ),
        );
      },
    );
  }

  Function()? loadPreviousVideo(WidgetRef ref, {ItemBaseModel? video}) {
    final previousVideo = video ?? ref.read(playBackModel.select((value) => value?.previousVideo));
    final buffering = ref.read(mediaPlaybackProvider.select((value) => value.buffering));
    return previousVideo != null && !buffering ? () => ref.read(playbackModelHelper).loadNewVideo(previousVideo) : null;
  }

  Widget get nextVideoButton {
    return Consumer(
      builder: (context, ref, child) {
        final nextVideo = ref.watch(playBackModel.select((value) => value?.nextVideo));
        return Tooltip(
          message: nextVideo?.detailedName(context.localized) ?? "",
          textAlign: TextAlign.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
          ),
          textStyle: Theme.of(context).textTheme.labelLarge,
          child: IconButton(
            onPressed: loadNextVideo(ref, video: nextVideo),
            iconSize: _sideIconSize,
            icon: const Icon(
              IconsaxPlusLinear.forward,
            ),
          ),
        );
      },
    );
  }

  Function()? loadNextVideo(WidgetRef ref, {ItemBaseModel? video}) {
    final nextVideo = video ?? ref.read(playBackModel.select((value) => value?.nextVideo));
    final buffering = ref.read(mediaPlaybackProvider.select((value) => value.buffering));
    return nextVideo != null && !buffering ? () => ref.read(playbackModelHelper).loadNewVideo(nextVideo) : null;
  }

  Widget seekBackwardButton(WidgetRef ref) {
    final backwardSpeed =
        ref.read(userProvider.select((value) => value?.userSettings?.skipBackDuration.inSeconds ?? 30));
    return IconButton(
      onPressed: () => seekBack(ref, seconds: backwardSpeed),
      tooltip: "-$backwardSpeed",
      iconSize: _sideIconSize,
      icon: Stack(
        alignment: Alignment.center,
        children: [
          Icon(
            IconsaxPlusBroken.refresh,
            size: _sideIconSize,
          ),
          Transform.translate(
            offset: const Offset(0, 1),
            child: Text(
              "$backwardSpeed",
              style: _seekLabelStyle,
            ),
          ),
        ],
      ),
    );
  }

  Widget seekForwardButton(WidgetRef ref) {
    final forwardSpeed =
        ref.read(userProvider.select((value) => value?.userSettings?.skipForwardDuration.inSeconds ?? 30));
    return IconButton(
      onPressed: () => seekForward(ref, seconds: forwardSpeed),
      tooltip: forwardSpeed.toString(),
      iconSize: _sideIconSize,
      icon: Stack(
        alignment: Alignment.center,
        children: [
          Transform.flip(
            flipX: true,
            child: Icon(
              IconsaxPlusBroken.refresh,
              size: _sideIconSize,
            ),
          ),
          Transform.translate(
            offset: const Offset(0, 1),
            child: Text(
              forwardSpeed.toString(),
              style: _seekLabelStyle,
            ),
          ),
        ],
      ),
    );
  }

  void skipToSegmentEnd(MediaSegment? mediaSegment, String? segmentId) {
    final end = mediaSegment?.end;
    if (end != null) {
      resetTimer();
      ref.read(videoPlayerProvider).seek(end);

      if (segmentId != null) {
        Future(() {
          final currentSkipped = ref.read(mediaPlaybackProvider).skippedSegments;
          ref.read(mediaPlaybackProvider.notifier).update(
                (state) => state.copyWith(
                  skippedSegments: {...currentSkipped, segmentId},
                ),
              );
        });
      }
    }
  }

  void seekBack(WidgetRef ref, {int seconds = 15}) {
    _seek(ref, -seconds);
  }

  void seekForward(WidgetRef ref, {int seconds = 15}) {
    _seek(ref, seconds);
  }

  void _seek(WidgetRef ref, int seconds) {
    final mediaPlayback = ref.read(mediaPlaybackProvider);
    resetTimer();
    final newPosition = (mediaPlayback.position.inSeconds + seconds).clamp(0, mediaPlayback.duration.inSeconds);
    ref.read(videoPlayerProvider).seek(Duration(seconds: newPosition));
  }

  void stepBack(WidgetRef ref) {
    _step(ref, -1);
  }

  void stepForward(WidgetRef ref) {
    _step(ref, 1);
  }

  void _step(WidgetRef ref, int frames) {
    final mediaPlayback = ref.read(mediaPlaybackProvider);
    final framerate = ref.read(playBackModel.select((value) => value?.mediaStreams?.videoStreams.first.frameRate));
    if (framerate == null || framerate == 0) return;

    final step = ((1000000.0 / framerate) * frames).round();
    resetTimer();
    final newPosition = (mediaPlayback.position.inMicroseconds + step).clamp(0, mediaPlayback.duration.inMicroseconds);
    ref.read(videoPlayerProvider).seek(Duration(microseconds: newPosition));
  }

  void seekBackWithIndicator() {
    _seekController.seekBack();
  }

  void seekForwardWithIndicator() {
    _seekController.seekForward();
  }

  void toggleOverlay({bool? value}) {
    if (showOverlay == (value ?? !showOverlay)) return;
    _barsHidden = false;
    setState(() => showOverlay = (value ?? !showOverlay));
    resetTimer();

    final desiredMode = showOverlay ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky;

    if (_currentSystemUiMode != desiredMode) {
      _currentSystemUiMode = desiredMode;
      SystemChrome.setEnabledSystemUIMode(desiredMode, overlays: []);
    }

    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Colors.transparent,
    ));
  }

  /// Going back keeps the video running in the mini viewer; with nothing to show there, it closes.
  void leavePlayer() {
    final playback = ref.read(mediaPlaybackProvider);
    if (playback.errorPlaying || playback.state == VideoPlayerState.disposed) {
      closePlayer();
    } else {
      minimizePlayer(context);
    }
  }

  void minimizePlayer(BuildContext context) {
    clearOverlaySettings();
    if (ref.read(mediaPlaybackProvider).errorPlaying) {
      ref.read(videoPlayerProvider).stop(); // Nothing to show in the mini player.
    } else {
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.minimized));
    }
    Navigator.of(context).pop();
  }

  void resetTimer() => timer.reset();

  Future<void> closePlayer() async {
    clearOverlaySettings();
    ref.read(videoPlayerProvider).stop();
    await WidgetsBinding.instance.endOfFrame;
    if (context.mounted) Navigator.of(context).pop();
  }

  Future<void> clearOverlaySettings() async {
    toggleOverlay(value: true);
    if (initInputDevice != InputDevice.pointer) {
      ScreenBrightness().resetApplicationScreenBrightness();
    } else {
      disableFullScreen();
    }

    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarIconBrightness: ref.read(clientSettingsProvider.select((value) => value.statusBarBrightness(context))),
    ));

    timer.cancel();
  }

  Future<void> disableFullScreen() async {
    resetTimer();
    if (AdaptiveLayout.of(context).isDesktop && defaultTargetPlatform != TargetPlatform.macOS) {
      fullScreenHelper.closeFullScreen(ref);
    }
  }

  void setVolume(PointerEvent event) {
    if (event is PointerScrollEvent) {
      if (event.scrollDelta.dy > 0) {
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(-5);
      } else {
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(5);
      }
    }
  }

  void _activateSpeedBoost() {
    if (_speedBoostActive) return;

    final settings = ref.read(videoPlayerSettingsProvider);
    if (!settings.enableSpeedBoost) return;

    _originalSpeed = ref.read(playbackRateProvider);
    _speedBoostActive = true;
    ref.read(videoPlayerProvider).setSpeed(settings.speedBoostRate);
    ref.read(playbackRateProvider.notifier).state = settings.speedBoostRate;
  }

  void _deactivateSpeedBoost() {
    if (!_speedBoostActive) return;

    _speedBoostActive = false;
    if (_originalSpeed != null) {
      ref.read(videoPlayerProvider).setSpeed(_originalSpeed!);
      ref.read(playbackRateProvider.notifier).state = _originalSpeed!;
      _originalSpeed = null;
    }
  }

  // --- Keyboard Speed Boost Handler (Desktop) ---

  KeyEventResult _handleSpacebarEvent(KeyEvent event) {
    if (event is KeyDownEvent) {
      return KeyEventResult.handled;
    } else if (event is KeyRepeatEvent) {
      final isPlaying = ref.read(mediaPlaybackProvider.select((value) => value.playing));
      if (isPlaying) {
        _activateSpeedBoost();
      }
      return KeyEventResult.handled;
    } else if (event is KeyUpEvent) {
      if (_speedBoostActive) {
        _deactivateSpeedBoost();
      } else {
        ref.read(videoPlayerProvider).playOrPause();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // --- Touch Gesture Handlers (Mobile) ---

  /// The controls answer the first tap at once instead of waiting to see whether a second one follows; a second one
  /// puts them back and seeks.
  void _handleTap(TapUpDetails details) {
    final doubleTapSeekEnabled = ref.read(videoPlayerSettingsProvider.select((value) => value.enableDoubleTapSeek));
    final last = _lastTap;
    final now = DateTime.now();
    final second = doubleTapSeekEnabled &&
        last != null &&
        now.difference(last.$1) < kDoubleTapTimeout &&
        (details.globalPosition - last.$2).distance < kDoubleTapSlop;
    _lastTap = second ? null : (now, details.globalPosition);
    toggleOverlay();
    _barsSettling?.cancel();
    if (showOverlay && !second && doubleTapSeekEnabled) {
      setState(() => _barsSettling = Timer(kDoubleTapTimeout, () => setState(() {})));
    }
    if (!second) return;
    if (initInputDevice != InputDevice.dPad) _doubleTapPosition = details.globalPosition;
    _handleDoubleTapSeek();
  }

  void _handleDoubleTapSeek() {
    final doubleTapSeekEnabled = ref.read(videoPlayerSettingsProvider.select((value) => value.enableDoubleTapSeek));
    if (!doubleTapSeekEnabled) return;

    final screenWidth = MediaQuery.sizeOf(context).width;
    final tapX = _doubleTapPosition?.dx ?? screenWidth / 2;
    final zoneThird = screenWidth / 3;

    if (tapX < zoneThird) {
      seekBackWithIndicator();
    } else if (tapX > zoneThird * 2) {
      seekForwardWithIndicator();
    } else {
      ref.read(videoPlayerProvider).playOrPause();
    }
    _doubleTapPosition = null;
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    final settings = ref.read(videoPlayerSettingsProvider);
    final isPlaying = ref.read(mediaPlaybackProvider.select((value) => value.playing));
    if (settings.enableSpeedBoost && isPlaying) {
      _activateSpeedBoost();
    }
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    _deactivateSpeedBoost();
  }

  Future<void> _handleVerticalDragStart(DragStartDetails details) async {
    final settings = ref.read(videoPlayerSettingsProvider);
    if (!settings.enableEdgeGestures) return;

    final size = MediaQuery.sizeOf(context);
    final y = details.localPosition.dy;
    // Safety margin of 10% top/bottom to avoid accidental system gestures (notification tray, home bar)
    if (y < size.height * 0.1 || y > size.height * 0.9) {
      _vDragSide = null;
      return;
    }

    final isLeft = details.localPosition.dx < size.width / 2;
    // A touchpad swipe has no side of the screen, so it is always the volume.
    final isBrightness =
        details.kind != PointerDeviceKind.trackpad && (settings.reverseEdgeGestures ? !isLeft : isLeft);

    _vDragSide = isBrightness ? 'brightness' : 'volume';

    if (isBrightness) {
      _vDragStartValue = settings.screenBrightness ?? 1.0;
    } else {
      final currentVolume = ({TargetPlatform.android, TargetPlatform.iOS}.contains(defaultTargetPlatform))
          ? (await VolumeController.instance.getVolume())
          : settings.volume / 100;
      _vDragStartValue = currentVolume;
    }
    _vDragLastValue = _vDragStartValue;
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (_vDragSide == null || _vDragStartValue == null) return;

    final screenHeight = MediaQuery.sizeOf(context).height;
    // Slide up to increase, down to decrease.
    // details.delta.dy is positive when sliding down.
    final delta = -details.primaryDelta! / (screenHeight * 0.7); // 70% of screen height for full range
    final newValue = (_vDragLastValue! + delta).clamp(0.0, 1.0);

    if (newValue == _vDragLastValue) return;
    _vDragLastValue = newValue;

    if (_vDragSide == 'brightness') {
      ref.read(videoPlayerSettingsProvider.notifier).setScreenBrightness(newValue);
    } else {
      ref.read(videoPlayerSettingsProvider.notifier).setVolume(newValue * 100);
    }
  }

  /// Swipe across the screen to seek: a full-width swipe = 90 seconds.
  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    if (!ref.read(videoPlayerSettingsProvider).enableSwipeSeek) return;
    _hDragRemainder += details.primaryDelta! / MediaQuery.sizeOf(context).width * 90;
    final whole = _hDragRemainder.truncate();
    if (whole == 0) return;
    _hDragRemainder -= whole;
    _seekController.seekBy(whole);
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    _vDragSide = null;
    _vDragStartValue = null;
    _vDragLastValue = null;
  }

  void _toggleSubtitles() {
    final playbackModel = ref.read(playBackModel);
    final player = ref.read(videoPlayerProvider);
    final subStreams = playbackModel?.subStreams;

    if (subStreams == null || subStreams.isEmpty) return;

    // Filter out the "off" track (index == -1)
    final availableSubtitles = shownSubtitles(subStreams);
    if (availableSubtitles.isEmpty) return;

    final currentIndex = playbackModel?.mediaStreams?.defaultSubStreamIndex ?? -1;
    if (currentIndex != -1) {
      // Subtitles are ON -> Turn OFF and remember this index
      _lastSelectedSubtitleIndex = currentIndex;
      _setSubtitleTrack(SubStreamModel.no(), playbackModel, player);
    } else {
      // Subtitles are OFF -> Turn ON
      if (_lastSelectedSubtitleIndex != null) {
        // Use the last selected index
        final lastSub = subStreams.firstWhere(
          (s) => s.index == _lastSelectedSubtitleIndex,
          orElse: () => availableSubtitles.first,
        );
        _setSubtitleTrack(lastSub, playbackModel, player);
      } else if (availableSubtitles.length == 1) {
        // If only one subtitle is available, just use it
        _setSubtitleTrack(availableSubtitles.first, playbackModel, player);
      } else {
        // Multiple subtitles and no last selection -> Show selection dialog
        showSubSelection(context).then((_) {
          final newModel = ref.read(playBackModel);
          final selectedIndex = newModel?.mediaStreams?.defaultSubStreamIndex;
          if (selectedIndex != null && selectedIndex != -1) {
            _lastSelectedSubtitleIndex = selectedIndex;
          }
        });
      }
    }
  }

  void _setSubtitleTrack(SubStreamModel subModel, PlaybackModel? playbackModel, dynamic player) async {
    if (playbackModel == null) return;
    await ref
        .read(playbackModelHelper)
        .change(playbackModel, playbackModel.setSubtitle(subModel, player), subtitle: true);
  }

  bool _onKey(VideoHotKeys value) {
    final mediaSegments = ref.read(playBackModel.select((value) => value?.mediaSegments));
    final position = ref.read(mediaPlaybackProvider).position;
    final playing = ref.read(mediaPlaybackProvider.select((value) => value.playing));
    final subtitlesEnabled = ref.read(playBackModel)?.mediaStreams?.defaultSubStreamIndex != null &&
        ref.read(playBackModel)!.mediaStreams!.defaultSubStreamIndex != -1;

    MediaSegment? segment = mediaSegments?.atPosition(position);

    final volume = ref.read(videoPlayerSettingsProvider.select((value) => value.volume));

    switch (value) {
      case VideoHotKeys.playPause:
        if (_speedBoostActive) {
          return false;
        }
        ref.read(videoPlayerProvider).playOrPause();
        return true;
      case VideoHotKeys.volumeUp:
        resetTimer();
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(5);
        return true;
      case VideoHotKeys.volumeDown:
        resetTimer();
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(-5);
        return true;
      case VideoHotKeys.speedUp:
        resetTimer();
        ref.read(videoPlayerSettingsProvider.notifier).steppedSpeed(0.1);
        return true;
      case VideoHotKeys.speedDown:
        resetTimer();
        ref.read(videoPlayerSettingsProvider.notifier).steppedSpeed(-0.1);
        return true;
      case VideoHotKeys.fullScreen:
        fullScreenHelper.toggleFullScreen(ref);
        return true;
      case VideoHotKeys.skipMediaSegment:
        if (segment != null) {
          skipToSegmentEnd(segment, null);
        }
        return true;
      case VideoHotKeys.exit:
        if (ModalRoute.of(context)?.isCurrent == true) {
          leavePlayer();
          return true;
        }
        return false;

      case VideoHotKeys.mute:
        if (volume != 0) {
          previousVolume = volume;
        }
        ref.read(videoPlayerSettingsProvider.notifier).setVolume(volume == 0 ? (previousVolume ?? 100) : 0);
        return true;
      case VideoHotKeys.nextVideo:
        loadNextVideo(ref)?.call();
        return true;
      case VideoHotKeys.prevVideo:
        loadPreviousVideo(ref)?.call();
        return true;
      case VideoHotKeys.nextChapter:
        ref.read(videoPlayerSettingsProvider.notifier).nextChapter();
        return true;
      case VideoHotKeys.prevChapter:
        ref.read(videoPlayerSettingsProvider.notifier).prevChapter();
        return true;
      case VideoHotKeys.toggleSubtitles:
        _toggleSubtitles();
        return true;
      case VideoHotKeys.subtitleOffsetBackward:
        if (!subtitlesEnabled) return false;
        ref.read(subtitleTimingOffsetProvider.notifier).update((state) => state + const Duration(milliseconds: -250));
        ref.read(videoPlayerProvider).shiftSubtitleOffset(const Duration(milliseconds: -250));
        return true;
      case VideoHotKeys.subtitleOffsetForward:
        if (!subtitlesEnabled) return false;
        ref.read(subtitleTimingOffsetProvider.notifier).update((state) => state + const Duration(milliseconds: 250));
        ref.read(videoPlayerProvider).shiftSubtitleOffset(const Duration(milliseconds: 250));
        return true;
      case VideoHotKeys.seekForwardInstant:
        final seekForwardSeconds =
            ref.read(userProvider.select((value) => value?.userSettings?.skipForwardDuration.inSeconds ?? 30));
        seekForward(ref, seconds: seekForwardSeconds);
        return true;
      case VideoHotKeys.seekBackInstant:
        final seekBackSeconds =
            ref.read(userProvider.select((value) => value?.userSettings?.skipBackDuration.inSeconds ?? 30));
        seekBack(ref, seconds: seekBackSeconds);
        return true;
      case VideoHotKeys.stepForward:
        playing ? ref.read(videoPlayerProvider).playOrPause() : stepForward(ref);
        return true;
      case VideoHotKeys.stepBack:
        playing ? ref.read(videoPlayerProvider).playOrPause() : stepBack(ref);
        return true;
      default:
        return false;
    }
  }
}
