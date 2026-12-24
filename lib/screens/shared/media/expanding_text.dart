import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/parser.dart' as html;
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:fladder/screens/shared/flat_button.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/widgets/shared/ensure_visible.dart';

/// The overview comes from the server, sometimes with HTML in it. Only its words are shown, so nothing in it can load
/// pictures, media or pages from somewhere else.
String overviewText(String overview) {
  final broken = overview.replaceAllMapped(
      RegExp(r'<br\s*/?>|</(p|div|li)>', caseSensitive: false), (m) => m[1]?.toLowerCase() == 'p' ? '\n\n' : '\n');
  final page = html.parseFragment(broken);
  for (final hidden in page.querySelectorAll('script, style')) {
    hidden.remove();
  }
  return (page.text ?? '').trim();
}

class ExpandingText extends ConsumerStatefulWidget {
  final String text;
  final bool showTitle;
  final Function(bool onFocus)? onFocusChange;
  final bool disableBottomButton;
  const ExpandingText({
    required this.text,
    this.showTitle = true,
    this.disableBottomButton = false,
    this.onFocusChange,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ExpandingTextState();
}

class _ExpandingTextState extends ConsumerState<ExpandingText> {
  bool expanded = false;

  void toggleState() {
    setState(() {
      expanded = !expanded;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDpad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;

    final useFlatButton = isDpad || widget.disableBottomButton;
    final text = overviewText(widget.text);
    const maxLength = 200;
    final bool canExpand = text.length > maxLength * 1.1;
    return FlatButton(
      onTap: canExpand && useFlatButton
          ? toggleState
          : isDpad
              ? () {}
              : null,
      onFocusChange: widget.onFocusChange ??
          (value) {
            if (value) {
              context.ensureVisible();
            }
          },
      child: AnimatedSize(
        duration: const Duration(milliseconds: 250),
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.showTitle)
              Text(
                context.localized.overview,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            Text(
              canExpand && !expanded ? '${text.substring(0, maxLength)} ....' : text,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            if (canExpand && !useFlatButton)
              Transform.translate(
                offset: const Offset(-10, 0),
                child: TextButton.icon(
                  onPressed: toggleState,
                  icon: Icon(expanded ? IconsaxPlusLinear.arrow_up_1 : IconsaxPlusLinear.arrow_down),
                  label: Text(expanded ? context.localized.showLess : context.localized.showMore),
                  iconAlignment: IconAlignment.end,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
