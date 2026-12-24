import 'package:flutter/material.dart';

/// The app's plain icon set: Material's sharp icons, to match the square corners, used for playback,
/// downloads and other common actions so they look the same everywhere.
enum AppGlyph {
  play(Icons.play_arrow_sharp),
  pause(Icons.pause_sharp),
  stop(Icons.stop_sharp),
  download(Icons.download_sharp),
  retry(Icons.refresh_sharp),
  check(Icons.check_circle_sharp),
  trash(Icons.delete_outline_sharp),
  close(Icons.close_sharp),
  more(Icons.more_horiz_sharp),
  search(Icons.search_sharp),
  heart(Icons.favorite_sharp),
  heartOutline(Icons.favorite_border_sharp),
  plus(Icons.add_sharp),
  gear(Icons.settings_outlined),
  lock(Icons.lock_outline_sharp),
  home(Icons.home_sharp),
  bell(Icons.notifications_none_sharp),
  star(Icons.star_sharp),
  clock(Icons.schedule_sharp),
  user(Icons.person_outline_sharp),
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
