import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/screens/details_screens/details_screens.dart';

void main() {
  test('a season opens its show, not a page of its own', () {
    const dto = BaseItemDto(
      id: 'season2',
      name: 'Season 2',
      type: BaseItemKind.season,
      seriesId: 'tanya',
      seriesName: 'Saga of Tanya the Evil',
    );
    final page = ItemBaseModel.fromBaseDto(dto, null).detailScreenWidget;
    expect(page, isA<SeriesDetailScreen>());
    expect((page as SeriesDetailScreen).item.id, 'tanya');
  });
}
