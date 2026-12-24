import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

import 'package:fladder/models/error_log_model.dart';

final crashLogProvider = StateNotifierProvider<CrashLogNotifier, List<ErrorLogModel>>((ref) => CrashLogNotifier());

class CrashLogNotifier extends StateNotifier<List<ErrorLogModel>> {
  CrashLogNotifier() : super([]) {
    init();
  }

  late final Logger logger;
  final maxLength = 50;
  String? logFilePath;
  Timer? _debounceTimer;
  static const _debounceDuration = Duration(milliseconds: 500);

  void init() async {
    logger = Logger.root;
    logger.level = Level.ALL;
    logger.onRecord.listen(logPrint);

    FlutterError.onError = (FlutterErrorDetails details) => logFile(details);

    PlatformDispatcher.instance.onError = (error, stack) {
      logFile(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'Unhandled',
      ));
      return false;
    };

    if (!kIsWeb) {
      await _initializeLogFile();
      await _loadLogsFromFile();
    }
  }

  Future<void> _initializeLogFile() async {
    final directory = await getApplicationCacheDirectory();
    logFilePath = '${directory.path}/crash_logs.json';
    final external = Platform.isAndroid ? await getExternalStorageDirectory() : null;
    _textLog = File('${(external ?? directory).path}/jellyview.log');
  }

  final _pendingLines = StringBuffer();
  Timer? _flushTimer;

  /// Lines are written once a second, warnings and errors at once: a write per record stalled page changes.
  void _appendText(String line, {required bool now}) {
    if (_textLog == null) return;
    _pendingLines.writeln(line);
    if (now) return _flushText();
    _flushTimer ??= Timer(const Duration(seconds: 1), _flushText);
  }

  void _flushText() {
    _flushTimer?.cancel();
    _flushTimer = null;
    final file = _textLog;
    if (file == null || _pendingLines.isEmpty) return;
    final text = _pendingLines.toString();
    _pendingLines.clear();
    try {
      // Keep it small: start over past ~1 MB.
      final tooBig = file.existsSync() && file.lengthSync() > 1024 * 1024;
      file.writeAsStringSync(text, mode: tooBig ? FileMode.write : FileMode.append);
    } catch (_) {}
  }

  Future<void> _loadLogsFromFile() async {
    if (logFilePath == null) return;

    try {
      final file = File(logFilePath!);
      if (!await file.exists()) return;

      final content = await file.readAsString();
      if (content.isEmpty) return;

      final List<dynamic> jsonData = jsonDecode(content);
      state = jsonData.map((json) => ErrorLogModel.fromJson(json)).toList();
    } catch (e) {
      print('Failed to load crash logs: $e');
    }
  }

  Future<void> _saveLogsToFile() async {
    if (logFilePath == null) return;

    try {
      final file = File(logFilePath!);
      final jsonData = state.map((log) => log.toJson()).toList();
      await file.writeAsString(jsonEncode(jsonData));
    } catch (e) {
      print('Failed to save crash logs: $e');
    }
  }

  Future<void> clearLogs() async {
    state = [];
    if (!kIsWeb) {
      _debounceTimer?.cancel();
      await _saveLogsToFile();
    }
  }

  void _scheduleSave() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounceDuration, () {
      _saveLogsToFile();
    });
  }

  /// Plain-text log of every record, in external app storage so it can be read without root, even on a
  /// release build: `adb shell cat /sdcard/Android/data/com.jellyview.app/files/jellyview.log`.
  File? _textLog;

  void logPrint(LogRecord rec) {
    if (rec.level < Level.INFO || rec.message.trim().isEmpty) return; // renderer chatter, blank HTTP separator lines
    final line = '${rec.time.toIso8601String()} ${rec.level.name} [${rec.loggerName}] ${rec.message}'
        '${rec.error != null ? ' | ${rec.error}' : ''}${rec.stackTrace != null ? '\n${rec.stackTrace}' : ''}';
    debugPrint(line); // logcat (tag "flutter"), release builds too
    _appendText(line, now: rec.level > Level.INFO);
    if (rec.level > Level.INFO) {
      state = [ErrorLogModel.fromLogRecord(rec), ...state];
      if (state.length >= maxLength) {
        state = state.sublist(0, maxLength);
      }
      if (!kIsWeb) {
        _scheduleSave();
      }
    }
  }

  void logFile(FlutterErrorDetails details) {
    logger.severe('Flutter error: ${details.exception}', details.exception, details.stack);
    if (details.stack != null && kDebugMode) {
      print('${details.stack}');
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }
}
