import 'package:flutter/material.dart';

/// The app's plain icon set: standard Material rounded icons (no slashes or decorations), used for playback,
/// downloads and other common actions so they look the same everywhere.
enum AppGlyph {
  play(Icons.play_arrow_rounded),
  pause(Icons.pause_rounded),
  stop(Icons.stop_rounded),
  download(Icons.download_rounded),
  retry(Icons.refresh_rounded),
  check(Icons.check_circle_rounded),
  trash(Icons.delete_outline_rounded),
  close(Icons.close_rounded),
  more(Icons.more_horiz_rounded),
  search(Icons.search_rounded),
  heart(Icons.favorite_rounded),
  heartOutline(Icons.favorite_border_rounded),
  plus(Icons.add_rounded),
  gear(Icons.settings_outlined),
  lock(Icons.lock_outline_rounded),
  home(Icons.home_rounded),
  bell(Icons.notifications_none_rounded),
  star(Icons.star_rounded),
  clock(Icons.schedule_rounded),
  user(Icons.person_outline_rounded),
  folder(Icons.folder_outlined),
  eye(Icons.visibility_outlined);

  final IconData data;
  const AppGlyph(this.data);
}

/// Drop-in for [Icon] taking an [AppGlyph]; size and colour come from the surrounding [IconTheme] unless given.
class AppIcon extends StatelessWidget {
  final AppGlyph glyph;
  final double? size;
  final Color? color;
  final String? semanticLabel;
  final List<Shadow>? shadows;
  const AppIcon(this.glyph, {this.size, this.color, this.semanticLabel, this.shadows, super.key});

  @override
  Widget build(BuildContext context) =>
      Icon(glyph.data, size: size, color: color, semanticLabel: semanticLabel, shadows: shadows);
}
