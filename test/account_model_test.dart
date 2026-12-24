import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/models/account_model.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/util/deep_link_helper.dart';

void main() {
  test('accounts saved while the app still had Seerr load and stay logged in', () async {
    final old = {
      'name': 'user',
      'id': 'u1',
      'avatar': '',
      'lastUsed': '2026-12-01T00:00:00.000',
      'authMethod': 'autoLogin',
      'credentials': {'token': 'token', 'url': 'http://localhost:8096', 'serverId': 's1'},
      'seerrCredentials': {
        'serverUrl': 'http://localhost:5055',
        'apiKey': 'key',
        'sessionCookie': '',
        'customHeaders': {'a': 'b'},
      },
      'seerrRequestsEnabled': true,
      'updateNotificationsEnabled': true,
    };
    SharedPreferences.setMockInitialValues({
      'loginCredentialsKey': [jsonEncode(old)],
    });
    final helper = SharedHelper(sharedPreferences: await SharedPreferences.getInstance());

    final AccountModel? account = helper.getActiveAccount();
    expect(account?.credentials.token, 'token');
    expect(account?.updateNotificationsEnabled, isTrue);

    await helper.saveAccounts([account!]);
    expect(helper.getAccounts().single.credentials.token, 'token');
  });

  test('old Seerr links open nothing instead of failing', () {
    expect(DeepLinkTarget.parse(Uri.parse('jellyview://seerr/movie/123?userId=u1')), isNull);
  });
}
