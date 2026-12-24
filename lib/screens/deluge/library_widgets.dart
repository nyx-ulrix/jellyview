import 'package:flutter/material.dart';

import 'package:fladder/screens/deluge/library_tools.dart';
import 'package:fladder/widgets/shared/app_icon.dart';

/// Pieces shared by the Manage library screen and its panels.

TextStyle? mutedStyle(BuildContext context) {
  final theme = Theme.of(context);
  return theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
}

class LibraryTag extends StatelessWidget {
  final String text;
  final bool positive;
  const LibraryTag(this.text, {this.positive = false, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(text,
          style: theme.textTheme.labelSmall?.copyWith(color: positive ? null : theme.colorScheme.onSurfaceVariant)),
    );
  }
}

/// The app's buttons draw their own focus ring; this adds the same one to controls that don't (lists, segments).
class FocusRing extends StatefulWidget {
  final Widget child;
  const FocusRing({required this.child, super.key});

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  bool focused = false;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (v) => setState(() => focused = v),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              width: 2,
              color: focused && FocusManager.instance.highlightMode == FocusHighlightMode.traditional
                  ? Theme.of(context).colorScheme.onSurface
                  : Colors.transparent,
            ),
          ),
          child: widget.child,
        ),
      );
}

/// A heading that opens and closes; only the heading takes the focus ring. [open] is where it starts.
class LibraryFold extends StatefulWidget {
  final String title;
  final String detail;
  final bool open;
  final List<Widget> Function() children;
  const LibraryFold({required this.title, required this.detail, required this.children, this.open = false, super.key});

  @override
  State<LibraryFold> createState() => _LibraryFoldState();
}

class _LibraryFoldState extends State<LibraryFold> {
  late bool open = widget.open;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: open,
            child: FocusRing(
              child: ListTile(
                title: Text(widget.title),
                subtitle: Text(widget.detail, style: mutedStyle(context)),
                trailing: Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded),
                onTap: () => setState(() => open = !open),
              ),
            ),
          ),
          if (open) ...widget.children(),
        ],
      );
}

/// Chips get the ring too.
class ChipFocusRing extends StatelessWidget {
  final Widget child;
  const ChipFocusRing({required this.child, super.key});

  @override
  Widget build(BuildContext context) {
    final ring = Theme.of(context).colorScheme.onSurface;
    return ChipTheme(
      data: ChipTheme.of(context).copyWith(
        side: WidgetStateBorderSide.resolveWith((s) => s.contains(WidgetState.focused)
            ? BorderSide(width: 2, color: ring)
            : BorderSide(color: ring.withValues(alpha: 0.05))),
      ),
      child: child,
    );
  }
}

/// A panel over the library: the whole screen on a phone, a dialog on anything wider. Esc, back and the close
/// button all go through [PopScope], so a panel can ask before losing work.
Future<void> showLibraryPanel(BuildContext context, {required String title, required Widget child}) => showDialog(
      context: context,
      builder: (context) {
        final size = MediaQuery.sizeOf(context);
        final phone = size.width < 600;
        final body = Column(
          mainAxisSize: phone ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(title,
                        style: Theme.of(context).textTheme.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.maybePop(context),
                    icon: const AppIcon(AppGlyph.close),
                  ),
                ],
              ),
            ),
            Flexible(child: ChipFocusRing(child: child)),
          ],
        );
        return phone
            ? Dialog.fullscreen(child: SafeArea(child: body))
            : Dialog(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: 680, maxHeight: size.height * 0.85),
                  child: body,
                ),
              );
      },
    );

Future<bool> askYesNo(BuildContext context,
        {required String title, required String text, required String yes, required String no}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(context, false), child: Text(no)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(yes)),
        ],
      ),
    ) ??
    false;

/// Shows the dashboard's size estimate and waits for Download or Cancel. Nothing to download: goes ahead.
Future<bool> confirmSize(BuildContext context, SizeEstimate est, String what, num? free) async {
  if (est.count <= 0) return true;
  final fits = free == null || free == 0 || est.total < free;
  final detail = est.count > 1 ? '${plural(est.count, what)} at about ${gb(est.each)} each' : '1 $what';
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(fits ? 'About ${gb(est.total)} to download' : 'Not enough space: needs about ${gb(est.total)}'),
          content: Text('$detail.${free == null || free == 0 ? '' : ' ${gb(free)} free on the drive.'}'),
          actions: [
            TextButton(autofocus: !fits, onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(
                autofocus: fits,
                onPressed: fits ? () => Navigator.pop(context, true) : null,
                child: const Text('Download')),
          ],
        ),
      ) ??
      false;
}
