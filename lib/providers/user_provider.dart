import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:fladder/jellyfin/enum_models.dart';
import 'package:fladder/jellyfin/jellyfin_open_api.enums.swagger.dart' as enums;
import 'package:fladder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/api_result.dart';
import 'package:fladder/models/item_base_model.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/library_filters_model.dart';
import 'package:fladder/models/settings/home_settings_model.dart';
import 'package:fladder/providers/api_provider.dart';
import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/image_provider.dart';
import 'package:fladder/providers/service_provider.dart';
import 'package:fladder/providers/settings_sync_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/providers/sync_provider.dart';
import 'package:fladder/providers/video_player_provider.dart';
import 'package:fladder/screens/shared/fladder_notification_overlay.dart';
import 'package:fladder/util/app_log.dart';
import 'package:fladder/util/debouncer.dart';
import 'package:fladder/util/map_bool_helper.dart';

part 'user_provider.g.dart';

@riverpod
bool showSyncButtonProvider(Ref ref) {
  final userCanSync = ref.watch(userProvider.select((value) => value?.canDownload ?? false));
  final hasSyncedItems = ref.watch(syncProvider.select((value) => value.items.isNotEmpty));
  return userCanSync || hasSyncedItems;
}

@Riverpod(keepAlive: true)
class User extends _$User {
  late final JellyService api = ref.read(jellyApiProvider);

  set userState(AccountModel? account) {
    state = account?.copyWith(lastUsed: DateTime.now());
    if (account != null) {
      ref.read(sharedUtilityProvider).updateAccountInfo(account);
    }
  }

  Future<Response<bool>> quickConnect(String pin) async => api.quickConnect(pin);

  Future<Response<AccountModel>?> updateInformation() async {
    if (state == null) return null;
    try {
      final (response, quickConnectStatus, systemConfiguration, customConfig) = await (
        api.usersMeGet(),
        api.quickConnectEnabled(),
        api.systemConfigurationGet(),
        api.getCustomConfig(),
      ).wait;

      var imageUrl = ref.read(imageUtilityProvider).getUserImageUrl(response.body?.id ?? "");

      final user = response.body;
      if (user == null) return null;

      if (response.isSuccessful && response.body != null) {
        userState = state?.copyWith(
          name: user.name ?? state?.name ?? "",
          policy: user.policy,
          avatar: imageUrl,
          serverConfiguration: systemConfiguration.body,
          userConfiguration: user.configuration,
          quickConnectState: quickConnectStatus.body ?? false,
          latestItemsExcludes: user.configuration?.latestItemsExcludes ?? [],
          userSettings: customConfig.body,
          libraryFilters: customConfig.body?.libraryFilters ?? state?.libraryFilters ?? [],
          hasConfiguredPassword: user.hasConfiguredPassword ?? false,
          hasPassword: user.hasPassword ?? false,
        );
        // Bring this device's settings in line with the account (see settings_sync_provider.dart).
        unawaited(ref.read(settingsSyncProvider).pull());
        return response.copyWith(body: state);
      }
    } catch (e) {
      return null;
    }
    return null;
  }

  void setRememberAudioSelections() async {
    final newUserConfiguration = await api.updateRememberAudioSelections();
    if (newUserConfiguration != null) {
      userState = state?.copyWith(userConfiguration: newUserConfiguration);
    }
  }

  void setRememberSubtitleSelections() async {
    final newUserConfiguration = await api.updateRememberSubtitleSelections();
    if (newUserConfiguration != null) {
      userState = state?.copyWith(userConfiguration: newUserConfiguration);
    }
  }

  void updateSubtitleLanguagePreference(String? language) async {
    final currentUserConfiguration = state?.userConfiguration;
    if (currentUserConfiguration == null) return;

    final normalizedLanguage = language?.trim().toLowerCase();
    final updated = currentUserConfiguration.copyWithWrapped(
      subtitleLanguagePreference:
          Wrapped<String?>.value((normalizedLanguage?.isEmpty ?? true) ? null : normalizedLanguage),
    );
    final newUserConfiguration = await api.updateUserConfiguration(updated);
    if (newUserConfiguration != null) {
      userState = state?.copyWith(userConfiguration: newUserConfiguration);
    }
  }

  void updateSubtitleMode(enums.SubtitlePlaybackMode? mode) async {
    final currentUserConfiguration = state?.userConfiguration;
    if (currentUserConfiguration == null) return;

    final updated = currentUserConfiguration.copyWith(subtitleMode: mode);
    final newUserConfiguration = await api.updateUserConfiguration(updated);
    if (newUserConfiguration != null) {
      userState = state?.copyWith(userConfiguration: newUserConfiguration);
    }
  }

  void setBackwardSpeed(int value) {
    final userSettings = state?.userSettings?.copyWith(skipBackDuration: Duration(seconds: value));
    if (userSettings != null) {
      updateCustomConfig(userSettings);
    }
  }

  void setForwardSpeed(int value) {
    final userSettings = state?.userSettings?.copyWith(skipForwardDuration: Duration(seconds: value));
    if (userSettings != null) {
      updateCustomConfig(userSettings);
    }
  }

