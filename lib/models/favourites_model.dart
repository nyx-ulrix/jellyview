import 'package:fladder/models/item_base_model.dart';

class FavouritesModel {
  final bool loading;
  final bool failed;
  final Map<FladderItemType, List<ItemBaseModel>> favourites;
  final List<ItemBaseModel> people;

  FavouritesModel({
    this.loading = false,
    this.failed = false,
    this.favourites = const {},
    this.people = const [],
  });

  FavouritesModel copyWith({
    bool? loading,
    bool? failed,
    String? searchQuery,
    Map<FladderItemType, List<ItemBaseModel>>? favourites,
    List<ItemBaseModel>? people,
  }) {
    return FavouritesModel(
      loading: loading ?? this.loading,
      failed: failed ?? this.failed,
      favourites: favourites ?? this.favourites,
      people: people ?? this.people,
    );
  }
}
