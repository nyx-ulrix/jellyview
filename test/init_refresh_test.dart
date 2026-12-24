// ignore_for_file: library_private_types_in_public_api
import 'dart:async';
import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/library_filter_model.dart';
import 'package:fladder/models/library_filters_model.dart';
import 'package:fladder/models/library_search/library_search_options.dart';
import 'package:fladder/providers/library_search_provider.dart';
import 'package:fladder/providers/service_provider.dart';
import 'package:fladder/providers/shared_provider.dart';

class _Api implements JellyService {
  _Api(this.lists, this.onTitles);
  final Future<void> lists;
  final void Function(int call) onTitles;
  final asked = <List<String>>[];

  @override
  dynamic noSuchMethod(Invocation i) {
    Response<T> ok<T>(T body) => Response<T>(http.Response('', 200), body);
    switch (i.memberName) {
      case #usersUserIdViewsGet:
        return Future.value(ok(const BaseItemDtoQueryResult(
            items: [BaseItemDto(id: 'v', name: 'Movies', collectionType: CollectionType.movies)])));
      case #itemsGet:
        asked.add(List<String>.from(i.namedArguments[#genres] as List));
        onTitles(asked.length);
        return Future.delayed(const Duration(milliseconds: 5),
            () => ok(ServerQueryResult(items: const [], totalRecordCount: 0, startIndex: 0)));
      case #itemsFilters2Get:
        return lists.then((_) => ok(const QueryFilters(tags: [])));
      default:
        return lists.then((_) => ok(BaseItemDtoQueryResult(
            items: i.memberName == #genresGet
                ? const [BaseItemDto(id: '1', name: 'Action'), BaseItemDto(id: '2', name: 'Drama')]
                : const [])));
    }
  }
}

late _Api api;

class _Search extends LibrarySearchNotifier {
  _Search(super.ref);
  @override
  JellyService get api => _apiOf();
}

JellyService _apiOf() => api;
final _s = StateNotifierProvider<_Search, Object>((ref) => _Search(ref));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Search n;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(prefs)]);
    addTearDown(c.dispose);
    n = c.read(_s.notifier);
  });
  Future<void> open([LibraryFilterModel? f]) =>
      n.initRefresh(parentIds: ['v'], filters: f).timeout(const Duration(seconds: 5));

  test('nothing changed: titles are asked for once, also on a second refresh', () async {
    api = _Api(Future.delayed(const Duration(milliseconds: 50)), (_) {});
    await open();
    expect(api.asked.length, 1);
    await open();
    expect(api.asked.length, 2);
  });

  test('opened with a genre: once, with it', () async {
    api = _Api(Future.delayed(const Duration(milliseconds: 50)), (_) {});
    await open(const LibraryFilterModel(genres: {'Action': true}));
    expect(api.asked, [
      ['Action']
    ]);
  });

  test('saved genre applied while the lists load: once more, filtered', () async {
    final gate = Completer<void>();
    api = _Api(gate.future, (_) {});
    final opening = open();
    await Future.delayed(const Duration(milliseconds: 50));
    n.loadModel(LibraryFiltersModel(
        id: 'x', name: 'x', isFavourite: false, filter: const LibraryFilterModel(genres: {'Action': true})));
    gate.complete();
    await opening;
    expect(api.asked, [
      <String>[],
      ['Action']
    ]);
  });

  test('changed during three loads: stops at the fourth', () async {
    api = _Api(Future.value(), (call) {
      if (call <= 3) n.setSortOrder(call.isOdd ? SortingOrder.descending : SortingOrder.ascending);
    });
    await open();
    expect(api.asked.length, 4);
  });
}