  Completer<Response<dynamic>>? _configCompleter;
  final debouncer = Debouncer(const Duration(seconds: 1));

  Future<Response<dynamic>> updateCustomConfig(UserSettings settings) async {
    state = state?.copyWith(userSettings: settings);

    _configCompleter ??= Completer<Response<dynamic>>();

    debouncer.run(() async {
      try {
        final response = await api.setCustomConfig(settings);
        _configCompleter?.complete(response);
      } catch (e, st) {
        _configCompleter?.completeError(e, st);
      } finally {
        _configCompleter = null;
      }
    });

    return _configCompleter?.future ?? Future.error("Failed to update custom config");
  }

  Future<ApiResult> refreshMetaData(
    String itemId, {
    MetadataRefresh? metadataRefreshMode,
    bool? replaceAllMetadata,
    bool? replaceTrickplayImages,
  }) async {
    return api
        .itemsItemIdRefreshPost(
          itemId: itemId,
          metadataRefreshMode: switch (metadataRefreshMode) {
            MetadataRefresh.defaultRefresh => MetadataRefresh.defaultRefresh,
            _ => MetadataRefresh.fullRefresh,
          },
          imageRefreshMode: switch (metadataRefreshMode) {
            MetadataRefresh.defaultRefresh => MetadataRefresh.defaultRefresh,
            _ => MetadataRefresh.fullRefresh,
          },
          replaceAllMetadata: switch (metadataRefreshMode) {
            MetadataRefresh.fullRefresh => true,
            _ => false,
          },
          replaceAllImages: switch (metadataRefreshMode) {
            MetadataRefresh.fullRefresh => replaceAllMetadata,
            MetadataRefresh.validation => replaceAllMetadata,
            _ => false,
          },
          replaceTrickplayImages: switch (metadataRefreshMode) {
            MetadataRefresh.fullRefresh => replaceTrickplayImages,
            MetadataRefresh.validation => replaceTrickplayImages,
            _ => false,
          },
        )
        .apiResult;
  }

  /// Null when the server didn't take it.
  Future<Response<UserData>?> setAsFavorite(bool favorite, String itemId) async {
    Response<UserItemDataDto>? response;
    try {
      response = await (favorite
          ? api.usersUserIdFavoriteItemsItemIdPost(itemId: itemId)
          : api.usersUserIdFavoriteItemsItemIdDelete(itemId: itemId));
    } catch (e) {
      log('Could not save the favourite', error: e);
    }
    if (response == null || !response.isSuccessful) {
      // Offline it is kept on this device and sent later.
      // Through the container: that provider listens to this one.
      if (ref.container.read(connectivityStatusProvider) != ConnectionState.offline) {
        FladderSnack.show("Couldn't save that. Please try again.");
      }
      return null;
    }
    // Liking a show also tracks it on the media server, so new episodes download as they air.
    if (favorite) unawaited(trackLikedShows(ref).catchError((_) => <String>[]));
    return Response(response.base, UserData.fromDto(response.body));
  }

  Future<Response<UserData>?> markAsPlayed(bool enable, String itemId) async {
    final response = await (enable
        ? api.usersUserIdPlayedItemsItemIdPost(
            itemId: itemId,
            datePlayed: DateTime.now(),
          )
        : api.usersUserIdPlayedItemsItemIdDelete(
            itemId: itemId,
          ));
    return Response(response.base, UserData.fromDto(response.body));
  }

  void clear() => userState = null;
  void updateUser(AccountModel? user) => userState = user;
  void loginUser(AccountModel? user) => state = user;
  void setAuthMethod(Authentication method) => userState = state?.copyWith(authMethod: method);
  Future<bool> setServerURL(String value) async {
    final user = state;
    if (user == null) return false;
    // Without a scheme https is tried first: the sign-in token goes to this address.
    final (:url, probed: _) = await probeAndNormalizeUrl(value, probeJellyfinUrl);
    final serverInfo = await fetchSystemInfoDynamic(url);
    if (serverInfo?.id != user.credentials.serverId) return false;
    state = user.copyWith(credentials: user.credentials.copyWith(url: url));
    userState = state;
    return true;
  }

  void setLocalURL(String? value) {
    final user = state;
    if (user == null) return;
    state = user.copyWith(
      credentials: user.credentials.copyWith(localUrl: value?.isEmpty == true ? null : value),
    );
    userState = state;
  }

  void addSearchQuery(String value) {
    if (value.isEmpty) return;
    final newList = state?.searchQueryHistory.toList() ?? [];
    if (newList.contains(value)) {
      newList.remove(value);
    }
    newList.add(value);
    userState = state?.copyWith(searchQueryHistory: newList);
  }

  void removeSearchQuery(String value) {
    userState = state?.copyWith(
      searchQueryHistory: state?.searchQueryHistory ?? []
        ..remove(value)
        ..take(50),
    );
  }

  void clearSearchQuery() {
    userState = state?.copyWith(searchQueryHistory: []);
  }

