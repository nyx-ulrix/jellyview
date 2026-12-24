import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:fladder/l10n/generated/app_localizations.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/episode_model.dart';
import 'package:fladder/models/items/series_model.dart';
import 'package:fladder/util/notification_helpers.dart';

part 'notification_model.freezed.dart';
part 'notification_model.g.dart';

@freezed
abstract class NotificationModel with _$NotificationModel {
  const factory NotificationModel({
    required String key,
    required String id,
    int? childCount,
    String? image,
    required String title,
    String? subtitle,
    required String payLoad,
  }) = _NotificationModel;

  factory NotificationModel.fromJson(Map<String, dynamic> json) => _$NotificationModelFromJson(json);

  static List<NotificationModel> createList(
    List<ItemBaseModel> items,
    AppLocalizations l10n, {
    String? userId,
    String? serverId,
  }) =>
      items.map((e) => _fromItem(e, l10n, userId: userId, serverId: serverId)).nonNulls.toList();

  static NotificationModel? _fromItem(dynamic item, AppLocalizations l10n, {String? userId, String? serverId}) {
    switch (item) {
      case ItemBaseModel it:
        return switch (it) {
          EpisodeModel episode => NotificationModel(
              key: episode.childCount != null ? '${episode.id}#c=${episode.childCount}' : episode.id,
              id: episode.id,
              childCount: episode.childCount,
              image: episode.images?.primary?.path ?? episode.getPosters?.primary?.path,
              title: episode.title,
              subtitle: episode.episodeLabel(l10n),
              payLoad: NotificationHelpers.buildDetailsDeepLink(episode.id, userId: userId, serverId: serverId),
            ),
          SeriesModel series => NotificationModel(
              key: series.childCount != null ? '${series.id}#c=${series.childCount}' : series.id,
              id: series.id,
              childCount: series.childCount,
              image: series.images?.primary?.path ?? series.getPosters?.primary?.path,
              title: series.detailedName(l10n),
              subtitle: l10n.notificationNewEpisodes,
              payLoad: NotificationHelpers.buildDetailsDeepLink(series.id, userId: userId, serverId: serverId),
            ),
          _ => NotificationModel(
              key: it.id,
              id: it.id,
              childCount: it.childCount,
              image: it.images?.primary?.path ?? it.getPosters?.primary?.path,
              title: it.title,
              subtitle: it.subText,
              payLoad: NotificationHelpers.buildDetailsDeepLink(it.id, userId: userId, serverId: serverId),
            )
        };
    }
    return null;
  }
}
