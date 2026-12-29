import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/items/movie_model.dart';
import 'package:fladder/models/playback/direct_playback_model.dart';
import 'package:fladder/models/playback/offline_playback_model.dart';
import 'package:fladder/models/playback/playback_model.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/settings_sync_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/show_tracks_provider.dart';
import 'package:fladder/providers/user_provider.dart';

class _NoSync implements SettingsSync {
  @override
  void scheduleUpload() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _ref = Provider<Ref>((ref) => ref);

MediaStream audio(int index, String? language, [String title = '', bool isDefault = false]) => MediaStream(
    type: MediaStreamType.audio, index: index, language: language, displayTitle: title, isDefault: isDefault);

MediaStream sub(int index, String language) =>
    MediaStream(type: MediaStreamType.subtitle, index: index, language: language, displayTitle: language);

void main() {
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
      settingsSyncProvider.overrideWithValue(_NoSync()),
      userProvider.overrideWith(User.new),
    ]);
  });
  tearDown(() => container.dispose());

  BaseItemDto dto(List<MediaStream> streams,
          {int? serverDefault,
          List<String>? genres,
          List<String>? tags,
          List<String>? countries,
          String path = '/data/media/movies/A/A.mkv'}) =>
      BaseItemDto(
        id: 'id',
        name: 'A',
        seriesId: 'show',
        genres: genres,
        tags: tags,
        productionLocations: countries,
        mediaSources: [
          MediaSourceInfo(id: 'id', path: path, defaultAudioStreamIndex: serverDefault, mediaStreams: streams),
        ],
      );
  MediaStreamsModel movie(BaseItemDto item) => MovieModel.fromBaseDto(item, container.read(_ref)).mediaStreams;
  EpisodeModel episode(BaseItemDto item) => EpisodeModel.fromBaseDto(item, container.read(_ref));

  final dual = [audio(1, 'jpn', 'Japanese', true), audio(2, 'eng', 'English'), sub(3, 'eng')];

  test('a movie starts in English, whatever the default track and the way English is tagged', () {
    for (final tag in ['eng', 'en', 'en-US', 'English']) {
      final streams = movie(dto([audio(1, 'chi', 'Mandarin', true), audio(2, tag)], serverDefault: 1));
      expect(streams.defaultAudioStreamIndex, 2, reason: tag);
    }
    final untagged = dto([audio(1, 'chi', '', true), audio(2, null, 'English 5.1')], serverDefault: 1);
    expect(movie(untagged).defaultAudioStreamIndex, 2);
  });

  test('anime starts in Japanese: by folder, genre, tag, or animation from Japan', () {
    final english = [audio(1, 'eng', 'English', true), audio(2, 'ja')];
    int? start({List<String>? genres, List<String>? tags, List<String>? countries}) =>
        movie(dto(english, serverDefault: 1, genres: genres, tags: tags, countries: countries)).defaultAudioStreamIndex;
    expect(start(genres: ['Anime']), 2);
    expect(start(tags: ['anime']), 2);
    expect(start(genres: ['Animation'], countries: ['Japan']), 2);
    expect(start(genres: ['Animation'], countries: ['United States of America']), 1);
    expect(start(genres: ['Drama'], countries: ['Japan']), 1);

    for (final path in ['/data/media/anime/S/S01E01.mkv', r'D:\Anime\S\S01E01.mkv']) {
      expect(episode(dto(english, serverDefault: 1, path: path)).mediaStreams.defaultAudioStreamIndex, 2);
    }
    expect(episode(dto(dual, serverDefault: 1, path: '/tv/S/E.mkv')).mediaStreams.defaultAudioStreamIndex, 2);
  });

  test('without the language, or with only commentary in it, the server default stays', () {
    expect(movie(dto([audio(1, 'fre'), audio(2, 'kor')], serverDefault: 2)).defaultAudioStreamIndex, 2);
    final commentary = [audio(1, 'eng', 'Director Commentary'), audio(2, 'kor')];
    expect(movie(dto(commentary, serverDefault: 2)).defaultAudioStreamIndex, 2);
  });

  test('the main track wins over commentary and audio description', () {
    final streams = [
      audio(1, 'eng', 'Commentary', true),
      audio(2, 'eng', 'English - Audio Description'),
      audio(3, 'eng', 'English - Stereo'),
      audio(4, 'eng', 'English - 5.1', true),
    ];
    expect(movie(dto(streams, serverDefault: 1)).defaultAudioStreamIndex, 4);
    expect(movie(dto(streams.sublist(0, 3), serverDefault: 1)).defaultAudioStreamIndex, 3);
  });

  test("the user's own pick is kept for the rest of the show", () {
    final item = dto(dual, serverDefault: 1);
    final first = episode(item);
    expect(first.mediaStreams.defaultAudioStreamIndex, 2);
    container.read(showTracksProvider).save(first, audio: first.mediaStreams.audioStreams.first);
    expect(episode(item).mediaStreams.defaultAudioStreamIndex, 1);
  });

  test('a pick on the details page is told apart from the starting track', () {
    final streams = movie(dto(dual, serverDefault: 1));
    expect(streams.audioPicked, isFalse);
    expect(streams.copyWith(defaultAudioStreamIndex: 1).audioPicked, isTrue);
  });

  test('the next video follows a track the user picked, not one that merely happened to play', () {
    final item =
        MovieModel.fromBaseDto(dto([audio(1, 'jpn'), audio(2, 'kor')], serverDefault: 1), container.read(_ref));
    final untouched = DirectPlaybackModel(item: item, media: null, mediaStreams: item.mediaStreams);
    expect(untouched.audioToFollow(nextHasLanguageAudio: true), isNull);
    expect(untouched.audioToFollow(nextHasLanguageAudio: false)?.index, 1);
    final picked = untouched.copyWith(mediaStreams: () => item.mediaStreams.copyWith(defaultAudioStreamIndex: 2));
    expect(picked.audioToFollow(nextHasLanguageAudio: true)?.index, 2);
  });

  test('a download starts the same way, and a shrunk one lists only the track it carries', () {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final item = MovieModel.fromBaseDto(dto(dual, serverDefault: 1), container.read(_ref));
    OfflinePlaybackModel download() => OfflinePlaybackModel(
        item: item,
        media: null,
        mediaStreams: item.mediaStreams,
        syncedItem: SyncedItem(id: 'id', path: dir.path, userId: 'user'));
    expect(download().audioStreams.map((e) => e.index), [-1, 1, 2]);
    expect(download().defaultAudioStream?.index, 2);
    File('${dir.path}/overlay.json').writeAsStringSync('{"isTranscoded": true}');
    expect(download().audioStreams.map((e) => e.index), [-1, 2]);
  });

  test('the subtitle stays the English one', () {
    expect(movie(dto(dual, serverDefault: 1)).defaultSubStreamIndex, 3);
    expect(movie(dto(dual, serverDefault: 1, genres: ['Anime'])).defaultSubStreamIndex, 3);
  });
}
