import 'dart:async';
import 'dart:convert';

import 'package:auto_route/auto_route.dart' show DeepLink, PageRouteInfo;

import 'package:fladder/routes/auto_router.gr.dart';
import 'package:fladder/util/app_log.dart';

const String deepLinkScheme = 'jellyview';

FutureOr<DeepLink> deepLinkBuilder(Uri? payload) {
  final route = payloadToRoute(payload);
  if (route != null) {
    return DeepLink.path(pageRouteInfoToPath(route));
  }
  return DeepLink.defaultPath;
}

class DeepLinkTarget {
  const DeepLinkTarget({
    required this.route,
    this.itemId,
    this.userId,
    this.serverId,
  });

  final PageRouteInfo route;

  final String? itemId;

  final String? userId;
  final String? serverId;

  bool get requiresUser => route is! LoginRoute;

  static DeepLinkTarget? parse(Uri? uri) {
    if (uri == null) return null;

    final segments = [
      if (uri.scheme == deepLinkScheme && uri.host.isNotEmpty) uri.host,
      ...uri.pathSegments.where((segment) => segment.isNotEmpty),
    ];
    final start = segments.indexWhere(_knownRoots.contains);
    if (start == -1) return null;

    final query = uri.queryParameters;
    String? optional(String key) => query[key]?.isNotEmpty == true ? query[key] : null;

    final userId = optional('userId');
    final serverId = optional('serverId');

    switch (segments[start]) {
      case 'login':
        return DeepLinkTarget(route: LoginRoute(authLink: optional('authLink')));
      case 'details':
        final id = optional('id');
        if (id == null || !RegExp(r'^[0-9a-fA-F-]{32,36}$').hasMatch(id)) return null;
        return DeepLinkTarget(route: DetailsRoute(id: id), itemId: id, userId: userId, serverId: serverId);
    }
    return null;
  }

  static const _knownRoots = {'login', 'details'};
}

/// Builds a `fladder://<path>?<query>` link, `path` being `details` or `login`.
String buildDeepLink(String path, [Map<String, String?> queryParameters = const {}]) {
  final query = {
    for (final entry in queryParameters.entries)
      if (entry.value?.isNotEmpty == true) entry.key: entry.value!,
  };
  final link = '$deepLinkScheme://$path';
  return query.isEmpty ? link : '$link?${Uri(queryParameters: query).query}';
}

class AuthLinkData {
  final String serverUrl;
  final String userName;
  final String? password;

  AuthLinkData({
    required this.serverUrl,
    required this.userName,
    this.password,
  });

  Map<String, dynamic> toJson() => {
        'server': serverUrl,
        'userName': userName,
        if (password != null && password!.isNotEmpty) 'password': password,
      };

  factory AuthLinkData.fromJson(Map<String, dynamic> json) => AuthLinkData(
        serverUrl: json['server'] as String,
        userName: json['userName'] as String,
        password: json['password'] as String?,
      );

  static AuthLinkData? parse(String encoded) {
    String removeUrlPrefix = encoded.trim().replaceFirst(RegExp(r'^(?:jellyview|fladder):\/\/\/?login\?authLink='), '');
    try {
      final pad = removeUrlPrefix.length % 4;
      if (pad != 0) {
        removeUrlPrefix = removeUrlPrefix.padRight(removeUrlPrefix.length + (4 - pad), '=');
      }
      final bytes = base64Url.decode(removeUrlPrefix);
      final jsonStr = utf8.decode(bytes);
      final map = jsonDecode(jsonStr) as Map<String, dynamic>;
      return AuthLinkData.fromJson(map);
    } catch (e) {
      log("Failed to parse auth link data: ${e.runtimeType}"); // the error quotes the link, which holds the password
      return null;
    }
  }

  @override
  String toString() {
    return 'AuthLinkData(serverUrl: $serverUrl, userName: $userName, password: ${password != null ? "****" : null})';
  }
}

String encodeAuthLink(AuthLinkData data) {
  final jsonStr = jsonEncode(data.toJson());
  final bytes = utf8.encode(jsonStr);
  var encoded = base64Url.encode(bytes);
  encoded = encoded.replaceAll('=', '');
  return encoded;
}

String buildAuthUrl(AuthLinkData data) {
  final payload = encodeAuthLink(data);
  return '$deepLinkScheme://login?authLink=$payload';
}

PageRouteInfo? payloadToRoute(Uri? payload) => DeepLinkTarget.parse(payload)?.route;

String pageRouteInfoToPath(PageRouteInfo route) {
  try {
    return switch (route) {
      DetailsRoute() => '/details?id=${route.queryParams.get('id')}',
      LoginRoute() => '/login?authLink=${route.queryParams.get('authLink')}',
      _ => '/',
    };
  } catch (e) {
    log("Failed to convert route to path: $e");
    return route.routeName;
  }
}
