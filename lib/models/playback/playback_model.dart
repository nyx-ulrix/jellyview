import 'package:flutter/material.dart' hide ConnectionState;

import 'package:background_downloader/background_downloader.dart';
import 'package:chopper/chopper.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/audio_model.dart';
import 'package:fladder/models/items/channel_model.dart';
import 'package:fladder/models/items/chapters_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/items/media_segments_model.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/items/season_model.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/models/items/trick_play_model.dart';
import 'package:fladder/models/playback/direct_playback_model.dart';
import 'package:fladder/models/playback/offline_playback_model.dart';
import 'package:fladder/models/playback/playback_options_dialogue.dart';
import 'package:fladder/models/playback/playback_queue_source.dart';
import 'package:fladder/models/playback/playback_queue_state.dart';
import 'package:fladder/models/playback/transcode_playback_model.dart';
import 'package:fladder/models/playback/tv_playback_model.dart';
import 'package:fladder/models/settings/video_player_settings.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/models/video_stream_model.dart';
import 'package:fladder/profiles/default_profile.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/service_provider.dart';
import 'package:fladder/providers/settings/video_player_settings_provider.dart';
import 'package:fladder/providers/show_tracks_provider.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/util/app_log.dart';
import 'package:fladder/util/bitrate_helper.dart';
import 'package:fladder/util/duration_extensions.dart';
import 'package:fladder/util/localization_helper.dart';
import 'package:fladder/util/map_bool_helper.dart';
import 'package:fladder/util/streams_selection.dart';
import 'package:fladder/wrappers/media_control_wrapper.dart';

export 'playback_queue_source.dart';

class Media {
  final String url;

  const Media({
    required this.url,
  });
}

extension PlaybackModelExtension on PlaybackModel? {
  SubStreamModel? get defaultSubStream {
    final streams = this?.subStreams;
    if (streams == null) return null;
    return streams.firstWhereOrNull((element) => element.index == this?.mediaStreams?.defaultSubStreamIndex) ??
        SubStreamModel.no();
  }

  AudioStreamModel? get defaultAudioStream {
    final streams = this?.audioStreams;
    if (streams == null) return null;
    return streams.firstWhereOrNull((element) => element.index == this?.mediaStreams?.defaultAudioStreamIndex) ??
        AudioStreamModel.no();
  }

  /// The track the next video follows. A track nobody picked gives way when that video has one in the language it
  /// should start in.
  AudioStreamModel? audioToFollow({required bool nextHasLanguageAudio}) {
    final playing = this?.mediaStreams;
    final picked = playing?.defaultAudioStreamIndex != this?.item.streamModel?.defaultAudioStreamIndex;
    return picked || !nextHasLanguageAudio ? playing?.currentAudioStream : null;
  }

  String? label(BuildContext context) => switch (this) {
        DirectPlaybackModel _ => PlaybackType.directStream.name(context),
        TranscodePlaybackModel _ => PlaybackType.transcode.name(context),
        OfflinePlaybackModel _ => PlaybackType.offline.name(context),
        TvPlaybackModel _ => PlaybackType.tv.name(context),
        _ => context.localized.unknown,
      };
}

class PlaybackModel {
  final ItemBaseModel item;
  final Media? media;
  final PlaybackQueueState playbackQueue;
  List<ItemBaseModel> get queue => playbackQueue.queue;
  List<ItemBaseModel> get nextUpQueue => playbackQueue.nextUpQueue;
  final PlaybackQueueSource? queueSource;
  final MediaSegmentsModel? mediaSegments;
  final PlaybackInfoResponse? playbackInfo;

  Map<Bitrate, bool> bitRateOptions;

  List<Chapter>? chapters = [];
  TrickPlayModel? trickPlay;

  Future<PlaybackModel?> updatePlaybackPosition(Duration position, bool isPlaying, Ref ref) =>
      throw UnimplementedError();
  Future<PlaybackModel?> playbackStarted(Duration position, Ref ref) => throw UnimplementedError();
  Future<PlaybackModel?> playbackStopped(Duration position, Duration? totalDuration, Ref ref) =>
      throw UnimplementedError();

  void dispose() {}

