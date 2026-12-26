import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fladder/models/account_model.dart';
import 'package:fladder/models/credentials_model.dart';
import 'package:fladder/providers/connectivity_provider.dart';
import 'package:fladder/providers/user_provider.dart';

class _User extends User {
  @override
  AccountModel? build() => null;

  void signIn(String localUrl) => state = AccountModel(
        name: 'a',
        id: 'a',
        avatar: '',
        lastUsed: DateTime(2026),
        credentials: CredentialsModel.createNewCredentials()
            .copyWith(url: 'https://away.invalid', localUrl: localUrl, serverId: 'mine'),
      );
}

void main() {
  late HttpServer server;
  late ProviderContainer container;
  var network = 'wifi';
  var asked = 0;
  var id = 'mine';

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    network = 'wifi';
    asked = 0;
    id = 'mine';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'), (_) async => [network]);
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) {
      asked++;
      request.response
        ..write(jsonEncode({'Id': id}))
        ..close();
    });
    container = ProviderContainer(overrides: [userProvider.overrideWith(_User.new)]);
  });
  tearDown(() async {
    await Future.delayed(const Duration(milliseconds: 50)); // the check of the network type
    container.dispose();
    await server.close(force: true);
  });

  Future<bool> usesLocal({bool signedInFirst = false}) async {
    void signIn() => (container.read(userProvider.notifier) as _User).signIn('http://127.0.0.1:${server.port}');
    if (signedInFirst) signIn();
    final status = container.read(connectivityStatusProvider.notifier);
    if (!signedInFirst) signIn();
    await status.waitForProbe();
    return container.read(localConnectionAvailableProvider);
  }

  test('the first request already goes to the local server', () async {
    expect(await usesLocal(signedInFirst: true), true);
  });

  test('signing in later finds the local server too', () async {
    expect(await usesLocal(), true);
  });

  test('another server at the same address is not used', () async {
    id = 'other';
    expect(await usesLocal(signedInFirst: true), false);
    expect(asked, 1);
  });

  test('the local server is not asked on mobile data', () async {
    network = 'mobile';
    expect(await usesLocal(signedInFirst: true), false);
    expect(asked, 0);
  });
}
