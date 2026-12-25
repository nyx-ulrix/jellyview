import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/service_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/util/related_titles.dart';

final relatedUtilityProvider = Provider<RelatedNotifier>((ref) {
  return RelatedNotifier(ref: ref);
});

class RelatedNotifier {
  final Ref ref;
  RelatedNotifier({
    required this.ref,
  });

  late final JellyService api = ref.read(jellyApiProvider);

  late final String currentServerUrl = ref.read(serverUrlProvider) ?? "";

  Future<Response<List<ItemBaseModel>>> relatedContent(String itemId) async {
    final seriesRequest = _sameSeries(itemId);
    final related = await api.itemsItemIdSimilarGet(itemId: itemId, limit: 50);
    final similar = related.body?.items?.map((e) => ItemBaseModel.fromBaseDto(e, ref)).toList() ?? [];
    final series = await seriesRequest;
    final seriesIds = series.map((e) => e.id).toSet();
    return Response(related.base, [...series, ...similar.where((e) => !seriesIds.contains(e.id))]);
  }

  /// The other parts of the same film series. The server's own list goes by genre and often leaves them out.
  Future<List<ItemBaseModel>> _sameSeries(String itemId) async {
    try {
      final ids = sameSeriesIds(itemId, await _titles());
      if (ids.isEmpty) return const [];
      final items = (await api.itemsGet(ids: ids)).body?.items ?? const <ItemBaseModel>[];
      return items.toList()..sort((a, b) => ids.indexOf(a.id).compareTo(ids.indexOf(b.id)));
    } catch (_) {
      return const [];
    }
  }

  List<TitleEntry> _library = const [];
  String? _libraryOwner;
  DateTime _libraryRead = DateTime(0);

  /// Every film and show by name, kept for ten minutes and only for the account that asked.
  Future<List<TitleEntry>> _titles() async {
    final account = ref.read(userProvider);
    final owner = '${account?.id} ${account?.credentials.serverId}';
    if (owner == _libraryOwner && DateTime.now().difference(_libraryRead) < const Duration(minutes: 10)) {
      return _library;
    }
    final response = await api.api.usersUserIdItemsGet(
      userId: account?.id,
      recursive: true,
      includeItemTypes: [BaseItemKind.movie, BaseItemKind.series],
      fields: [ItemFields.providerids],
      collapseBoxSetItems: false,
      enableUserData: false,
      enableImages: false,
      enableTotalRecordCount: false,
    );
    final items = response.body?.items;
    if (items == null) return const [];
    _library = [
      for (final item in items)
        if (item.id != null)
          (
            id: item.id!,
            name: item.name ?? '',
            collection: item.providerIds?['TmdbCollection'] as String?,
            premiere: item.premiereDate,
          ),
    ];
    _libraryOwner = owner;
    _libraryRead = DateTime.now();
    return _library;
  }
}
