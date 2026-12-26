import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/util/streams_selection.dart';

AudioAndSubStreamModel sub(int index, String language, String title) => AudioAndSubStreamModel(
      displayTitle: title,
      name: title,
      codec: 'srt',
      isDefault: false,
      isExternal: false,
      index: index,
      language: language,
    );

SubStreamModel full(int index, String language, String title,
        {String codec = 'srt', bool external = false, bool forced = false, bool hearing = false}) =>
    SubStreamModel(
      name: title,
      id: '$index',
      title: title,
      displayTitle: title,
      language: language,
      codec: codec,
      isDefault: false,
      isExternal: external,
      index: index,
      isForced: forced,
      isHearingImpaired: hearing,
    );

void main() {
  group('the subtitle menus list one English track', () {
    List<int> shown(List<SubStreamModel> subs) =>
        shownSubtitles([SubStreamModel.no(), ...subs]).map((s) => s.index).toList();

    test('a full one over forced, regular over SDH, text over pictures, a file first', () {
      final forced = full(1, 'eng', 'Track', forced: true);
      final sdh = full(2, 'eng', 'English SDH');
      final regular = full(3, 'eng', 'English');
      final pictures = full(4, 'eng', 'English', codec: 'pgssub');
      expect(shown([forced, full(9, 'ger', 'German')]), [1]);
      expect(shown([forced, pictures]), [4]);
      expect(shown([forced, pictures, sdh]), [2]);
      expect(shown([forced, pictures, sdh, regular]), [3]);
      expect(shown([regular, full(5, 'eng', 'English SDH', external: true)]), [5]);
    });

    test('untagged tracks only without English; nothing for other languages', () {
      expect(shown([full(1, 'und', 'Track'), full(2, 'eng', 'English')]), [2]);
      expect(shown([full(1, 'und', 'Track'), full(2, 'ger', 'German')]), [1]);
      expect(shown([full(2, 'ger', 'German')]), isEmpty);
      expect(shownSubtitles(null), isEmpty);
    });

    test('a language picked earlier in the show never turns on a hidden track', () {
      final subs = [full(1, 'ger', 'German'), full(2, 'eng', 'English')];
      expect(trackIndexForChoice(TrackChoice.of(subs[0]), shownSubtitles(subs)), isNull);
      expect(trackIndexForChoice(TrackChoice.of(subs[1]), shownSubtitles(subs)), 2);
    });

    test('names', () {
      expect(subtitleName(SubStreamModel.no(), 'Off'), 'Off');
      expect(subtitleName(full(1, 'eng', 'English - SRT - Default'), 'Off'), 'English');
      expect(subtitleName(full(1, 'und', 'Track'), 'Off'), 'Unknown');
      expect(subtitleName(full(1, 'ger', 'German'), 'Off'), 'German');
    });
  });

  group('a track picked in one episode carries over to the next', () {
    final picked = TrackChoice.of(sub(2, 'eng', 'English - AAC - Stereo'));

    test('by language, whatever the index, tag style or codec title', () {
      expect(trackIndexForChoice(picked, [sub(1, 'jpn', 'Japanese'), sub(5, 'en', 'English - AC3 - 5.1')]), 5);
    });

    test('prefers the same title, and a full track over a forced one', () {
      final subs = [sub(1, 'eng', 'English (Forced)'), sub(2, 'eng', 'English'), sub(3, 'eng', 'English SDH')];
      expect(trackIndexForChoice(TrackChoice.of(subs[2]), subs), 3);
      expect(trackIndexForChoice(TrackChoice.of(sub(9, 'eng', 'Eng full')), subs), 2);
    });

    test('off stays off; a missing language or no choice falls back to the default', () {
      expect(trackIndexForChoice(TrackChoice.of(SubStreamModel.no()), [sub(1, 'eng', 'English')]), -1);
      expect(trackIndexForChoice(picked, [sub(1, 'jpn', 'Japanese')]), isNull);
      expect(trackIndexForChoice(null, [sub(1, 'eng', 'English')]), isNull);
    });

    test('untagged tracks only match on title', () {
      final untagged = TrackChoice.of(sub(1, 'und', 'Track A'));
      expect(trackIndexForChoice(untagged, [sub(3, 'und', 'Track B'), sub(4, 'und', 'Track A')]), 4);
    });

    test('survives being saved', () {
      final restored = TrackChoice.fromJson(picked.toJson());
      expect((restored.language, restored.title, restored.off), (picked.language, picked.title, false));
    });
  });
}
