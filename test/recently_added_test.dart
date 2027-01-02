import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/user_provider.dart';
import 'package:fladder/screens/dashboard/dashboard_screen.dart';

void main() {
  test('what is in Continue Watching is not repeated under Recently added', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs), userProvider.overrideWith(_NoUser.new)]);
    addTearDown(container.dispose);
    final ref = container.read(Provider((ref) => ref));
    ItemBaseModel item(String id, BaseItemKind type, {String? series}) =>
        ItemBaseModel.fromBaseDto(BaseItemDto(id: id, name: id, type: type, seriesId: series), ref);

    final recent = [
      item('movie', BaseItemKind.movie),
      item('new movie', BaseItemKind.movie),
      item('show', BaseItemKind.series),
      item('new show', BaseItemKind.series),
    ];
    final continued = [
      item('movie', BaseItemKind.movie),
      item('episode', BaseItemKind.episode, series: 'show'),
    ];
    expect(withoutContinued(recent, continued).map((e) => e.id), ['new movie', 'new show']);
    expect(withoutContinued(recent, const []), hasLength(4));

    // Nothing watched or liked: the banner takes turns between the libraries.
    expect(newestForBanner([recent, continued]).map((e) => e.id),
        ['movie', 'movie', 'new movie', 'episode', 'show', 'new show']);
    expect(newestForBanner(const []), isEmpty);
  });
}

class _NoUser extends User {
  @override
  AccountModel? build() => null;
}
