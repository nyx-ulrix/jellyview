import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';

import 'package:auto_route/auto_route.dart';

import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';
import 'package:fladder/util/focus_helper.dart';

class BackIntentDpad extends StatelessWidget {
  final Widget child;

  /// Computers have no system back swipe, so a finger or two-finger touchpad swipe to the side goes back here.
  final bool swipeBack;
  const BackIntentDpad({required this.child, this.swipeBack = false, super.key});

  @override
  Widget build(BuildContext context) {
    final isDesktop = AdaptiveLayout.of(context).isDesktop;
    // Not on a computer: it can switch between finger and mouse, and the page must not be rebuilt then.
    if (!isDesktop && AdaptiveLayout.inputDeviceOf(context) == InputDevice.touch) {
      return child;
    }
    return Listener(
      onPointerDown: (event) {
        if ((event.buttons & kBackMouseButton) != 0) {
          if (!isEditableTextFocused()) {
            context.maybePop();
          }
        }
      },
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (FocusNode node, KeyEvent event) {
          if (event is! KeyDownEvent) {
            return KeyEventResult.ignored;
          }

          // The player has its own Esc.
          if (event.logicalKey == LogicalKeyboardKey.backspace ||
              (swipeBack && event.logicalKey == LogicalKeyboardKey.escape)) {
            if (isEditableTextFocused()) {
              return KeyEventResult.ignored;
            } else {
              context.maybePop();
              return KeyEventResult.handled;
            }
          }

          return KeyEventResult.ignored;
        },
        // Rows, sliders and pictures under the finger swipe first; this only gets what they leave.
        child: isDesktop && swipeBack
            ? GestureDetector(
                supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus, PointerDeviceKind.trackpad},
                onHorizontalDragEnd: (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  if ((Directionality.of(context) == TextDirection.rtl ? -velocity : velocity) > 400) {
                    context.maybePop();
                  }
                },
                child: child,
              )
            : child,
      ),
    );
  }
}

class BackIntent extends Intent {
  const BackIntent();
}
