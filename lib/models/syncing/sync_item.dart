import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:path/path.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/chapters_model.dart';
import 'package:fladder/models/items/images_models.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/items/media_segments_model.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/items/photos_model.dart';
import 'package:fladder/models/items/trick_play_model.dart';
import 'package:fladder/models/syncing/transcode_download_model.dart';
import 'package:fladder/util/app_log.dart';
import 'package:fladder/util/localization_helper.dart';

part 'sync_item.freezed.dart';

@Freezed(copyWith: true)
abstract class SyncedItem with _$SyncedItem {
  const SyncedItem._();

  factory SyncedItem({
    required String id,
    @Default(false) bool syncing,
    String? parentId,
    required String userId,
    String? path,
    @Default(false) bool markedForDelete,
    String? sortName,
    int? fileSize,
    String? videoFileName,
    MediaSegmentsModel? mediaSegments,
    TrickPlayModel? fTrickPlayModel,
    ImagesData? fImages,
    @Default([]) List<Chapter> fChapters,
    @Default([]) List<SubStreamModel> subtitles,
    @Default(false) bool unSyncedData,
    @UserDataJsonSerializer() UserData? userData,
    TranscodeDownloadModel? transcodeDownloadModel,
    // ignore: invalid_annotation_target
    @JsonKey(includeFromJson: false, includeToJson: false) ItemBaseModel? itemModel,
  }) = _SyncItem;

  static String trickPlayPath = "TrickPlay";
  static String chaptersPath = "Chapters";

  List<Chapter> get chapters => fChapters.map((e) => e.copyWith(imageUrl: joinAll({"$path", e.imageUrl}))).toList();

  ImagesData? get images => fImages?.copyWith(
        primary: () => fImages?.primary?.copyWith(path: joinAll(["$path", "${fImages?.primary?.path}"])),
        logo: () => fImages?.logo?.copyWith(path: joinAll(["$path", "${fImages?.logo?.path}"])),
        backDrop: () => fImages?.backDrop?.map((e) => e.copyWith(path: joinAll(["$path", (e.path)]))).toList(),
      );

  TrickPlayModel? get trickPlayModel => fTrickPlayModel?.copyWith(
      images: fTrickPlayModel?.images
              .map(
                (trickPlayPath) => joinAll(["$path", trickPlayPath]),
              )
              .toList() ??
          []);

  File get dataFile => File(joinAll(["$path", "data.json"]));
  File get overlayFile => File(joinAll(["$path", "overlay.json"]));
  File get lyricsFile => File(joinAll(["$path", "lyrics.json"]));

  Future<List<String>> getPlaylistChildIdsAsync() async {
    if (!overlayFile.existsSync()) return [];
    try {
      final content = await overlayFile.readAsString();
      final overlay = jsonDecode(content) as Map<String, dynamic>;
      final ids = overlay['playlistChildIds'];
      if (ids is List) return ids.whereType<String>().toList();
    } catch (_) {}
    return [];
  }

  bool get isTranscoded {
    if (!overlayFile.existsSync()) return false;
    final overlay = jsonDecode(overlayFile.readAsStringSync()) as Map<String, dynamic>;
    return overlay['isTranscoded'] == true;
  }

