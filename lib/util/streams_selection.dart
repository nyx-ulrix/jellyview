import 'package:fladder/models/items/media_streams_model.dart';

int? selectAudioStream(
  bool rememberAudioSelection,
  AudioAndSubStreamModel? previousStream,
  List<AudioAndSubStreamModel>? currentStream,
  int? defaultStream,
) {
  if (!rememberAudioSelection) {
    return defaultStream;
  }
  return _selectStream(previousStream, currentStream, defaultStream);
}

int? selectSubStream(
  bool rememberSubSelection,
  AudioAndSubStreamModel? previousStream,
  List<AudioAndSubStreamModel>? currentStream,
  int? defaultStream,
) {
  if (!rememberSubSelection) {
    return defaultStream;
  }
  return _selectStream(previousStream, currentStream, defaultStream);
}

int? _selectStream(
  AudioAndSubStreamModel? previousStream,
  List<AudioAndSubStreamModel>? currentStream,
  int? defaultStream,
) {
  if (currentStream == null || previousStream == null) {
    return defaultStream;
  }

  int? bestStreamIndex;
  int bestStreamScore = 0;

  // Find the relative index of the previous stream
  int prevRelIndex = 0;
  for (var stream in currentStream) {
    if (stream.index == previousStream.index) break;
    prevRelIndex += 1;
  }

  int newRelIndex = 0;
  for (var stream in currentStream) {
    int score = 0;

    if (previousStream.codec == stream.codec) score += 1;
    if (prevRelIndex == newRelIndex) score += 1;
    if (previousStream.displayTitle == stream.displayTitle) {
      score += 2;
    }
    if (previousStream.language != 'und' && previousStream.language == stream.language) {
      score += 2;
    }

    if (score > bestStreamScore && score >= 3) {
      bestStreamScore = score;
      bestStreamIndex = stream.index;
    }

    newRelIndex += 1;
  }
  return bestStreamIndex ?? defaultStream;
}

/// Aliases so a preference of "eng" matches tracks tagged en / ENG / English / "English (SDH)" etc.
const _languageAliases = <List<String>>[
  ['en', 'eng', 'english'],
  ['ja', 'jpn', 'japanese'],
  ['zh', 'chi', 'zho', 'chinese', 'mandarin', 'cantonese'],
  ['ko', 'kor', 'korean'],
  ['ms', 'may', 'msa', 'malay', 'melayu'],
  ['id', 'ind', 'indonesian'],
  ['ta', 'tam', 'tamil'],
  ['hi', 'hin', 'hindi'],
  ['th', 'tha', 'thai'],
  ['vi', 'vie', 'vietnamese'],
  ['es', 'spa', 'spanish', 'espanol'],
  ['fr', 'fre', 'fra', 'french', 'francais'],
  ['de', 'ger', 'deu', 'german', 'deutsch'],
  ['it', 'ita', 'italian'],
  ['pt', 'por', 'portuguese'],
  ['ru', 'rus', 'russian'],
  ['ar', 'ara', 'arabic'],
];

final _notLetters = RegExp(r'[^a-z]+');

Set<String> languageKeywords(String preference) {
  final p = preference.trim().toLowerCase();
  return _languageAliases.firstWhere((a) => a.contains(p), orElse: () => [p]).toSet();
}

/// An audio or subtitle track the user picked, saved so the rest of the show can follow it.
class TrackChoice {
  final String language;
  final String title;
  final bool off;

  const TrackChoice({this.language = '', this.title = '', this.off = false});

  TrackChoice.of(AudioAndSubStreamModel stream)
      : language = stream.language,
        title = stream.displayTitle,
        off = stream.index == -1;