  final MediaStreamsModel? mediaStreams;
  List<SubStreamModel>? get subStreams => throw UnimplementedError();
  List<AudioStreamModel>? get audioStreams => throw UnimplementedError();

  bool get isAudioPlayback => item is AudioModel || item.type == FladderItemType.audio;

  Duration resolvedStopPosition(Duration position, Duration? totalDuration) {
    if (!isAudioPlayback) return position;
    return totalDuration ?? item.overview.runTime ?? position;
  }

  Future<Duration> resolvedStartPosition([Duration? requestedStartPosition]) async {
    if (isAudioPlayback) return Duration.zero;
    return requestedStartPosition ?? await startDuration() ?? Duration.zero;
  }

  Future<Duration>? startDuration() async => isAudioPlayback ? Duration.zero : item.userData.playBackPosition;

  PlaybackModel? updateUserData(UserData userData) => throw UnimplementedError();

  Future<PlaybackModel>? setSubtitle(SubStreamModel? model, MediaControlsWrapper player) => throw UnimplementedError();
  Future<PlaybackModel>? setAudio(AudioStreamModel? model, MediaControlsWrapper player) => throw UnimplementedError();
  Future<PlaybackModel>? setQualityOption(Map<Bitrate, bool> map) => throw UnimplementedError();

  PlaybackModel updatePlaybackQueue(PlaybackQueueState newQueue) => throw UnimplementedError();

  ItemBaseModel? get nextVideo => playbackQueue.nextItem(item.id);
  ItemBaseModel? get previousVideo => playbackQueue.previousItem(item.id);

  PlaybackModel copyWith() => throw UnimplementedError();

  PlaybackModel({
    required this.playbackInfo,
    this.mediaStreams,
    required this.item,
    required this.media,
    List<ItemBaseModel> queue = const [],
    PlaybackQueueState? playbackQueue,
    this.queueSource,
    this.bitRateOptions = const {},
    this.mediaSegments,
    this.chapters,
    this.trickPlay,
  }) : playbackQueue = playbackQueue ??
            PlaybackQueueState.fromQueue(
              queue,
              initialItemId: item.id,
            );
}

final playbackModelHelper = Provider<PlaybackModelHelper>((ref) {
  return PlaybackModelHelper(ref: ref);
});

class PlaybackModelHelper {
  PlaybackModelHelper({required this.ref});

  final Ref ref;

  JellyService get api => ref.read(jellyApiProvider);

  /// The video, and the stops before it was asked for: one that was closed doesn't stand in the way of the next.
  static (String, int)? _loading;
  static int _channelRequests = 0;
  static int _reloadRequests = 0;

  /// A video whose stream broke off: whichever request comes last has to load it again.
  static (String, int)? _broken;

  /// What is being watched. A channel's item is its programme, which changes while it plays.
  String? get _watchingId => switch (ref.read(playBackModel)) {
        TvPlaybackModel model => model.channel.id,
        final model => model?.item.id,
      };

  (Object, int, String?)? _preparing;

  /// Whether the next video or channel is being asked for, while the last one is still open.
  bool get preparing {
    final preparing = _preparing;
    return preparing != null &&
        preparing.$2 == ref.read(videoPlayerProvider).stopRequests &&
        preparing.$3 == _watchingId;
  }

  Future<T> _prepare<T>(Future<T> Function() make) async {
    final mine = _preparing = (Object(), ref.read(videoPlayerProvider).stopRequests, _watchingId);
    try {
      return await make();
    } finally {
      if (_preparing == mine) _preparing = null;
    }
  }

