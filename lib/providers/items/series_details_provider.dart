import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart' as logging;

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/items/season_model.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/models/items/special_feature_model.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/related_provider.dart';
import 'package:fladder/providers/service_provider.dart';
import 'package:fladder/util/app_log.dart';

final seriesDetailsProvider =
    StateNotifierProvider.autoDispose.family<SeriesDetailViewNotifier, SeriesModel?, String>((ref, id) {
  return SeriesDetailViewNotifier(ref);
});

class SeriesDetailViewNotifier extends StateNotifier<SeriesModel?> {
  SeriesDetailViewNotifier(this.ref) : super(null);

  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);

  Future<Response?> fetchDetails(ItemBaseModel seriesModel) async {
    try {
      if (seriesModel is SeriesModel) {
        state = state ?? seriesModel;
      }
      // Asked for together, shown as they arrive.
      final seasonsRequest = api.showsSeriesIdSeasonsGet(
        seriesId: seriesModel.id,
        enableUserData: false,
      )..ignore();
      final episodesRequest = api.showsSeriesIdEpisodesGet(
        seriesId: seriesModel.id,
        enableUserData: true,
        fields: [
          ItemFields.mediastreams,
          ItemFields.mediasources,
          ItemFields.overview,
          ItemFields.candownload,
        ],
      )..ignore();
      final specialFeaturesRequest = api.itemsItemIdSpecialFeaturesGet(itemId: seriesModel.id)..ignore();
      final relatedRequest = ref.read(relatedUtilityProvider).relatedContent(seriesModel.id)..ignore();

      SeriesModel? newState;
      final response = await api.usersUserIdItemsItemIdGet(itemId: seriesModel.id);
      if (response.body == null) return null;
      newState = (response.bodyOrThrow as SeriesModel).copyWith(
        related: state?.related ?? const [],
        availableEpisodes: state?.availableEpisodes ?? const [],
        seasons: state?.seasons ?? const [],
        canDownload: state?.canDownload ?? false,
      );

      state = newState;

      final seasons = await seasonsRequest;
      final episodes = await episodesRequest;

      final newEpisodes = EpisodeModel.episodesFromDto(
        episodes.body?.items,
        ref,
      );

      List<BaseItemDto> specialFeatures;
      try {
        specialFeatures = (await specialFeaturesRequest).body ?? [];
      } on Exception catch (e, s) {
        specialFeatures = [];
        log("Failed to get special features for series id ${seriesModel.id} due to $e",
            level: logging.Level.WARNING.value, error: e, stackTrace: s);
      }

      final episodesCanDownload = newEpisodes.any((episode) => episode.canDownload == true);

      newState = newState.copyWith(
          seasons: SeasonModel.seasonsFromDto(seasons.body?.items, ref).map(
            (element) {
              final unPlayedCount = newEpisodes
                  .where((episode) =>
                      episode.season == element.season &&
                      episode.status == EpisodeStatus.available &&
                      episode.userData.played == false)
                  .length;
              return element.copyWith(
                canDownload: true,
                episodes: newEpisodes.where((episode) => episode.season == element.season).toList(),
                userData: UserData(
                  unPlayedItemCount: unPlayedCount,
                  played: unPlayedCount == 0,
                ),
              );
            },
          ).toList(),
          specialFeatures: SpecialFeatureModel.specialFeaturesFromDto(specialFeatures, ref));

      newState = newState.copyWith(
        canDownload: episodesCanDownload,
        availableEpisodes: newEpisodes,
      );

      state = newState;

      final related = await relatedRequest;
      state = state?.copyWith(
        related: related.body,
      );
      return response;
    } catch (e) {
      log("Error fetching series details: $e");
      return null;
    }
  }

  void updateEpisodeInfo(EpisodeModel episode) {
    final index = state?.availableEpisodes?.indexWhere((e) => e.id == episode.id);

    final newList = state?.availableEpisodes?.toList() ?? [];
    newList[index ?? 0] = episode;

    if (index != null) {
      state = state?.copyWith(
        availableEpisodes: newList,
      );
    }
  }

  void setCurrentEpisode(EpisodeModel? episodeModel) {
    state = state?.copyWith(selectedEpisode: episodeModel);
  }
}
