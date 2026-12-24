import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:fladder/screens/shared/flat_button.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/widgets/navigation_scaffold/components/navigation_body.dart';

final acceptKeys = {
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.accept,
  LogicalKeyboardKey.select,
  LogicalKeyboardKey.gameButtonA,
  LogicalKeyboardKey.space,
};

class FocusProvider extends InheritedWidget {
  final bool hasFocus;
  final bool autoFocus;

  const FocusProvider({
    super.key,
    this.hasFocus = false,
    this.autoFocus = false,
    required super.child,
  });

  static bool of(BuildContext context) {
    final widget = context.dependOnInheritedWidgetOfExactType<FocusProvider>();
    return widget?.hasFocus ?? false;
  }

  static bool canAutoFocus(BuildContext context) =>
      TickerMode.valuesOf(context).enabled && (ModalRoute.isCurrentOf(context) ?? true);

  static bool autoFocusOf(BuildContext context) {
    final widget = context.dependOnInheritedWidgetOfExactType<FocusProvider>();
    return widget?.autoFocus ?? false;
  }

  @override
  bool updateShouldNotify(FocusProvider oldWidget) {
    return oldWidget.hasFocus != hasFocus;
  }
}

class FocusButton extends StatefulWidget {
  final Widget? child;

  /// What a screen reader calls it; for buttons that are only a picture.
  final String? label;
  final bool autoFocus;
  final FocusNode? focusNode;
  final List<Widget> focusedOverlays;
  final List<Widget> overlays;
  final Function(bool value)? onHover;
  final Function()? onTap;
  final Function()? onLongPress;
  final Function(TapDownDetails)? onSecondaryTapDown;
  final bool darkOverlay;
  final bool visualizeFocus;
  final bool forceFocusOutline;

  /// Artwork cards: on hover the picture slowly grows a little inside its frame, nothing else changes.
  final bool zoom;
  final Function(bool focus)? onFocusChanged;
  final BorderRadiusGeometry? borderRadius;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;

  const FocusButton({
    this.child,
    this.label,
    this.autoFocus = false,
    this.focusNode,
    this.focusedOverlays = const [],
    this.overlays = const [],
    this.onHover,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.darkOverlay = true,
    this.visualizeFocus = true,
    this.forceFocusOutline = false,
    this.zoom = false,
    this.onFocusChanged,
    this.borderRadius,
    this.onKeyEvent,
    super.key,
  });

  @override
  State<FocusButton> createState() => FocusButtonState();
}

class FocusButtonState extends State<FocusButton> {
  late FocusNode focusNode = widget.focusNode ?? FocusNode();
  ValueNotifier<bool> onHover = ValueNotifier(false);
  Timer? _longPressTimer;
  bool _longPressTriggered = false;
  bool _keyDownActive = false;

  static const Duration _kLongPressTimeout = Duration(milliseconds: 500);

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (!node.hasFocus) return KeyEventResult.ignored;

    if (widget.onKeyEvent != null) {
      final result = widget.onKeyEvent!(node, event);
      if (result == KeyEventResult.handled) return result;
    }

