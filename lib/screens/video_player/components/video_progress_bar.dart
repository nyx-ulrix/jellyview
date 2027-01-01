import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/items/chapters_model.dart';
import 'package:fladder/models/items/media_segments_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/models/playback/tv_playback_model.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/screens/video_player/components/frame_preview.dart';
import 'package:fladder/util/duration_extensions.dart';
import 'package:fladder/util/string_extensions.dart';
import 'package:fladder/widgets/gapped_container_shape.dart';
import 'package:fladder/widgets/shared/fladder_slider.dart';
import 'package:fladder/widgets/shared/trick_play_image.dart';

class VideoProgressBar extends ConsumerStatefulWidget {
  final Function(bool value) wasPlayingChanged;
  final bool wasPlaying;
  final VoidCallback timerReset;
  final Duration duration;
  final Duration position;
  final bool buffering;
  final Duration buffer;
  final Function(Duration duration) onPositionChanged;
  const VideoProgressBar({
    required this.wasPlayingChanged,
    required this.wasPlaying,
    required this.timerReset,
    required this.onPositionChanged,
    required this.duration,
    required this.position,
    required this.buffering,
    required this.buffer,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ChapterProgressSliderState();
}

typedef _MarkerInputs = ({
  MediaSegmentsModel? segments,
  List<Chapter> chapters,
  Duration position,
  Duration duration,
  BoxConstraints constraints,
  double sliderHeight,
  ColorScheme colors,
});

class _ChapterProgressSliderState extends ConsumerState<VideoProgressBar> {
  bool onHoverStart = false;
  bool onDragStart = false;
  double _chapterPosition = 0.0;
  final double chapterCardWidth = 200;
  bool _previewWanted = false;
  Timer? _previewSoon;
  String? _previewUrl;
  Timer? _holding;
  bool _resume = false;
  int _drags = 0;

  /// The controls stay while a finger rests on the bar.
  void _hold(bool holding) {
    _holding?.cancel();
    _holding = holding ? Timer.periodic(const Duration(seconds: 1), (_) => widget.timerReset()) : null;
  }

  @override
  void dispose() {
    _hold(false);
    _previewSoon?.cancel();
    super.dispose();
  }

  Duration currentDuration = Duration.zero;

  @override
  Widget build(BuildContext context) {
    final List<Chapter> chapters = ref.read(playBackModel)?.chapters ?? const [];
    final isVisible = (onDragStart ? true : onHoverStart);
    final player = ref.watch(videoPlayerProvider);
    final position = onDragStart ? currentDuration : widget.position;
    final MediaSegmentsModel? mediaSegments = ref.read(playBackModel)?.mediaSegments;
    final relativeFraction = position.inMilliseconds / widget.duration.inMilliseconds;
    return LayoutBuilder(
      builder: (context, constraints) {
        final sliderHeight = SliderTheme.of(context).trackHeight ?? (constraints.maxHeight / 3);
        final (segmentMarkers, chapterMarkers) = _markersFor((
          segments: mediaSegments,
          chapters: widget.buffering ? const [] : chapters,
          position: widget.position,
          duration: widget.duration,
          constraints: constraints,
          sliderHeight: sliderHeight,
          colors: Theme.of(context).colorScheme,
        ));
        final bufferWidth = calculateFractionWidth(constraints, widget.buffer);
        final bufferFraction = relativeFraction / (bufferWidth / constraints.maxWidth);
        // Until the length is known, any tap would mean 0:00 and lose the place to resume from.
        return IgnorePointer(
            ignoring: widget.duration == Duration.zero,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Align(
                  alignment: Alignment.center,
                  child: MouseRegion(
                    opaque: !widget.buffering,
                    onHover: (event) {
                      setState(() {
                        onHoverStart = true;
                        _updateSliderPosition(event.localPosition.dx, constraints.maxWidth);
                      });
                    },
                    onExit: (event) {
                      setState(() {
                        onHoverStart = false;
                      });
                    },
                    child: Listener(
                      onPointerDown: (event) {
                        _hold(true);
                        setState(() {
                          onDragStart = true;
                          _updateSliderPosition(event.localPosition.dx, constraints.maxWidth);
                        });
                      },
                      onPointerMove: (event) {
                        _updateSliderPosition(event.localPosition.dx, constraints.maxWidth);
                      },
                      onPointerCancel: (_) {
                        _hold(false);
                        setState(() => onDragStart = false);
                      },
                      onPointerUp: (_) {
                        _hold(false);
                        setState(() {
                          onDragStart = false;
                        });
                      },
                      child: Opacity(
                        opacity: widget.buffering ? 0 : 1.0,
                        child: FladderSlider(
                          min: 0.0,
                          max: widget.duration.inMilliseconds.toDouble(),
                          animation: Duration.zero,
                          thumbWidth: 10.0,
                          showThumb: false,
                          value: (position.inMilliseconds).toDouble().clamp(
                                0,
                                widget.duration.inMilliseconds.toDouble(),
                              ),
                          onChangeEnd: (e) async {
                            final stopRequests = player.stopRequests;
                            final drag = _drags;
                            currentDuration = Duration(milliseconds: e.toInt());
                            widget.onPositionChanged.call(Duration(milliseconds: e.toInt()));
                            await Future.delayed(const Duration(milliseconds: 250));
                            // Dragged again by now.
                            if (drag != _drags) return;
                            // Resumes too when the controls are gone by now, but not a video that was closed, or left
                            // for another app.
                            if (_resume && !player.away && player.stopRequests == stopRequests) player.play();
                            _resume = false;
                            if (!mounted) return;
                            widget.timerReset.call();
                            setState(() {
                              onHoverStart = false;
                            });
                          },
                          onChangeStart: (value) {
                            setState(() {
                              onHoverStart = true;
                            });
                            _drags++;
                            _resume |= player.lastState?.playing ?? false;
                            widget.wasPlayingChanged.call(player.lastState?.playing ?? false);
                            player.pause();
                          },
                          onChanged: (e) {
                            currentDuration = Duration(milliseconds: e.toInt());
                            widget.timerReset.call();
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                IgnorePointer(
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      ...segmentMarkers,
                      if (!widget.buffering) ...{
                        //VideoBufferBar
                        Positioned(
                          left: 0,
                          child: SizedBox(
                            width:
                                (constraints.maxWidth / (widget.duration.inMilliseconds / widget.buffer.inMilliseconds))
                                    .clamp(1, constraints.maxWidth),
                            height: sliderHeight,
                            child: GappedContainerShape(
                              // Buffered part: quiet grey, so the only pink is how far you've watched.
                              activeColor: Colors.white.withValues(alpha: 0.3),
                              inActiveColor: Colors.white.withValues(alpha: 0.3),
                              thumbPosition: bufferFraction,
                            ),
                          ),
                        ),
                      } else
                        Align(
                          alignment: Alignment.center,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(100),
                            child: LinearProgressIndicator(
                              backgroundColor: Colors.transparent,
                              minHeight: sliderHeight,
                            ),
                          ),
                        ),
                      ...chapterMarkers,
                    ],
                  ),
                ),
                // Stays while the video buffers: its preview would have to be opened all over again.
                if (widget.duration > Duration.zero) chapterCard(context, constraints, isVisible && !widget.buffering),
                if (!widget.buffering) ...[
                  Positioned(
                    left: (constraints.maxWidth / (widget.duration.inMilliseconds / position.inMilliseconds))
                        .clamp(1, constraints.maxWidth),
                    child: Transform.translate(
                      offset: Offset(-(constraints.maxHeight / 2), 0),
                      child: IgnorePointer(
                        child: SizedBox(
                          height: constraints.maxHeight,
                          width: constraints.maxHeight,
                          child: Center(
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 125),
                              height: isVisible ? sliderHeight * 3.5 : sliderHeight,
                              width: sliderHeight,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: isVisible
                                    ? Theme.of(context).colorScheme.onSurface
                                    : Theme.of(context).colorScheme.primary,
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ));
      },
    );
  }

  _MarkerInputs? _markerInputs;
  (List<Widget>, List<Widget>) _markers = const ([], []);

  /// The segments and chapter dots. They don't depend on the pointer, so while it moves the same widgets are given
  /// again and Flutter skips them.
  (List<Widget>, List<Widget>) _markersFor(_MarkerInputs inputs) {
    if (inputs == _markerInputs) return _markers;
    _markerInputs = inputs;
    final constraints = inputs.constraints;
    final passed = inputs.colors.onPrimary;
    final ahead = inputs.colors.onSurface.withValues(alpha: 0.5);
    return _markers = (
      [
        for (final segment in inputs.segments?.segments ?? const <MediaSegment>[])
          Positioned(
            left: calculateStartOffset(constraints, segment.start),
            right: calculateRightOffset(constraints, segment.end),
            bottom: 0,
            child: Container(
              height: 6,
              decoration: BoxDecoration(
                color: segment.type.color,
                borderRadius: BorderRadius.circular(
                  100,
                ),
              ),
            ),
          ),
      ],
      [
        for (final chapter in inputs.chapters)
          if (chapter.startPosition.inSeconds != 0)
            _chapterMarker(
              constraints,
              chapter.startPosition,
              inputs.sliderHeight,
              chapter.startPosition < inputs.position ? passed : null,
              ahead,
            ),
      ],
    );
  }

  Widget _chapterMarker(BoxConstraints constraints, Duration start, double sliderHeight, Color? passed, Color ahead) {
    return Positioned(
      left:
          constraints.maxWidth / (widget.duration.inMilliseconds / start.inMilliseconds).clamp(1, constraints.maxWidth),
      child: IgnorePointer(
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: passed ?? ahead,
          ),
          height: constraints.maxHeight,
          width: sliderHeight - (passed != null ? 2 : 4),
        ),
      ),
    );
  }

  double calculateFractionWidth(BoxConstraints constraints, Duration incoming) {
    return (constraints.maxWidth * (incoming.inSeconds / widget.duration.inSeconds)).clamp(0, constraints.maxWidth);
  }

  double calculateStartOffset(BoxConstraints constraints, Duration start) {
    return (constraints.maxWidth * (start.inSeconds / widget.duration.inSeconds)).clamp(0, constraints.maxWidth);
  }

  double calculateEndOffset(BoxConstraints constraints, Duration end) {
    return (constraints.maxWidth * (end.inSeconds / widget.duration.inSeconds)).clamp(0, constraints.maxWidth);
  }

  double calculateRightOffset(BoxConstraints constraints, Duration end) {
    double endOffset = calculateEndOffset(constraints, end);
    return constraints.maxWidth - endOffset;
  }

  Widget chapterCard(BuildContext context, BoxConstraints constraints, bool visible) {
    final currentStream = ref.watch(playBackModel);
    final chapterName = (currentStream?.chapters ?? []).getChapterFromDuration(currentDuration)?.name ?? '';
    if (_previewUrl != currentStream?.media?.url) {
      _previewUrl = currentStream?.media?.url;
      _previewWanted = false;
      _previewSoon?.cancel();
      _previewSoon = null;
    }
    _previewWanted |= visible;
    // Opening it on a slow connection takes seconds, so it is done ahead; but not while the video itself is starting.
    if (!_previewWanted && !widget.buffering && widget.position > Duration.zero) {
      _previewSoon ??= Timer(const Duration(seconds: 8), () => setState(() => _previewWanted = true));
    }
    return Positioned(
      left: _chapterPosition.clamp(0, math.max(0, constraints.maxWidth - chapterCardWidth)),
      bottom: constraints.maxHeight + 8,
      width: chapterCardWidth,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 250),
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              if (_previewWanted)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: _framePreview(currentStream),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(6),
                child: Text(
                  [if (chapterName.isNotEmpty) chapterName.capitalize(), currentDuration.readAbleDuration].join('  '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    shadows: const [Shadow(blurRadius: 6), Shadow(blurRadius: 2)],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _framePreview(PlaybackModel? stream) {
    final trickPlay = stream?.trickPlay;
    if (trickPlay != null && trickPlay.images.isNotEmpty) {
      return AspectRatio(
        aspectRatio: trickPlay.width / trickPlay.height,
        child: TrickPlayImage(trickPlay, position: currentDuration),
      );
    }
    final url = stream?.media?.url;
    if (kIsWeb || url == null || stream is TvPlaybackModel) return const SizedBox.shrink();
    return FramePreview(key: ValueKey(url), url: url, position: currentDuration);
  }

  void _updateSliderPosition(double xPosition, double maxWidth) {
    if (widget.buffering) return;
    setState(() {
      _chapterPosition = xPosition - chapterCardWidth / 2;
      final value = ((maxWidth - xPosition) / maxWidth - 1).abs();
      currentDuration = Duration(milliseconds: (widget.duration.inMilliseconds * value).toInt());
    });
  }
}

class CustomTrackShape extends RoundedRectSliderTrackShape {
  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final trackHeight = sliderTheme.trackHeight;
    final trackLeft = offset.dx;
    final trackTop = offset.dy + (parentBox.size.height - trackHeight!) / 2;
    final trackWidth = parentBox.size.width;
    return Rect.fromLTWH(trackLeft, trackTop, trackWidth, trackHeight);
  }
}
