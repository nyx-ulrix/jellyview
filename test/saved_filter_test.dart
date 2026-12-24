import 'dart:async';
import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/library_filter_model.dart';
import 'package:fladder/models/library_filters_model.dart';
import 'package:fladder/models/view_model.dart';
import 'package:fladder/providers/library_search_provider.dart';
import 'package:fladder/providers/service_provider.dart';

final gate = Completer<void>();

class _Api implements JellyService {
  @override
  dynamic noSuchMethod(Invocation i) {
    final list = BaseItemDtoQueryResult(
        items: i.memberName == #genresGet
            ? const [BaseItemDto(id: '1', name: 'Action'), BaseItemDto(id: '2', name: 'Drama')]
            : const []);
    if (i.memberName == #itemsFilters2Get) {
      return gate.future.then((_) => Response(http.Response('', 200), const QueryFilters(tags: [])));
    }
    return gate.future.then((_) => Response<BaseItemDtoQueryResult>(http.Response('', 200), list));
  }
}

class _Search extends LibrarySearchNotifier {
  _Search(super.ref);
  @override
  JellyService get api => _Api();
}

final _s = StateNotifierProvider<_Search, Object>((ref) => _Search(ref));

void main() {
  test('a saved filter picked while the lists load keeps its genre', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final n = c.read(_s.notifier);
    n.setViews({
      ViewModel(
          name: 'Movies',
          id: 'v',
          serverId: '',
          dateCreated: DateTime(2020),
          canDelete: false,
          canDownload: false,
          parentId: '',
          collectionType: CollectionType.movies,
          playAccess: PlayAccess.full,
          recentlyAdded: const [],
          imageData: null,
          childCount: 0,
          path: null): true,
    });
    final loading = n.loadFilters(const LibraryFilterModel());
    n.loadModel(LibraryFiltersModel(
        id: 'x', name: 'x', isFavourite: false, filter: const LibraryFilterModel(genres: {'Action': true})));
    gate.complete();
    await loading;
    // ignore: invalid_use_of_protected_member
    expect(n.state.filters.genres, {'Action': true, 'Drama': false});
  });
}
