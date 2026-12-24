import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/screens/deluge/get_text.dart';
import 'package:fladder/theme.dart';
import 'package:fladder/util/adaptive_layout/adaptive_layout.dart';

/// Pieces shared by the Get tab and its pages.

TextStyle? mutedStyle(BuildContext context) {
  final theme = Theme.of(context);
  return theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
}

void getToast(BuildContext context, String text) => ScaffoldMessenger.maybeOf(context)
  ?..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));

/// Yes/no question. Esc, tapping outside and [keep] all mean no.
Future<bool> askFirst(BuildContext context, String title,
        {String? body, required String yes, String keep = 'Keep'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: body == null ? null : Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(keep)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(yes)),
        ],
      ),
    ) ??
    false;

/// Chips get the same focus ring the theme gives buttons.
WidgetStateBorderSide chipRing(BuildContext context) => WidgetStateBorderSide.resolveWith((states) {
      final colors = Theme.of(context).colorScheme;
      return states.contains(WidgetState.focused)
          ? BorderSide(width: 3, color: colors.onPrimaryContainer)
          : BorderSide(color: colors.onSurface.withValues(alpha: 0.05));
    });

class GetHeading extends StatelessWidget {
  final String text;
  final String? note;
  final Widget? action;
  const GetHeading(this.text, {this.note, this.action, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        spacing: 8,
        children: [
          Flexible(child: Text(text, style: theme.textTheme.titleLarge)),
          if (note != null)
            Flexible(
              child: Text(note!,
                  textAlign: TextAlign.end,
                  style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ),
          if (action != null) action!,
        ],
      ),
    );
  }
}

class GetEmpty extends StatelessWidget {
  final String text;
  const GetEmpty(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(text,
            style: Theme.of(context)
                .textTheme
                .bodyMedium
                ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
}

/// An error in place of a list, with a way to try again.
class GetFailed extends StatelessWidget {
  final String text;
  final VoidCallback onRetry;
  const GetFailed(this.text, {required this.onRetry, super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          spacing: 8,
          children: [
            Expanded(child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      );
}

/// On Home, Libraries and Favourites when the server didn't answer.
class ServerFailedSliver extends StatelessWidget {
  final VoidCallback onRetry;
  const ServerFailedSliver({required this.onRetry, super.key});

  @override
  Widget build(BuildContext context) => SliverPadding(
        padding: AdaptiveLayout.adaptivePadding(context),
        sliver: SliverToBoxAdapter(child: GetFailed("Can't reach your server.", onRetry: onRetry)),
      );
}

class GetPill extends StatelessWidget {
  final String text;
  final bool positive;
  const GetPill(this.text, {this.positive = false, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: positive ? theme.colorScheme.onSurface : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(text,
          style: theme.textTheme.labelSmall
              ?.copyWith(color: positive ? theme.colorScheme.surface : theme.colorScheme.onSurface)),
    );
  }
}

class GetPoster extends StatelessWidget {
  final String? url;
  final double width;
  const GetPoster(this.url, {this.width = 64, super.key});

  @override
  Widget build(BuildContext context) {
    const missing = Icon(IconsaxPlusLinear.video_circle);
    return ClipRRect(
      borderRadius: FladderTheme.smallShape.borderRadius,
      child: SizedBox(
        width: width,
        height: width * 1.5,
        // Placeholder tile behind the art so a slow/blocked image host never leaves a hole in the row.
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          child: url == null
              ? missing
              : Image.network(
                  url!,
                  fit: BoxFit.cover,
                  width: width,
                  height: width * 1.5,
                  cacheWidth: (width * 3).round(),
                  excludeFromSemantics: true,
                  errorBuilder: (context, _, __) => missing,
                ),
        ),
      ),
    );
  }
}

/// A tappable area with a visible focus ring.
class RingTap extends StatefulWidget {
  final VoidCallback? onTap;
  final Widget child;
  const RingTap({required this.onTap, required this.child, super.key});

  @override
  State<RingTap> createState() => _RingTapState();
}

class _RingTapState extends State<RingTap> {
  bool focused = false;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(8);
    return InkWell(
      onTap: widget.onTap,
      borderRadius: radius,
      onFocusChange: (value) => setState(() => focused = value),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: focused ? Border.all(width: 3, color: Theme.of(context).colorScheme.onPrimaryContainer) : null,
        ),
        child: widget.child,
      ),
    );
  }
}

/// Poster, title, one line of detail, then whatever the page adds under it or at the end.
class GetRow extends StatelessWidget {
  final String? poster;
  final String title;
  final String detail;
  final List<Widget> below;
  final Widget? end;
  final VoidCallback? onTap;
  const GetRow(
      {required this.poster,
      required this.title,
      required this.detail,
      this.below = const [],
      this.end,
      this.onTap,
      super.key});

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        spacing: 12,
        children: [
          GetPoster(poster, width: 40),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(title,
                    style: Theme.of(context).textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (detail.isNotEmpty)
                  Text(detail, style: mutedStyle(context), maxLines: 2, overflow: TextOverflow.ellipsis),
                if (below.isNotEmpty) Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: below),
              ],
            ),
          ),
          if (end != null) end!,
        ],
      ),
    );
    return onTap == null ? row : RingTap(onTap: onTap, child: row);
  }
}

