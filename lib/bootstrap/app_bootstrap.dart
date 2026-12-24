import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fladder/models/settings/arguments_model.dart';
import 'package:fladder/providers/crash_log_provider.dart';
import 'package:fladder/providers/shared_provider.dart';
import 'package:fladder/src/video_player_helper.g.dart';
import 'package:fladder/util/application_info.dart';
import 'package:fladder/util/fladder_config.dart';
import 'package:fladder/util/low_resource_detection.dart';
import 'package:fladder/util/string_extensions.dart';
import 'package:fladder/util/svg_utils.dart';

bool get isDesktopPlatform {
  if (kIsWeb) return false;
  return [
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.macOS,
  ].contains(defaultTargetPlatform);
}

class AppBootstrapResult {
  const AppBootstrapResult({
    required this.sharedPreferences,
    required this.applicationInfo,
    required this.applicationDirectory,
    required this.argumentsModel,
    required this.crashProvider,
  });

  final SharedPreferences sharedPreferences;
  final ApplicationInfo applicationInfo;
  final Directory applicationDirectory;
  final ArgumentsModel argumentsModel;
  final CrashLogNotifier crashProvider;
}

Future<AppBootstrapResult> bootstrapApplication(List<String> args) async {
  final crashProvider = CrashLogNotifier();

  if (kIsWeb) {
    final configString = await rootBundle.loadString('config/config.json');
    FladderConfig.fromJson(jsonDecode(configString) as Map<String, dynamic>);
  }

  final (_, sharedPreferences, leanBackDevice, lowResourceDevice, windowArguments, packageInfo, applicationDirectory) =
      await (
    SvgUtils.preCacheSVGs(),
    SharedPreferences.getInstance(),
    resolveLeanBackEnabled(),
    resolveLowResourceDevice(),
    isDesktopPlatform ? _resolveWindowArguments() : Future.value(''),
    PackageInfo.fromPlatform(),
    _resolveApplicationDirectory(),
  ).wait;
  final leanBackEnabled = leanBackDevice || _storedLeanBackMode(sharedPreferences);

  final applicationInfo = ApplicationInfo(
    name: packageInfo.appName.capitalize(),
    version: packageInfo.version,
    buildNumber: packageInfo.buildNumber,
    platform: defaultTargetPlatform,
  );

  final argumentsModel = ArgumentsModel.fromArguments(
    args,
    windowArguments,
    leanBackEnabled,
    lowResourceDetected: lowResourceDevice,
  );

  return AppBootstrapResult(
    sharedPreferences: sharedPreferences,
    applicationInfo: applicationInfo,
    applicationDirectory: applicationDirectory,
    argumentsModel: argumentsModel,
    crashProvider: crashProvider,
  );
}

Future<Directory> _resolveApplicationDirectory() async {
  if (kIsWeb) return Directory('');
  // Android: downloads go to the app's external folder (still private, removed on uninstall) because the
  // system DownloadManager that fetches them can only write there. Older downloads keep their own path.
  return Platform.isAndroid
      ? await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory()
      : await getApplicationDocumentsDirectory();
}

Future<bool> resolveLeanBackEnabled() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }

  try {
    return await NativeVideoActivity().isLeanBackEnabled();
  } catch (e) {
    print('Leanback detection failed (non-TV Android device): $e');
    return false;
  }
}

bool _storedLeanBackMode(SharedPreferences sharedPreferences) {
  try {
    final clientSettings = jsonDecode(sharedPreferences.getString(SharedKeys.clientSettingsKey) ?? '{}');
    return clientSettings['forceLeanBackMode'] == true;
  } catch (_) {
    return false;
  }
}

Future<String> _resolveWindowArguments() async {
  try {
    final windowController = await WindowController.fromCurrentEngine();
    return windowController.arguments;
  } catch (e) {
    print('Window arguments resolution failed: $e');
    return '';
  }
}
