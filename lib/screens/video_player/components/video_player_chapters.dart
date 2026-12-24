import 'package:flutter/material.dart';

import 'package:fladder/models/items/chapters_model.dart';
import 'package:fladder/theme.dart';

/// Chapter names down the side of the video, on a fade so the picture stays visible.
void showPlayerChapterDialogue(
  BuildContext context, {
  required List<Chapter> chapters,
  required Function(Chapter chapter) onChapterTapped,
  required Duration currentPosition,
}) {
  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 250),
    transitionBuilder: (context, animation, _, child) =>
        FadeTransition(opacity: CurvedAnimation(parent: animation, curve: Curves.easeInOut), child: child),
    pageBuilder: (context, _, __) => Align(
      alignment: AlignmentDirectional.centerEnd,
      child: VideoPlayerChapters(
        chapters: chapters,
        onChapterTapped: onChapterTapped,
        currentPosition: currentPosition,
      ),
    ),
  );
}

class VideoPlayerChapters extends StatelessWidget {
  final List<Chapter> chapters;
  final Function(Chapter chapter) onChapterTapped;
  final Duration currentPosition;
  const VideoPlayerChapters(
      {required this.chapters, required this.onChapterTapped, required this.currentPosition, super.key});

  @override
  Widget build(BuildContext context) {
    final currentChapter = chapters.getChapterFromDuration(currentPosition) ?? chapters.firstOrNull;
    return Container(
      width: 360,
      height: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.centerStart,
          end: AlignmentDirectional.centerEnd,
          stops: [0, 0.45, 1],
          colors: [Colors.transparent, Colors.black54, Colors.black87],
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final chapter in chapters)
                    _ChapterName(
                      name: chapter.name,
                      current: chapter == currentChapter,
                      onTap: () {
                        Navigator.of(context).pop();
                        onChapterTapped(chapter);
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChapterName extends StatefulWidget {
  const _ChapterName({required this.name, required this.current, required this.onTap});
  final String name;
  final bool current;
  final VoidCallback onTap;

  @override
  State<_ChapterName> createState() => _ChapterNameState();
}

class _ChapterNameState extends State<_ChapterName> {
  @override
  void initState() {
    super.initState();
    if (!widget.current) return;
    // Long lists open at the chapter that is playing.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      selected: widget.current,
      child: TextButton(
        autofocus: widget.current,
        onPressed: widget.onTap,
        style: ButtonStyle(
          alignment: AlignmentDirectional.centerEnd,
          shape: const WidgetStatePropertyAll(FladderTheme.buttonShape),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 14)),
          // No box: the text brightens on hover and is underlined for keyboard and remote.
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          side: const WidgetStatePropertyAll(BorderSide.none),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => widget.current
                ? theme.colorScheme.primary
                : Colors.white.withValues(
                    alpha: states.contains(WidgetState.hovered) || states.contains(WidgetState.focused) ? 1 : 0.75),
          ),
          textStyle: WidgetStateProperty.resolveWith(
            (states) => theme.textTheme.titleMedium?.copyWith(
              decoration: states.contains(WidgetState.focused) ? TextDecoration.underline : null,
              shadows: const [Shadow(blurRadius: 6)],
            ),
          ),
        ),
        child: Text(widget.name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end),
      ),
    );
  }
}