GetRow recentRow(BuildContext context, Json x) {
  final date = parseDate(x['date']);
  return GetRow(
    poster: x['poster'],
    title: '${x['title'] ?? ''}',
    detail: [x['detail'], x['quality']].where((s) => s != null && s != '').join(' · '),
    end: date == null ? null : Text(ago(date), style: mutedStyle(context)),
  );
}

/// Main column with a side column next to it when there is room, one under the other on a phone.
class GetColumns extends StatelessWidget {
  final List<Widget> main;
  final List<Widget> side;
  const GetColumns({required this.main, required this.side, super.key});

  @override
  Widget build(BuildContext context) {
    // Neutral text buttons: the accent stays reserved for the main action.
    final style = TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSurface)
        .merge(TextButtonTheme.of(context).style);
    return TextButtonTheme(data: TextButtonThemeData(style: style), child: columns(context));
  }

  Widget columns(BuildContext context) {
    Widget column(List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
    if (MediaQuery.sizeOf(context).width <= 900) return column([...main, const SizedBox(height: 16), ...side]);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 32,
      children: [Expanded(flex: 3, child: column(main)), Expanded(flex: 2, child: column(side))],
    );
  }
}

/// A page opened from the Get tab: a back button, Esc to go back, pull to refresh.
class GetPage extends StatelessWidget {
  final String title;
  final Future<void> Function() onRefresh;
  final List<Widget> children;
  const GetPage({required this.title, required this.onRefresh, required this.children, super.key});

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
          const SingleActivator(LogicalKeyboardKey.f5): onRefresh,
        },
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: Padding(
            padding: EdgeInsetsDirectional.only(start: AdaptiveLayout.maybeOf(context)?.data.sideBarWidth ?? 0),
            child: Scaffold(
              appBar: AppBar(title: Text(title)),
              body: RefreshIndicator(
                onRefresh: onRefresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: MediaQuery.paddingOf(context).copyWith(top: 0) + const EdgeInsets.fromLTRB(12, 8, 12, 32),
                  children: children,
                ),
              ),
            ),
          ),
        ),
      );
}

/// Whether the external drive is reachable; looked at every minute, or every 3 s while it is being remounted.
final driveProvider = StreamProvider.autoDispose<Json>((ref) async* {
  final api = ref.watch(delugeApiProvider);
  var disposed = false;
  ref.onDispose(() => disposed = true);
  while (!disposed) {
    var busy = false;
    try {
      final drive = await api.drive();
      busy = driveBusy(drive);
      yield drive;
    } catch (_) {/* keep the last known state */}
    await Future.delayed(Duration(seconds: busy ? 3 : 60));
  }
});

/// The Remount button with how the last remount went.
class RemountButton extends ConsumerStatefulWidget {
  const RemountButton({super.key});

  @override
  ConsumerState<RemountButton> createState() => _RemountButtonState();
}

class _RemountButtonState extends ConsumerState<RemountButton> {
  bool sending = false;
  String? error;

  Future<void> remount() async {
    setState(() {
      sending = true;
      error = null;
    });
    try {
      await ref.read(delugeApiProvider).remount();
    } catch (e) {
      error = errorText(e);
    }
    if (!mounted) return;
    ref.invalidate(driveProvider);
    setState(() => sending = false);
  }

  @override
  Widget build(BuildContext context) {
    final drive = ref.watch(driveProvider).valueOrNull;
    if (drive == null) return const SizedBox.shrink();
    if (drive['helper'] != true) {
      return Text('To use the Remount button, run once: sudo bash ~/media-stack/install-drive-helper.sh',
          style: mutedStyle(context));
    }
    final busy = sending || driveBusy(drive);
    final note = error ?? driveNote(drive);
    final label = Text(busy ? 'Remounting…' : 'Remount drive');
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (drive['reachable'] == true)
          OutlinedButton(onPressed: busy ? null : remount, child: label)
        else
          FilledButton(onPressed: busy ? null : remount, child: label),
        if (note.isNotEmpty) Semantics(liveRegion: true, child: Text(note, style: mutedStyle(context))),
      ],
    );
  }
}

/// Shown only while the drive can't be reached or is being remounted.
class DriveAlert extends ConsumerWidget {
  const DriveAlert({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final drive = ref.watch(driveProvider).valueOrNull;
    final reachable = drive?['reachable'] == true;
    if (drive == null || (reachable && !driveBusy(drive))) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: FladderTheme.smallShape.borderRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(reachable ? 'Remounting the drive' : "The external drive can't be reached.",
              style: theme.textTheme.titleMedium?.copyWith(color: reachable ? null : theme.colorScheme.error)),
          if (!reachable)
            Text('Nothing can play, download into the library or be filed until it is back. Plug it in, then remount.',
                style: theme.textTheme.bodyMedium),
          const RemountButton(),
        ],
      ),
    );
  }
}