    if (acceptKeys.contains(event.logicalKey)) {
      if (event is KeyDownEvent) {
        if (_keyDownActive) return KeyEventResult.ignored;
        _keyDownActive = true;
        _startLongPressTimer();
      } else if (event is KeyUpEvent) {
        if (!_keyDownActive) return KeyEventResult.ignored;
        if (_longPressTriggered) {
          _resetKeyState();

          return KeyEventResult.ignored;
        }
        _cancelLongPressTimer();
        _keyDownActive = false;
        widget.onTap?.call();
      }
    }
    return KeyEventResult.ignored;
  }

  void _startLongPressTimer() {
    _longPressTriggered = false;
    _longPressTimer?.cancel();
    _longPressTimer = Timer(_kLongPressTimeout, () {
      _longPressTriggered = true;
      widget.onLongPress?.call();
      _resetKeyState();
    });
  }

  void _cancelLongPressTimer() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
  }

  void _resetKeyState() {
    _cancelLongPressTimer();
    _keyDownActive = false;
    _longPressTriggered = false;
  }

  @override
  void dispose() {
    _resetKeyState();
    if (lastMainFocus == focusNode) {
      lastMainFocus = null;
    }
    if (widget.focusNode == null) {
      focusNode.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoFocus && !focusNode.hasFocus && FocusProvider.canAutoFocus(context)) {
        focusNode.requestFocus();
      }
    });
  }

  bool _overlaysMade = false;

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null && widget.onLongPress == null && widget.onSecondaryTapDown == null) {
      return widget.child ?? const SizedBox.shrink();
    }
    return Semantics(
      button: true,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (event) => onHover.value = true,
        onExit: (event) {
          onHover.value = false;
          if (widget.onHover != null) {
            widget.onHover?.call(false);
          }
        },
        onHover: widget.onHover != null ? (event) => widget.onHover?.call(true) : null,
        child: Focus(
          focusNode: focusNode,
          autofocus: widget.autoFocus && FocusProvider.canAutoFocus(context),
          canRequestFocus: widget.onTap != null || widget.onLongPress != null || widget.onSecondaryTapDown != null,
          skipTraversal: widget.onTap == null && widget.onLongPress == null && widget.onSecondaryTapDown != null,
          onFocusChange: (value) {
            widget.onFocusChanged?.call(value);
            if (value) {
              lastMainFocus = focusNode;
            }
            onHover.value = value;
          },
          onKeyEvent: _handleKey,
          child: ExcludeFocus(
            child: ListenableBuilder(
              listenable: Listenable.merge([onHover, focusNode]),
              builder: (context, _) {
                final active = widget.forceFocusOutline || onHover.value;
                // The outline is only for keyboard and remote; the mouse pointer already shows where you are.
                final outlined = widget.forceFocusOutline || focusNode.hasFocus;
                return AnimatedContainer(
                  duration: outlined ? Duration.zero : const Duration(milliseconds: 200),
                  curve: Curves.easeInOut,
                  clipBehavior: Clip.hardEdge,
                  decoration: BoxDecoration(
                    borderRadius: widget.borderRadius ?? FladderTheme.smallShape.borderRadius,
                  ),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: widget.borderRadius ?? FladderTheme.smallShape.borderRadius,
                    color: widget.darkOverlay && widget.visualizeFocus && !widget.zoom
                        ? Theme.of(context).colorScheme.primaryFixedDim.withValues(alpha: active ? 0.10 : 0.0)
                        : null,
                    border: widget.visualizeFocus
                        ? Border.all(
                            width: outlined ? 3.5 : 2,
                            color: Theme.of(context).colorScheme.primary.withValues(alpha: outlined ? 1 : 0.0),
                          )
                        : null,
                  ),
                  child: FlatButton(
                    onTap: widget.onTap,
                    onSecondaryTapDown: widget.onSecondaryTapDown,
                    onLongPress: widget.onLongPress,
                    showFeedback: !widget.zoom,
                    child: widget.zoom
                        ? AnimatedScale(
                            scale: active && !MediaQuery.disableAnimationsOf(context) ? 1.04 : 1,
                            duration: const Duration(milliseconds: 700),
                            curve: const Cubic(0.65, 0, 0.35, 1),
                            child: widget.child,
                          )
                        : widget.child,
                    overlays: [
                      if (widget.overlays.isNotEmpty) ...widget.overlays,
                      if (widget.focusedOverlays.isNotEmpty)
                        Positioned.fill(
                          // Only made when needed: most cards on a page are never hovered. Then kept, because a menu
                          // opened from it takes the hover away and still needs its button.
                          child: (_overlaysMade |= active)
                              ? TweenAnimationBuilder<double>(
                                  tween: Tween(begin: 0, end: active ? 1 : 0),
                                  duration: const Duration(milliseconds: 250),
                                  builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
                                  child: IgnorePointer(
                                    ignoring: !active,
                                    child: Stack(fit: StackFit.expand, children: [...widget.focusedOverlays]),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