  Future<PlaybackModel?> loadNewVideo(ItemBaseModel newItem) async {
    // The next-up countdown and the end of the video can both ask for the same episode.
    final loading = (newItem.id, ref.read(videoPlayerProvider).stopRequests);
    if (_loading == loading) return null;
    _loading = loading;
    try {
      return await _loadNewVideo(newItem);
    } catch (e, stackTrace) {
      log('Could not load ${newItem.id}', name: 'player', error: e, stackTrace: stackTrace);
      if (_loading == loading) {
        ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: false));
      }
      return null;
    } finally {
      if (_loading == loading) _loading = null;
    }
  }

  Future<PlaybackModel?> _loadNewVideo(ItemBaseModel newItem) async {
    ref.read(videoPlayerProvider).pause();
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: true));
    final stopRequests = ref.read(videoPlayerProvider).stopRequests;
    final currentModel = ref.read(playBackModel);
    final watching = _watchingId;
    final newModel = await _prepare(() async =>
        await createPlaybackModel(
          null,
          newItem,
          oldModel: currentModel,
        ) ??
        await _createOfflinePlaybackModel(
          newItem,
          null,
          await ref.read(syncProvider.notifier).getSyncedItem(newItem.id),
          oldModel: currentModel,
        ));
    // Closed, or another video was picked meanwhile.
    if (ref.read(videoPlayerProvider).stopRequests != stopRequests ||
        _loading != (newItem.id, stopRequests) ||
        _watchingId != watching) {
      return null;
    }
    if (newModel == null) {
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: false));
      return null;
    }
    final advancedQueue = currentModel?.playbackQueue.advanceFromCurrentTo(currentModel.item.id, newItem.id);
    final modelToLoad = advancedQueue != null ? newModel.updatePlaybackQueue(advancedQueue) : newModel;
    await ref.read(videoPlayerProvider.notifier).loadPlaybackItem(modelToLoad, Duration.zero);
    return modelToLoad;
  }

  Future<void> loadTVChannel(ChannelModel? channel) async {
    if (channel == null) return;
    final request = ++_channelRequests;
    ref.read(videoPlayerProvider).pause();
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: true));
    final stopRequests = ref.read(videoPlayerProvider).stopRequests;
    final currentModel = ref.read(playBackModel);
    final watching = _watchingId;

    final newModel = await _prepare<PlaybackModel?>(() async {
      PlaybackModel? serverModel;
      try {
        serverModel = await createPlaybackModel(
          null,
          channel,
          forcedPlaybackType: PlaybackType.tv,
          oldModel: currentModel,
        ).timeout(const Duration(seconds: 8), onTimeout: () {
          return null;
        });
      } catch (e) {
        serverModel = null;
      }

      return serverModel ??
          await _createOfflinePlaybackModel(
            channel,
            null,
            await ref.read(syncProvider.notifier).getSyncedItem(channel.id),
            oldModel: currentModel,
          );
    });

    if (request != _channelRequests ||
        ref.read(videoPlayerProvider).stopRequests != stopRequests ||
        _watchingId != watching) {
      return;
    }
    if (newModel == null) {
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: false));
      return;
    }
    await ref.read(videoPlayerProvider.notifier).loadPlaybackItem(newModel, Duration.zero);
  }

  Future<OfflinePlaybackModel?> _createOfflinePlaybackModel(
    ItemBaseModel item,
    MediaStreamsModel? streamModel,
    SyncedItem? syncedItem, {
    PlaybackModel? oldModel,
    PlaybackQueueSource? queueSource,
  }) async {
    final ItemBaseModel? syncedItemModel = syncedItem?.itemModel;
    if (syncedItemModel == null || syncedItem == null || !await syncedItem.videoFile.exists()) return null;

    final children = await ref.read(syncProvider.notifier).getSiblings(syncedItem);

    final syncedItems = children.where((element) => element.videoFile.existsSync()).toList();
    final itemQueue = syncedItems.map((e) => e.itemModel).nonNulls;
    final streams = item.streamModel ?? syncedItemModel.streamModel;
    final showTracks = ref.read(showTracksProvider).forItem(syncedItemModel);

    return OfflinePlaybackModel(
      // The full item the app just loaded has the show name, logo and artwork; the download's saved copy
      // can lack them (that hid the title in the player). Use the saved copy only when offline.
      item: item.name.isNotEmpty ? item : syncedItemModel,
      syncedItem: syncedItem,
      trickPlay: syncedItem.trickPlayModel,
      mediaSegments: syncedItem.mediaSegments,
      media: Media(url: syncedItem.videoFile.path),
      queue: itemQueue.nonNulls.toList(),
      playbackQueue: oldModel?.playbackQueue,
      queueSource: queueSource ?? oldModel?.queueSource,
      syncedQueue: children,
      mediaStreams: streams?.copyWith(
        defaultAudioStreamIndex: trackIndexForChoice(showTracks.audio, streams.audioStreams),
        defaultSubStreamIndex: trackIndexForChoice(showTracks.subtitle, shownSubtitles(syncedItem.subtitles)),
      ),
    );
  }

  Future<PlaybackModel?> createPlaybackModel(
    BuildContext? context,
    ItemBaseModel? item, {
    PlaybackModel? oldModel,
    List<ItemBaseModel>? libraryQueue,
    PlaybackQueueSource? queueSource,
    bool showPlaybackOptions = false,
    PlaybackType? forcedPlaybackType,
    Duration? startPosition,
  }) async {
    try {
      if (item == null) return null;
      final userId = ref.read(userProvider)?.id;
      if (userId?.isEmpty == true) return null;

      // A downloaded file plays without the server: it gets 2 s to add its details (show queue, resume position).
      final onDevice = switch (item) {
        SeriesModel _ || SeasonModel _ => null,
        _ => await ref.read(syncProvider.notifier).getSyncedItem(item.id),
      };
      final ready = onDevice?.status == TaskStatus.complete;
      Future<T?> details<T>(Future<T> request) =>
          ready ? request.then<T?>((v) => v).timeout(const Duration(seconds: 2)).catchError((_) => null) : request;
      final itemRequest = ready ? details(api.usersUserIdItemsItemIdGet(itemId: item.id)) : null;

      // The whole show is only needed to pick an episode or for what comes after: not waited for before that.
      final queue = switch (oldModel?.queue ?? libraryQueue) {
        final known? => Future.value(known),
        null => details(collectQueue(item)).then((v) => v ?? <ItemBaseModel>[])..ignore(),
      };
      final effectiveQueueSource = oldModel?.queueSource ?? queueSource;

      final firstItemToPlay = switch (item) {
        SeriesModel _ || SeasonModel _ => ((await queue).whereType<EpisodeModel>().toList().nextUp),
        _ => item,
      };

      if (firstItemToPlay == null) return null;

      final fullItemResponse = await (itemRequest ?? api.usersUserIdItemsItemIdGet(itemId: firstItemToPlay.id));

      final fullItem = fullItemResponse?.body ?? (ready ? onDevice?.itemModel : null);

      if (fullItem == null) {
        return null;
      }

      SyncedItem? syncedItem = await ref.read(syncProvider.notifier).getSyncedItem(fullItem.id);

      final firstItemIsSynced = syncedItem != null && syncedItem.status == TaskStatus.complete;

      final actualStartPosition = startPosition ?? fullItem.userData.playBackPosition;

      final options = {
        PlaybackType.directStream,
        PlaybackType.transcode,
        if (firstItemIsSynced) PlaybackType.offline,
      };

      final isOffline = ref.read(offlineStateProvider);

      if (firstItemToPlay is AudioModel && firstItemIsSynced) {
        final offlinePlayback = await _createOfflinePlaybackModel(
          fullItem,
          item.streamModel,
          syncedItem,
          oldModel: oldModel,
          queueSource: effectiveQueueSource,
        );

        if (offlinePlayback != null) {
          return offlinePlayback;
        }
      }

      Future<PlaybackModel?> getOfflineModel() => _createOfflinePlaybackModel(
            fullItem,
            item.streamModel,
            syncedItem,
            oldModel: oldModel,
            queueSource: effectiveQueueSource,
          );

      Future<PlaybackModel?> getServerModel(PlaybackType type) => _createServerPlaybackModel(
            fullItem,
            item.streamModel,
            forcedPlaybackType ?? type,
            oldModel: oldModel,
            libraryQueue: queue,
            queueSource: effectiveQueueSource,
            startPosition: actualStartPosition,
          );

      // Downloaded: play the file straight away, in the same player with the full title and artwork
      // (getOfflineModel uses the item just loaded from the server when there is one). Streams only if the
      // file has gone. Long-pressing Play still offers the choice.
      if (firstItemIsSynced && !showPlaybackOptions) {
        return await getOfflineModel() ?? await getServerModel(PlaybackType.directStream);
      }

      if (showPlaybackOptions && !isOffline && context != null) {
        final playbackType = await showPlaybackTypeSelection(
          context: context,
          options: options,
        );

        if (!context.mounted) return null;

        return switch (playbackType) {
          PlaybackType.directStream || PlaybackType.transcode || PlaybackType.tv => await getServerModel(playbackType!),
          PlaybackType.offline => await getOfflineModel(),
          null => null,
        };
      }

      if (isOffline) {
        return await getOfflineModel();
      }

      return await getServerModel(PlaybackType.directStream) ?? await getOfflineModel();
    } catch (e) {
      log("Error creating playback model: ${e.toString()}");
      return null;
    }
  }

  Future<PlaybackModel?> _createServerPlaybackModel(
    ItemBaseModel item,
    MediaStreamsModel? streamModel,
    PlaybackType? type, {
    PlaybackModel? oldModel,
    required Future<List<ItemBaseModel>> libraryQueue,
    PlaybackQueueSource? queueSource,
    Duration? startPosition,
  }) async {
    try {
      final userId = ref.read(userProvider)?.id;
      if (userId?.isEmpty == true) return null;

      // The faster route (local or remote) is picked as playback starts, before the stream is requested.
      if (item is! ChannelModel) {
        await ref.read(connectivityStatusProvider.notifier).pickRoute(item.id, audio: item is AudioModel);
      }

      final segments = api.mediaSegmentsGet(id: item.id)..ignore();
      final trickPlayRequest = api.getTrickPlay(item: item, ref: ref)..ignore();

      // Items from a list can come without their tracks: those of the full item are used then.
      final newStreamModel = streamModel?.versionStreams.isNotEmpty == true ? streamModel : item.streamModel;
      final videoPlayerSettings = ref.read(videoPlayerSettingsProvider);
      final maxBitRate = selectPlaybackBitrate(
        homeInternet: ref.read(connectivityStatusProvider).homeInternet,
        maxHomeBitrate: videoPlayerSettings.maxHomeBitrate,
        maxInternetBitrate: videoPlayerSettings.maxInternetBitrate,
      );

      Map<Bitrate, bool> qualityOptions = getVideoQualityOptions(
        VideoQualitySettings(
          maxBitRate: maxBitRate,
          videoBitRate: newStreamModel?.videoStreams.firstOrNull?.bitRate ?? 0,
          videoCodec: newStreamModel?.videoStreams.firstOrNull?.codec,
        ),
      );

      // What was picked earlier in this show comes first, then the usual server / previous-episode rules.
      final showTracks = ref.read(showTracksProvider).forItem(item);

      // Lists also lack the details that mark a movie as anime, so the starting track comes from the full item.
      final fullVersion = item.streamModel?.versionStreams.elementAtOrNull(newStreamModel?.versionStreamIndex ?? 0);
      final startingAudio = newStreamModel?.audioPicked == true
          ? newStreamModel?.defaultAudioStreamIndex
          : fullVersion?.defaultAudioStreamIndex ?? newStreamModel?.defaultAudioStreamIndex;

      final audioStreamIndex = trackIndexForChoice(showTracks.audio, newStreamModel?.audioStreams) ??
          selectAudioStream(
              ref.read(userProvider.select((value) => value?.userConfiguration?.rememberAudioSelections ?? true)),
              oldModel.audioToFollow(nextHasLanguageAudio: fullVersion?.hasLanguageAudio ?? false),
              newStreamModel?.audioStreams,
              startingAudio);

      // Only the track the menus show, never a hidden one.
      final shownSubs = newStreamModel == null ? null : shownSubtitles(newStreamModel.subStreams);
      final subStreamIndex = trackIndexForChoice(showTracks.subtitle, shownSubs) ??
          selectSubStream(
              ref.read(userProvider.select((value) => value?.userConfiguration?.rememberSubtitleSelections ?? true)),
              oldModel?.mediaStreams?.currentSubStream,
              shownSubs,
              newStreamModel?.defaultSubStreamIndex);

//Native player does not allow for loading external subtitles with transcoding
      final isNativePlayer =
          ref.read(videoPlayerSettingsProvider.select((value) => value.wantedPlayer == PlayerOptions.nativePlayer));
      final isExternalSub = newStreamModel?.currentSubStream?.isExternal == true;

      final Response<PlaybackInfoResponse> response = await api.itemsItemIdPlaybackInfoPost(
        itemId: item.id,
        body: PlaybackInfoDto(
          startTimeTicks: startPosition?.toRuntimeTicks,
          audioStreamIndex: audioStreamIndex,
          subtitleStreamIndex: subStreamIndex,
          enableTranscoding: true,
          autoOpenLiveStream: true,
          deviceProfile: type != PlaybackType.tv ? ref.read(videoProfileProvider) : null,
          userId: userId,
          enableDirectPlay: type != PlaybackType.transcode,
          enableDirectStream: type != PlaybackType.transcode,
          alwaysBurnInSubtitleWhenTranscoding: isNativePlayer && isExternalSub,
          maxStreamingBitrate: qualityOptions.enabledFirst.keys.firstOrNull?.bitRate,
          mediaSourceId: newStreamModel?.currentVersionStream?.id,
        ),
      );

      PlaybackInfoResponse? playbackInfo = response.body;

      if (playbackInfo == null) {
        return null;
      }

      final mediaSource = playbackInfo.mediaSources?[newStreamModel?.versionStreamIndex ?? 0];

      if (mediaSource == null) {
        return null;
      }

      final mediaStreamsWithUrls = MediaStreamsModel.fromMediaStreamsList(playbackInfo.mediaSources, ref).copyWith(
        defaultAudioStreamIndex: audioStreamIndex,
        defaultSubStreamIndex: subStreamIndex,
      );

      final mediaSegments = await segments;
      final trickPlayResp = await trickPlayRequest;
      final queue = await libraryQueue;

      final trickPlay = trickPlayResp?.body;
      final chapters = item.overview.chapters ?? [];

      final mediaPath = isValidVideoUrl(mediaSource.path ?? "");

      if (type == PlaybackType.tv && mediaPath != null) {
        final tvModel = TvPlaybackModel(
          channel: item as ChannelModel,
          isNativePlayerBackend: isNativePlayer,
          item: item,
          queue: queue,
          playbackQueue: oldModel?.playbackQueue,
          queueSource: queueSource,
          playbackInfo: playbackInfo,
          media: Media(url: mediaPath),
        );
        return tvModel;
      }

      if ((mediaSource.supportsDirectStream ?? false) || (mediaSource.supportsDirectPlay ?? false)) {
        final Map<String, String?> directOptions = {
          'Static': 'true',
          'mediaSourceId': mediaSource.id,
          'ApiKey': ref.read(userProvider)?.credentials.token,
        };

        if (mediaSource.eTag != null) {
          directOptions['Tag'] = mediaSource.eTag;
        }

        if (mediaSource.liveStreamId != null) {
          directOptions['LiveStreamId'] = mediaSource.liveStreamId;
        }

        final playbackUrl = buildServerUrl(
          ref,
          pathSegments: ['Videos', mediaSource.id!, 'stream'],
          queryParameters: directOptions,
        );

        return DirectPlaybackModel(
          item: item,
          queue: queue,
          playbackQueue: oldModel?.playbackQueue,
          queueSource: queueSource,
          mediaSegments: mediaSegments?.body,
          chapters: chapters,
          playbackInfo: playbackInfo,
          trickPlay: trickPlay,
          media: Media(url: mediaPath ?? playbackUrl),
          mediaStreams: mediaStreamsWithUrls,
          bitRateOptions: qualityOptions,
        );
      } else if ((mediaSource.supportsTranscoding ?? false) && mediaSource.transcodingUrl != null) {
        return TranscodePlaybackModel(
          item: item,
          queue: queue,
          playbackQueue: oldModel?.playbackQueue,
          queueSource: queueSource,
          mediaSegments: mediaSegments?.body,
          chapters: chapters,
          trickPlay: trickPlay,
          playbackInfo: playbackInfo,
          media: Media(url: buildServerUrl(ref, relativeUrl: mediaSource.transcodingUrl)),
          mediaStreams: mediaStreamsWithUrls,
          bitRateOptions: qualityOptions,
        );
      }
      return null;
    } catch (e) {
      log(e.toString());
      return null;
    }
  }

  String? isValidVideoUrl(String path) {
    Uri? uri = Uri.tryParse(path);
    // Network streams only: a server-supplied file:// or mpv pseudo-protocol must not open local files.
    const allowed = {'http', 'https', 'rtsp', 'rtmp', 'rtp', 'udp'};
    return (uri != null && allowed.contains(uri.scheme.toLowerCase()) && uri.hasAuthority) ? path : null;
  }

  Future<List<ItemBaseModel>> collectQueue(ItemBaseModel model) async {
    switch (model) {
      case EpisodeModel _:
      case SeriesModel _:
      case SeasonModel _:
        List<EpisodeModel> episodeList = ((await fetchEpisodesFromSeries(model.streamId)).body ?? [])
          ..removeWhere((element) => element.status != EpisodeStatus.available);
        return episodeList;
      default:
        return [];
    }
  }

  Future<Response<List<EpisodeModel>>> fetchEpisodesFromSeries(String seriesId) async {
    final response = await api.showsSeriesIdEpisodesGet(
      seriesId: seriesId,
      fields: [
        ItemFields.overview,
        ItemFields.originaltitle,
        ItemFields.mediastreams,
        ItemFields.mediasources,
        ItemFields.mediasourcecount,
        ItemFields.width,
        ItemFields.height,
      ],
    );
    return Response(response.base, (response.body?.items?.map((e) => EpisodeModel.fromBaseDto(e, ref)).toList() ?? []));
  }

  /// Puts [from] with another track or quality in place, and loads it again where that is needed. False when it was
  /// closed or replaced meanwhile: the late answer would put it over the video playing by then.
  /// [audio] or [subtitle] says which track it is about: the other may have been changed while this one waited.
  Future<bool> change(
    PlaybackModel? from,
    Future<PlaybackModel?>? changing, {
    bool audio = false,
    bool subtitle = false,
  }) async {
    final stopRequests = ref.read(videoPlayerProvider).stopRequests;
    bool stillPlaying() =>
        ref.read(videoPlayerProvider).stopRequests == stopRequests && ref.read(playBackModel)?.item.id == from?.item.id;
    final made = await changing;
    if (made == null || !stillPlaying()) return false;
    final now = ref.read(playBackModel);
    final streams = now?.mediaStreams?.copyWith(
      defaultAudioStreamIndex: (audio ? made : now).mediaStreams?.defaultAudioStreamIndex,
      defaultSubStreamIndex: (subtitle ? made : now).mediaStreams?.defaultSubStreamIndex,
    );
    final bitRates = audio || subtitle ? null : made.bitRateOptions;
    final changed = switch (now) {
      DirectPlaybackModel now => now.copyWith(mediaStreams: () => streams, bitRateOptions: bitRates),
      TranscodePlaybackModel now => now.copyWith(mediaStreams: () => streams, bitRateOptions: bitRates),
      OfflinePlaybackModel now => now.copyWith(mediaStreams: () => streams),
      _ => made,
    };
    ref.read(playBackModel.notifier).update((state) => changed);
    await shouldReload(changed);
    return stillPlaying();
  }

  /// Asks for the stream again after a change of quality; [always] also when it stays the same kind of stream.
  Future<void> shouldReload(PlaybackModel playbackModel, {bool always = false, Duration? position}) async {
    // A channel has no other quality or tracks to ask for.
    if (playbackModel is OfflinePlaybackModel || (playbackModel is TvPlaybackModel && !always)) {
      return;
    }

    final item = playbackModel.item;

    final userId = ref.read(userProvider)?.id;
    if (userId?.isEmpty == true) return;

    final currentPosition = position ?? ref.read(mediaPlaybackProvider).position;
    final stopRequests = ref.read(videoPlayerProvider).stopRequests;
    final request = ++_reloadRequests;
    if (always) _broken = (item.id, stopRequests);

    final audioIndex = selectAudioStream(
        ref.read(userProvider.select((value) => value?.userConfiguration?.rememberAudioSelections ?? true)),
        playbackModel.mediaStreams?.currentAudioStream,
        playbackModel.audioStreams,
        playbackModel.mediaStreams?.defaultAudioStreamIndex);
    final subIndex = selectSubStream(
        ref.read(userProvider.select((value) => value?.userConfiguration?.rememberSubtitleSelections ?? true)),
        playbackModel.mediaStreams?.currentSubStream,
        playbackModel.subStreams == null
            ? null
            : shownSubtitles(playbackModel.subStreams), // only the shown English track
        playbackModel.mediaStreams?.defaultSubStreamIndex);

    Response<PlaybackInfoResponse> response = await api.itemsItemIdPlaybackInfoPost(
      itemId: item.id,
      body: PlaybackInfoDto(
        startTimeTicks: currentPosition.toRuntimeTicks,
        audioStreamIndex: audioIndex,
        enableDirectPlay: true,
        enableDirectStream: true,
        subtitleStreamIndex: subIndex,
        enableTranscoding: true,
        autoOpenLiveStream: true,
        deviceProfile: ref.read(videoProfileProvider),
        userId: userId,
        maxStreamingBitrate: playbackModel.bitRateOptions.enabledFirst.entries.firstOrNull?.key.bitRate,
        mediaSourceId: playbackModel.mediaStreams?.currentVersionStream?.id,
      ),
    );

    PlaybackInfoResponse playbackInfo = response.bodyOrThrow;

    final mediaSource = playbackInfo.mediaSources?.first;

    final mediaStreamsWithUrls = MediaStreamsModel.fromMediaStreamsList(playbackInfo.mediaSources, ref).copyWith(
      defaultAudioStreamIndex: audioIndex,
      defaultSubStreamIndex: subIndex,
    );

    if (mediaSource == null) return;

    PlaybackModel? newModel;

    if ((mediaSource.supportsDirectStream ?? false) || (mediaSource.supportsDirectPlay ?? false)) {
      final Map<String, String?> directOptions = {
        'Static': 'true',
        'mediaSourceId': mediaSource.id,
        'ApiKey': ref.read(userProvider)?.credentials.token,
      };

      if (mediaSource.eTag != null) {
        directOptions['Tag'] = mediaSource.eTag;
      }

      if (mediaSource.liveStreamId != null) {
        directOptions['LiveStreamId'] = mediaSource.liveStreamId;
      }

      final directPlay = buildServerUrl(
        ref,
        pathSegments: ['Videos', mediaSource.id ?? '', 'stream'],
        queryParameters: directOptions,
      );

      final mediaPath = isValidVideoUrl(mediaSource.path ?? "");

      newModel = DirectPlaybackModel(
        item: playbackModel.item,
        queue: playbackModel.queue,
        playbackQueue: playbackModel.playbackQueue,
        mediaSegments: playbackModel.mediaSegments,
        chapters: playbackModel.chapters,
        playbackInfo: playbackInfo,
        trickPlay: playbackModel.trickPlay,
        media: Media(url: mediaPath ?? directPlay),
        mediaStreams: mediaStreamsWithUrls,
        bitRateOptions: playbackModel.bitRateOptions,
      );
    } else if ((mediaSource.supportsTranscoding ?? false) && mediaSource.transcodingUrl != null) {
      newModel = TranscodePlaybackModel(
        item: playbackModel.item,
        queue: playbackModel.queue,
        playbackQueue: playbackModel.playbackQueue,
        mediaSegments: playbackModel.mediaSegments,
        chapters: playbackModel.chapters,
        playbackInfo: playbackInfo,
        trickPlay: playbackModel.trickPlay,
        media: Media(url: buildServerUrl(ref, relativeUrl: mediaSource.transcodingUrl)),
        mediaStreams: mediaStreamsWithUrls,
        bitRateOptions: playbackModel.bitRateOptions,
      );
    }
    if (newModel == null) return;
    // Closed or changed while the server answered: it would play on with no screen to see it on.
    if (request != _reloadRequests ||
        ref.read(videoPlayerProvider).stopRequests != stopRequests ||
        ref.read(playBackModel)?.item.id != item.id) {
      return;
    }
    final broken = _broken == (item.id, stopRequests);
    if (broken || newModel.runtimeType != playbackModel.runtimeType || newModel is TranscodePlaybackModel) {
      _broken = null;
      await ref.read(videoPlayerProvider.notifier).loadPlaybackItem(
            newModel,
            // It played on, or was moved, while the server answered.
            broken ? currentPosition : ref.read(mediaPlaybackProvider).position,
            play: ref.read(videoPlayerProvider).wantsPlaying,
          );
    }
  }
}
