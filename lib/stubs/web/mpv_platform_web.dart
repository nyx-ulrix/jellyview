import 'package:media_kit/media_kit.dart' as mpv;

mpv.Player createMpvPlayer(mpv.PlayerConfiguration configuration) => mpv.Player(configuration: configuration);

void setStart(mpv.Player player, Duration start) {}

Future<void> watchOpening(mpv.Player player) async {}

bool stillOpening(mpv.Player player) => false;

Future<int> picturesReady(mpv.Player player) async => 0;