  Future<void> logoutUser() async {
    await ref.read(videoPlayerProvider).stop();
    if (state == null) return;
    userState = null;
  }

  Future<void> forceLogoutUser(AccountModel account) async {
    final credentials = account.credentials;
    final local = credentials.localUrl ?? '';
    Object error = Exception('The server refused');
    for (final url in [credentials.url, if (local.isNotEmpty) local]) {
      // On another network the home address can be someone else's device: it gets the token only as this server.
      if (url != credentials.url && (await fetchSystemInfoDynamic(url))?.id != credentials.serverId) continue;
      final api = createJellyfinApiForAccount(ref, url, credentials.header(ref));
      try {
        final response = await api.sessionsLogoutPost().timeout(const Duration(seconds: 8));
        // 401: that session is already over.
        if (response.isSuccessful || response.statusCode == 401) return;
      } catch (e) {
        error = e;
      } finally {
        api.client.dispose();
      }
    }
    throw error;
  }

  @override
  AccountModel? build() {
    return null;
  }

  void removeFilter(LibraryFiltersModel model) {
    final currentList = (state?.userSettings?.libraryFilters ?? []).toList(growable: true);
    currentList.remove(model);

    final userSettings = state?.userSettings?.copyWith(libraryFilters: currentList);
    if (userSettings != null) {
      updateCustomConfig(userSettings);
    }
  }

  void saveFilter(LibraryFiltersModel model) {
    final currentList = (state?.userSettings?.libraryFilters ?? []).toList(growable: true);
    final index = currentList.indexWhere((value) => value.id == model.id);
    if (index != -1) {
      currentList[index] = model;
    } else {
      currentList.add(model);
    }
    final userSettings = state?.userSettings?.copyWith(libraryFilters: currentList);
    if (userSettings != null) {
      updateCustomConfig(userSettings);
    }
  }

  void hideFilterFromSideBar(LibraryFiltersModel model) {
    final currentList = (state?.userSettings?.libraryFilters ?? []).toList(growable: true);
    final index = currentList.indexWhere((value) => value.id == model.id);
    if (index != -1) {
      final updatedModel =
          model.copyWith(sortKeys: model.sortKeys.setKey(FilterSortKey.sideBar, false, addIfNotExists: true));
      currentList[index] = updatedModel;
      final userSettings = state?.userSettings?.copyWith(libraryFilters: currentList);
      if (userSettings != null) {
        updateCustomConfig(userSettings);
      }
    }
  }

  void deleteAllFilters() =>
      userState = state?.copyWith(userSettings: state?.userSettings?.copyWith(libraryFilters: []));

  String? createDownloadUrl(ItemBaseModel item) =>
      Uri.encodeFull("${state?.credentials.url}/Items/${item.id}/Download?ApiKey=${state?.credentials.token}");

  Future<void> createNewUser(
    String userName,
    String password, {
    required bool enableAllFolders,
    required List<String> enabledFolders,
  }) async {
    final newUser = (await api.createNewUser(
      CreateUserByName(name: userName, password: password),
    ))
        .body;
    if (newUser == null) return;
    await api.setUserPolicy(
      id: newUser.id ?? "",
      policy: newUser.policy?.copyWith(
        enableAllFolders: enableAllFolders,
        enabledFolders: enabledFolders,
      ),
    );
  }

  void toggleIncognitoMode() {
    final currentMode = state?.incognitoMode;
    userState = state?.copyWith(incognitoMode: currentMode == true ? null : true);
  }

  void updateFilterSortOrder(FilterSortKey key, List<String> newOrder) {
    final currentSortOrder = state?.userSettings?.filterSortOrder ?? {};
    final updatedSortOrder = Map<FilterSortKey, List<String>>.from(currentSortOrder);
    updatedSortOrder[key] = newOrder;

    final userSettings = state?.userSettings?.copyWith(filterSortOrder: updatedSortOrder);
    if (userSettings != null) {
      updateCustomConfig(userSettings);
    }
  }

  void setDashboardSorting(List<DashboardSorting> items) {
    final currentSorting = state?.userSettings?.dashboardSorting ?? {};

    final updatedSorting = <DashboardSorting, bool>{
      for (final item in items) item: currentSorting[item] ?? true,
    };

    final newUserSettings = state?.userSettings?.copyWith(pDashboardSorting: updatedSorting);

    if (newUserSettings != null) {
      state = state?.copyWith(userSettings: newUserSettings);
      updateCustomConfig(newUserSettings);
    }
  }

  void setDashboardEnabled(List<DashboardSorting> enabledItems) {
    final currentSorting = state?.userSettings?.dashboardSorting ?? {};

    final updatedSorting = <DashboardSorting, bool>{
      for (final key in currentSorting.keys) key: enabledItems.contains(key),
    };

    final newUserSettings = state?.userSettings?.copyWith(pDashboardSorting: updatedSorting);

    if (newUserSettings != null) {
      state = state?.copyWith(userSettings: newUserSettings);
      updateCustomConfig(newUserSettings);
    }
  }
}