  factory TrackChoice.fromJson(Map<String, dynamic> json) => TrackChoice(
        language: json['language'] as String? ?? '',
        title: json['title'] as String? ?? '',
        off: json['off'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {'language': language, 'title': title, 'off': off};
}

const _unknownLanguages = {'', 'und', 'unknown'};

bool _isPartial(String title) =>
    title.toLowerCase().split(_notLetters).any(const {'forced', 'signs', 'songs'}.contains);

/// The track in [streams] that best matches what the user picked earlier in the show: -1 for "off",
/// null when there is no choice or this episode has no such track (the normal default then applies).
int? trackIndexForChoice(TrackChoice? choice, List<AudioAndSubStreamModel>? streams) {
  if (choice == null || streams == null) return null;
  if (choice.off) return -1;
  final keys = languageKeywords(choice.language);
  final known = !_unknownLanguages.contains(choice.language.trim().toLowerCase());
  int? best;
  var bestScore = -1;
  for (final stream in streams) {
    if (stream.index == -1) continue;
    final language = stream.language.trim().toLowerCase();
    final sameTitle = choice.title.isNotEmpty && stream.displayTitle == choice.title;
    final sameLanguage = known && keys.contains(language);
    final untagged = !known || _unknownLanguages.contains(language);
    if (!sameLanguage && !(untagged && sameTitle)) continue;
    // Same title wins (e.g. "Commentary"), then full-vs-forced; ties go to the first track.
    final score = (sameTitle ? 2 : 0) + (_isPartial(stream.displayTitle) == _isPartial(choice.title) ? 1 : 0);
    if (score > bestScore) {
      best = stream.index;
      bestScore = score;
    }
  }
  return best;
}

// ---------------------------------------------------------------- what the subtitle menus show
// Only English is used here, so every subtitle menu lists one track, named just "English": the best full English
// subtitle (a separate file first, as the server checks those are complete; then text over picture tracks; then
// regular over SDH/hearing-impaired). Forced/signs-only and commentary tracks are left out, and so is every other
// language. A track with no language tag is shown (as "Unknown") only when a video has no English at all.
// The full list stays in the models: the players match tracks to the video file by position, so only menus filter.

Set<String> _subTokens(SubStreamModel s) =>
    '${s.language} ${s.name} ${s.displayTitle}'.toLowerCase().split(_notLetters).toSet();

bool _subUntagged(SubStreamModel s) =>
    const {'', 'unknown', 'und', 'undefined', 'zxx'}.contains(s.language.toLowerCase().trim());

bool isEnglishSub(SubStreamModel s) {
  final l = s.language.toLowerCase().trim();
  return l == 'eng' || l == 'en' || l == 'english' || (_subUntagged(s) && _subTokens(s).contains('english'));
}

bool _subPartial(SubStreamModel s) {
  final t = _subTokens(s);
  return s.isForced || t.contains('forced') || t.contains('signs') || t.contains('songs') || t.contains('commentary');
}

int _subScore(SubStreamModel s) {
  final t = _subTokens(s);
  final hi = s.isHearingImpaired || t.contains('sdh') || t.contains('cc') || t.contains('hearing') || t.contains('hi');
  const text = {'subrip', 'srt', 'ass', 'ssa', 'webvtt', 'vtt', 'mov_text', 'text', 'ttml'};
  return (s.isExternal ? 4 : 0) + (text.contains(s.codec.toLowerCase()) ? 2 : 0) + (hi ? 0 : 1);
}

/// The subtitles a menu lists (without "Off"): the one English track, or untagged tracks when there is no English.
List<SubStreamModel> shownSubtitles(Iterable<SubStreamModel>? subs) {
  final real = (subs ?? const <SubStreamModel>[]).where((s) => s.index != -1).toList();
  final english = real.where(isEnglishSub).toList();
  final full = english.where((s) => !_subPartial(s)).toList();
  final pool = full.isNotEmpty ? full : english;
  if (pool.isNotEmpty) {
    return [pool.reduce((a, b) => _subScore(b) > _subScore(a) ? b : a)];
  }
  return real.where(_subUntagged).toList();
}

/// A subtitle's name in menus. A hidden track can still be the server's default, so it keeps its own title.
String subtitleName(SubStreamModel s, String off) => switch (s) {
      _ when s.index == -1 => off,
      _ when isEnglishSub(s) => 'English',
      _ when _subUntagged(s) => 'Unknown',
      _ => s.displayTitle,
    };