  LyricDto? get lyrics {
    if (!lyricsFile.existsSync()) return null;
    try {
      return LyricDto.fromJson(jsonDecode(lyricsFile.readAsStringSync()) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  BaseItemDto? get data {
    final dto = _parsedData();
    if (dto == null) return null;
    final video = videoFile;
    return dto.copyWith(userData: UserData.toDto(userData), path: video.existsSync() ? video.path : '');
  }

  static BaseItemDto _applyOverlay(BaseItemDto dto, Map<String, dynamic> overlay) {
    final container = overlay['container'] as String?;
    final mediaSources = overlay['mediaSources'] as List<dynamic>?;

    return dto.copyWith(
      container: container ?? dto.container,
      mediaSources: mediaSources != null
          ? mediaSources.map((e) => MediaSourceInfo.fromJson(e as Map<String, dynamic>)).toList()
          : dto.mediaSources,
    );
  }

  Directory get trickPlayDirectory => Directory(joinAll(["$path", trickPlayPath]));
  File get videoFile => File(joinAll(["$path", "$videoFileName"]));
  Directory get directory => Directory(path ?? "");

  TaskStatus get status => switch (videoFile.existsSync()) {
        true => TaskStatus.complete,
        _ => TaskStatus.notFound,
      };

  double get totalProgress => 0.0;

  bool get hasVideoFile => videoFileName?.isNotEmpty == true && ((fileSize ?? 0) > 0 || itemModel is PhotoModel);

  TaskStatus get anyStatus {
    return TaskStatus.notFound;
  }

  Future<bool> deleteDatFiles(Ref ref) async {
    bool success = true;
    for (final entity in [
      videoFile,
      File('${videoFile.path}.part'),
      File('${videoFile.path}.part.tag'),
      overlayFile,
      lyricsFile,
      Directory(joinAll([directory.path, trickPlayPath])),
      Directory(joinAll([directory.path, chaptersPath])),
    ]) {
      try {
        if (entity is File) {
          if (entity.existsSync()) await entity.delete();
        } else if (entity is Directory) {
          if (entity.existsSync()) await entity.delete(recursive: true);
        }
      } catch (e) {
        log('Failed to delete ${entity.path} for item $id: $e');
        success = false;
      }
    }
    return success;
  }

  Future<int> get getDirSize async {
    var files = await directory.list(recursive: true).toList();
    var dirSize = files.fold(0, (int sum, file) => sum + file.statSync().size);
    return dirSize;
  }

  /// Parsed data.json (with overlay.json applied) by path. Every database change reads the items again, and
  /// parsing their files each time stalled the interface.
  static final _parsedFiles = <String, (String, BaseItemDto)>{};

  /// Changes when data.json or overlay.json in [folder] is written; null without a data.json.
  static String? filesVersion(String? folder) => _version(
        File(joinAll(["$folder", "data.json"])).statSync(),
        File(joinAll(["$folder", "overlay.json"])).statSync(),
      );

  static String? _version(FileStat data, FileStat overlay) => data.type == FileSystemEntityType.notFound
      ? null
      : '${data.modified.microsecondsSinceEpoch}|${data.size}|'
          '${overlay.modified.microsecondsSinceEpoch}|${overlay.size}';

  /// data.json with overlay.json applied; null without a data.json.
  BaseItemDto? _parsedData() {
    final dataFile = this.dataFile;
    final overlayFile = this.overlayFile;
    final overlayStat = overlayFile.statSync();
    final version = _version(dataFile.statSync(), overlayStat);
    if (version == null) return null;
    final cached = _parsedFiles[dataFile.path];
    if (cached != null && cached.$1 == version) return cached.$2;
    var itemDto = BaseItemDto.fromJson(jsonDecode(dataFile.readAsStringSync()));
    if (overlayStat.type != FileSystemEntityType.notFound) {
      final overlay = jsonDecode(overlayFile.readAsStringSync()) as Map<String, dynamic>;
      itemDto = _applyOverlay(itemDto, overlay);
    }
    _parsedFiles[dataFile.path] = (version, itemDto);
    return itemDto;
  }

  ItemBaseModel? createItemModel(Ref ref) {
    final itemDto = _parsedData();
    if (itemDto == null) return null;
    final itemModel = ItemBaseModel.fromBaseDto(itemDto, ref);
    if (itemModel is PhotoModel) {
      final hasLocalFile = videoFile.existsSync();
      final ImagesData? fullImages = switch (itemModel.internalType) {
        FladderItemType.photo when hasLocalFile => (images ?? ImagesData()).copyWith(
            primary: () => (images?.primary ?? ImageData(key: id)).copyWith(path: videoFile.path),
          ),
        _ when hasLocalFile => images,
        _ => itemModel.images,
      };
      return itemModel.copyWith(
        thumbnail: images ?? itemModel.thumbnail,
        images: fullImages,
        userData: userData,
      );
    }
    return itemModel.copyWith(
      images: images,
      userData: userData,
    );
  }
}

extension StatusExtension on TaskStatus {
  IconData get icon => switch (this) {
        TaskStatus.enqueued => IconsaxPlusLinear.calendar_circle,
        TaskStatus.running => IconsaxPlusLinear.arrow_down_1,
        TaskStatus.complete => IconsaxPlusLinear.tick_circle,
        TaskStatus.notFound => IconsaxPlusLinear.warning_2,
        TaskStatus.failed => IconsaxPlusLinear.tag_cross,
        TaskStatus.canceled => IconsaxPlusLinear.tag_cross,
        TaskStatus.waitingToRetry => IconsaxPlusLinear.clock,
        TaskStatus.paused => IconsaxPlusLinear.pause_circle,
      };

  Color color(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return switch (this) {
      TaskStatus.enqueued || TaskStatus.paused => scheme.onSurfaceVariant,
      TaskStatus.running => scheme.primary,
      TaskStatus.complete => scheme.secondary,
      TaskStatus.waitingToRetry || TaskStatus.notFound => scheme.tertiary,
      TaskStatus.canceled || TaskStatus.failed => scheme.error,
    };
  }

  String name(BuildContext context) => switch (this) {
        TaskStatus.enqueued => context.localized.syncStatusEnqueued,
        TaskStatus.running => context.localized.syncStatusRunning,
        TaskStatus.complete => context.localized.syncStatusSynced,
        TaskStatus.notFound => context.localized.syncStatusNotFound,
        TaskStatus.failed => context.localized.syncStatusFailed,
        TaskStatus.canceled => context.localized.syncStatusCanceled,
        TaskStatus.waitingToRetry => context.localized.syncStatusWaitingToRetry,
        TaskStatus.paused => context.localized.syncStatusPaused,
      };
}
