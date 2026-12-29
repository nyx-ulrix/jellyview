import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/items/media_segments_model.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/screens/shared/animated_fade_size.dart';
import 'package:fladder/screens/video_player/components/video_player_chapters.dart';
import 'package:fladder/screens/video_player/components/video_player_queue.dart';
import 'package:fladder/util/auto_skip_countdown.dart';
import 'package:fladder/util/localization_helper.dart';

/// Opens the list of chapters. Hidden when the video has none.
class ChapterButton extends ConsumerWidget {
  final bool iconOnly;
  const ChapterButton({this.iconOnly = false, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentChapters = ref.watch(playBackModel.select((value) => value?.chapters));
    if (currentChapters?.isNotEmpty == true) {
      void open() => showPlayerChapterDialogue(
            context,
            chapters: currentChapters!,
            currentPosition: ref.read(mediaPlaybackProvider).position,
            onChapterTapped: (chapter) => ref.read(videoPlayerProvider).seek(
                  chapter.startPosition,
                ),
          );
      final label = context.localized.chapter(currentChapters!.length);
      if (iconOnly) {
        return IconButton(
          tooltip: label,
          // On the narrowest phones there is no room for the usual 48 across.
          constraints: BoxConstraints(minWidth: MediaQuery.sizeOf(context).width < 360 ? 32 : 48, minHeight: 48),
          style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
          padding: EdgeInsets.zero,
          onPressed: open,
          icon: const Icon(Icons.toc_rounded),
        );
      }
      return ElevatedButton.icon(
        onPressed: open,
        icon: const Icon(Icons.toc_rounded),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
    } else {
      return const SizedBox.shrink();
    }
  }
}

class OpenQueueButton extends ConsumerWidget {
  const OpenQueueButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playBackModel);
    return IconButton(
      onPressed: state?.queue.isNotEmpty == true
          ? () {
              ref.read(videoPlayerProvider).pause();
              showFullScreenItemQueue(
                context,
                items: state?.queue ?? [],
                currentItem: state?.item,
                onSectionReorder: (section, oldIndex, newIndex) {
                  return ref.read(videoPlayerProvider.notifier).reorderAudioQueueSection(
                        section,
                        oldIndex,
                        newIndex,
                      );
                },
                playSelected: ref.read(videoPlayerProvider.notifier).playAudioQueueItem,
              );
            }
          : null,
      icon: const Icon(Icons.view_list_rounded),
    );
  }
}

class SkipSegmentButton extends ConsumerWidget {
  final MediaSegment? segment;
  final SegmentSkip? skipType;
  final SegmentVisibility visibility;

  final Function() pressedSkip;

  /// It will be pressed by itself: the hollow button fills up over those seconds, so the skip is no surprise.
  final bool counting;
  const SkipSegmentButton({
    required this.segment,
    this.skipType,
    required this.visibility,
    required this.pressedSkip,
    this.counting = false,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AnimatedFadeSize(
      child: segment != null && skipType != SegmentSkip.none && visibility != SegmentVisibility.hidden
          ? OutlinedButton(
              onPressed: pressedSkip,
              clipBehavior: Clip.antiAlias,
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                side: BorderSide.none,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
              ),
              child: counting
                  ? TweenAnimationBuilder<double>(
                      key: ValueKey(segment!.start),
                      tween: Tween(begin: 0, end: 1),
                      duration: AutoSkipCountdown.delay,
                      builder: (context, value, _) => _face(context, value),
                    )
                  : _face(context, 0),
            )
          : const SizedBox.shrink(key: Key("Other")),
    );
  }

  /// Dark on the [filled] part of the width and white on the rest, so the label reads on both sides of the edge.
  Widget _face(BuildContext context, double filled) {
    Widget label(Color color, {List<Shadow>? shadows}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.localized.skipButtonLabel(segment!.type.label(context)),
                style: TextStyle(color: color, shadows: shadows),
              ),
              Icon(Icons.skip_next_rounded, color: color, shadows: shadows),
            ],
          ),
        );
    return CustomPaint(
        painter: _FillPainter(filled),
        child: Stack(
          children: [
            ClipRect(
              clipper: _FillClipper(filled, 1),
              child: label(Colors.white, shadows: const [Shadow(color: Colors.black54, blurRadius: 4)]),
            ),
            ExcludeSemantics(
              child: ClipRect(
                clipper: _FillClipper(0, filled),
                child: label(Colors.black),
              ),
            ),
          ],
        ));
  }
}

/// Shows its child between two fractions of the width.
class _FillClipper extends CustomClipper<Rect> {
  const _FillClipper(this.from, this.to);

  final double from;
  final double to;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(size.width * from, 0, size.width * to, size.height);

  @override
  bool shouldReclip(_FillClipper old) => old.from != from || old.to != to;
}

/// Filled up to [filled] of the width, an outline after that: never one on top of the other, so both are one colour.
class _FillPainter extends CustomPainter {
  const _FillPainter(this.filled);

  final double filled;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0x80FFFFFF);
    final shape = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(5));
    final edge = size.width * filled;
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(0, 0, edge, size.height))
      ..drawRRect(shape, paint)
      ..restore()
      ..clipRect(Rect.fromLTRB(edge, 0, size.width, size.height))
      ..drawDRRect(shape, shape.deflate(1), paint);
  }

  @override
  bool shouldRepaint(_FillPainter old) => old.filled != filled;
}
