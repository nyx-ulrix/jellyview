import 'package:flutter/material.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/library_filter_model.dart';

extension CollectionTypeExtension on CollectionType? {
  IconData get iconOutlined {
    return getIconType(true);
  }

  IconData get icon {
    return getIconType(false);
  }

  bool get videos {
    switch (this) {
      case CollectionType.movies:
      case CollectionType.tvshows:
      case CollectionType.folders:
      case CollectionType.homevideos:
        return true;
      default:
        return false;
    }
  }

  bool get supportsExtras {
    switch (this) {
      case CollectionType.movies:
      case CollectionType.tvshows:
        return true;
      default:
        return false;
    }
  }

  bool get hasSubtitles {
    switch (this) {
      case CollectionType.movies:
      case CollectionType.tvshows:
        return true;
      default:
        return false;
    }
  }

  bool get audio {
    switch (this) {
      case CollectionType.music:
        return true;
      default:
        return false;
    }
  }

  bool get photos {
    switch (this) {
      case CollectionType.homevideos:
      case CollectionType.photos:
        return true;
      default:
        return false;
    }
  }

  Set<FladderItemType> get itemKinds {
    switch (this) {
      case CollectionType.music:
        return {FladderItemType.musicAlbum};
      case CollectionType.movies:
        return {FladderItemType.movie};
      case CollectionType.tvshows:
        return {FladderItemType.series};
      case CollectionType.homevideos:
        return {
          FladderItemType.photoAlbum,
          FladderItemType.folder,
          FladderItemType.photo,
          FladderItemType.video,
        };
      case CollectionType.livetv:
        return {FladderItemType.tvchannel};
      case CollectionType.folders:
        return FladderItemType.values.toSet().difference({FladderItemType.baseType});
      case CollectionType.books:
        return {FladderItemType.book};
      default:
        return {};
    }
  }

  IconData getIconType(bool outlined) {
    switch (this) {
      case CollectionType.music:
        return outlined ? Icons.album_outlined : Icons.album_sharp;
      case CollectionType.movies:
        return outlined ? Icons.tv_outlined : Icons.tv_sharp;
      case CollectionType.tvshows:
        return outlined ? Icons.movie_outlined : Icons.movie_sharp;
      case CollectionType.boxsets:
        return outlined ? Icons.inventory_2_outlined : Icons.inventory_2_sharp;
      case CollectionType.folders:
        return outlined ? Icons.folder_outlined : Icons.folder_sharp;
      case CollectionType.homevideos:
        return outlined ? Icons.image_outlined : Icons.image_sharp;
      case CollectionType.books:
        return outlined ? Icons.book_outlined : Icons.book_sharp;
      case CollectionType.playlists:
        return outlined ? Icons.library_books_outlined : Icons.library_books_sharp;
      case CollectionType.livetv:
        return outlined ? Icons.play_circle_outlined : Icons.play_circle_sharp;
      default:
        return Icons.info_outlined;
    }
  }

  LibraryFilterModel get defaultFilters => switch (this) {
        CollectionType.music => const LibraryFilterModel(
            recursive: true,
          ),
        CollectionType.movies => const LibraryFilterModel(
            recursive: true,
          ),
        CollectionType.tvshows => const LibraryFilterModel(
            recursive: true,
          ),
        CollectionType.books => const LibraryFilterModel(),
        CollectionType.livetv => const LibraryFilterModel(),
        _ => const LibraryFilterModel(),
      }
          .copyWith(
        types: {for (var item in itemKinds) item: true},
        isDefault: true,
      );

  double? get aspectRatio => switch (this) {
        CollectionType.music ||
        CollectionType.homevideos ||
        CollectionType.boxsets ||
        CollectionType.photos ||
        CollectionType.livetv ||
        CollectionType.playlists =>
          0.8,
        CollectionType.folders => 1.3,
        _ => null,
      };
}
