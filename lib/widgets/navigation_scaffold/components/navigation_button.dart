import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/theme.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/widgets/navigation_scaffold/components/side_navigation_bar.dart';
import 'package:fladder/widgets/shared/item_actions.dart';

class NavigationButton extends ConsumerStatefulWidget {
  final String? label;
  final Widget selectedIcon;
  final Widget icon;
  final Widget? badge;
  final bool navFocusNode;
  final bool horizontal;
  final bool expanded;
  final Function()? onPressed;
  final Function()? onLongPress;
  final Function(TapDownDetails details)? onSecondaryTapDown;
  final List<ItemAction> trailing;
  final Widget? customIcon;

  /// Expanded rail rows with no icon of their own (e.g. libraries): the label starts where icons do.
  final bool hideIcon;
  final bool selected;
  final Duration duration;
  const NavigationButton({
    required this.label,
    required this.selectedIcon,
    required this.icon,
    this.badge,
    this.navFocusNode = false,
    this.horizontal = false,
    this.expanded = false,
    this.onPressed,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.customIcon,
    this.hideIcon = false,
    this.selected = false,
    this.trailing = const [],
    this.duration = const Duration(milliseconds: 125),
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _NavigationButtonState();
}

class _NavigationButtonState extends ConsumerState<NavigationButton> {
  bool onHover = false;
  bool hasFocus = false;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Selected = filled icon plus pink (a full pink block when expanded); focus = green outline.
    final filled = widget.expanded && widget.selected;
    final foreGroundColor = widget.selected
        ? filled
            ? scheme.onPrimary
            : scheme.primary
        : scheme.onSurfaceVariant;
    final backgroundColor =
        filled ? scheme.primary : scheme.onSurface.withValues(alpha: onHover || hasFocus ? 0.12 : 0);

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.horizontal ? 6 : 0),
      child: InkWell(
        focusNode: widget.navFocusNode ? navBarNode : null,
        onHover: (value) => setState(() => onHover = value),
        onFocusChange: (value) => setState(() => hasFocus = value),
        onTap: widget.onPressed,
        onSecondaryTapDown: widget.onSecondaryTapDown,
        onLongPress: widget.onLongPress,
        child: AnimatedContainer(
          duration: widget.duration,
          margin: EdgeInsets.zero,
          padding: EdgeInsets.zero,
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: FladderTheme.smallShape.borderRadius,
            boxShadow: filled ? FladderTheme.printOffset(scheme) : null,
            border: Border.all(
              width: 3.0,
              strokeAlign: BorderSide.strokeAlignInside,
              color: scheme.secondary.withValues(alpha: hasFocus ? 1 : 0),
            ),
          ),
          child: DefaultTextStyle(
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: foreGroundColor) ??
                TextStyle(color: foreGroundColor),
            child: IconTheme(
              data: IconThemeData(
                color: foreGroundColor,
                size: 24,
              ),
              child: ExcludeFocusTraversal(
                child: widget.horizontal
                    ? Padding(
                        padding: widget.customIcon != null
                            ? EdgeInsetsGeometry.zero
                            : const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
                        child: SizedBox(
                          height: widget.customIcon != null ? 60 : 35,
                          child: Row(
                            spacing: 4,
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 250),
                                height: widget.selected ? 16 : 0,
                                margin: const EdgeInsets.only(top: 1.5),
                                width: 6,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(1),
                                  color: Theme.of(context)
                                      .colorScheme
                                      .primary
                                      .withValues(alpha: widget.selected && !widget.expanded ? 1 : 0),
                                ),
                              ),
                              if (!(widget.hideIcon && widget.expanded)) ...[
                                widget.customIcon ??
                                    Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        AnimatedSwitcher(
                                          duration: widget.duration,
                                          child: widget.selected ? widget.selectedIcon : widget.icon,
                                        ),
                                        if (widget.badge != null && !widget.expanded)
                                          Transform.translate(
                                            offset: const Offset(8, -8),
                                            child: widget.badge,
                                          ),
                                      ],
                                    ),
                                const SizedBox(width: 6),
                              ],
                              if (widget.horizontal && widget.expanded) ...[
                                if (widget.label != null)
                                  Expanded(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(minWidth: 80),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        crossAxisAlignment: CrossAxisAlignment.center,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              widget.label!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              softWrap: false,
                                            ),
                                          ),
                                          if (widget.badge != null) widget.badge!,
                                        ],
                                      ),
                                    ),
                                  ),
                                if (widget.trailing.isNotEmpty && onHover)
                                  PopupMenuButton(
                                    tooltip: context.localized.options,
                                    iconColor: foreGroundColor,
                                    iconSize: 18,
                                    itemBuilder: (context) => widget.trailing.popupMenuItems(useIcons: true),
                                  )
                              ],
                            ],
                          ),
                        ),
                      )
                    : Padding(
                        padding: widget.customIcon != null
                            ? EdgeInsetsGeometry.zero
                            : const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 8,
                              children: [
                                widget.customIcon ??
                                    Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        AnimatedSwitcher(
                                          duration: widget.duration,
                                          child: widget.selected ? widget.selectedIcon : widget.icon,
                                        ),
                                        if (widget.badge != null && !widget.expanded)
                                          Transform.translate(
                                            offset: const Offset(8, -8),
                                            child: widget.badge,
                                          ),
                                      ],
                                    ),
                                if (widget.label != null && widget.horizontal && widget.expanded)
                                  Flexible(child: Text(widget.label!))
                              ],
                            ),
                            // Small label under the icon instead of a coloured pill.
                            if (widget.label != null && !widget.horizontal)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  widget.label!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: foreGroundColor),
                                ),
                              ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
