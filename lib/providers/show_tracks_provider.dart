import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/providers/settings_sync_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/util/streams_selection.dart';

final showTracksProvider = Provider<ShowTracks>(ShowTracks.new);

/// Remembers the audio and subtitle track picked in any episode, for the rest of that show.
class ShowTracks {
  const ShowTracks(this.ref);

  final Ref ref;

  static const storageKey = 'showTracks';

  /// The last text read and what it says: this is asked for every episode of a list. Not to be changed in place.
  static (String, Map<String, dynamic>)? _parsed;

  Map<String, dynamic> _load() {
    final raw = ref.read(sharedPreferencesProvider).getString(storageKey);
    if (raw == null) return const {};
    final parsed = _parsed;
    if (parsed != null && parsed.$1 == raw) return parsed.$2;
    final all = jsonDecode(raw) as Map<String, dynamic>;
    _parsed = (raw, all);
    return all;
  }

  ({TrackChoice? audio, TrackChoice? subtitle}) forShow(String? seriesId) {
    final show = seriesId == null ? null : _load()[seriesId] as Map<String, dynamic>?;
    TrackChoice? choice(String key) {
      final json = show?[key] as Map<String, dynamic>?;
      return json == null ? null : TrackChoice.fromJson(json);
    }

    return (audio: choice('audio'), subtitle: choice('subtitle'));
  }

  ({TrackChoice? audio, TrackChoice? subtitle}) forItem(ItemBaseModel item) =>
      forShow(item is EpisodeModel ? item.parentId : null);

  void save(ItemBaseModel item, {AudioStreamModel? audio, SubStreamModel? subtitle}) {
    final seriesId = item is EpisodeModel ? item.parentId : null;
    if (seriesId == null || (audio == null && subtitle == null)) return;
    final all = {..._load()};
    all[seriesId] = {
      ...?(all[seriesId] as Map<String, dynamic>?),
      // Muting one episode shouldn't mute the show.
      if (audio != null && audio.index != -1) 'audio': TrackChoice.of(audio).toJson(),
      if (subtitle != null) 'subtitle': TrackChoice.of(subtitle).toJson(),
    };
    ref.read(sharedPreferencesProvider).setString(storageKey, jsonEncode(all));
    ref.read(settingsSyncProvider).scheduleUpload();
  }

  /// For the track pickers on the details pages, which change the default index before playback.
  void saveChanged(ItemBaseModel item, MediaStreamsModel before, MediaStreamsModel after) {
    if (before.versionStreamIndex != after.versionStreamIndex) return;
    save(
      item,
      audio: before.defaultAudioStreamIndex != after.defaultAudioStreamIndex ? after.currentAudioStream : null,
      subtitle: before.defaultSubStreamIndex != after.defaultSubStreamIndex ? after.currentSubStream : null,
    );
  }
}
