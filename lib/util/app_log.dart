import 'package:logging/logging.dart';

/// Drop-in for `dart:developer`'s `log()`, which release builds throw away. This goes to the app's logger instead,
/// so it reaches logcat, the log file (see CrashLogNotifier) and, for warnings/errors, Settings > About > logs.
/// [level] uses the same numbers as `dart:developer`: 900 = warning, 1000 = error. Passing [error] makes it an error.
void log(String message, {String name = '', int level = 0, Object? error, StackTrace? stackTrace}) {
  final severity = error != null || level >= 1000
      ? Level.SEVERE
      : level >= 900
          ? Level.WARNING
          : Level.INFO;
  Logger(name.isEmpty ? 'app' : name).log(severity, message, error, stackTrace);
}

final _query = RegExp(r'''(\b\w{1,15}://[^\s?"'<>]*)\?[^\s"'<>]*''');
final _userInfo = RegExp(r'://[^/\s@]{1,200}@');
final _secret = RegExp(r'''(api_?key|token|authLink|password|\bpw|secret)("?\s*[=:]\s*)("[^"]*"?|[^\s"&,}]+)''',
    caseSensitive: false);

/// Longer lines are cut: the search for secrets gets slow on them, and they are whole pages sent as an error.
const _longestLine = 2000;

/// [text] without what follows the `?` of an address and without tokens and passwords. Every log line goes through it.
String withoutSecrets(String text) => text
    .split('\n')
    .map((line) => line.length > _longestLine ? '${line.substring(0, _longestLine)}...' : line)
    .join('\n')
    .replaceAllMapped(_query, (m) => '${m[1]}?...')
    .replaceAll(_userInfo, '://')
    .replaceAllMapped(_secret, (m) => '${m[1]}${m[2]}...');
