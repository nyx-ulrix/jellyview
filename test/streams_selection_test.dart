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

void main() {
  test('eng / ENG / English / en all match an "eng" preference', () {
    for (final s in [sub(3, 'eng', 'Track'), sub(3, 'ENG', 'Track'), sub(3, 'und', 'English'), sub(3, 'en', 'x')]) {
      expect(subtitleIndexByKeyword([sub(1, 'jpn', 'Japanese'), s], 'eng'), 3);
    }
  });

  test('prefers full subtitles over forced, and English preference phrased as a word', () {
    final subs = [sub(1, 'eng', 'English (Forced)'), sub(2, 'eng', 'English SDH'), sub(4, 'spa', 'Spanish')];
    expect(subtitleIndexByKeyword(subs, 'English'), 2);
  });

  test('no match / no preference returns null', () {
    expect(subtitleIndexByKeyword([sub(1, 'jpn', 'Japanese')], 'eng'), isNull);
    expect(subtitleIndexByKeyword([sub(1, 'eng', 'English')], ''), isNull);
    // "english" must not match a word that merely contains "en" (e.g. "Kitchen").
    expect(subtitleIndexByKeyword([sub(1, 'und', 'Kitchen commentary')], 'eng'), isNull);
    // Two-letter codes only match the language tag: "English (HI)" is not Hindi.
    expect(subtitleIndexByKeyword([sub(1, 'eng', 'English (HI)')], 'hin'), isNull);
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
