import 'package:web/web.dart' as web;

import 'host_log_store.dart';

HostLogFile createHostLogFile() => _HostLogFile();

final class _HostLogFile implements HostLogFile {
  static const _key = 'quizmo-host-diagnostics-v1';

  @override
  Future<String?> read() async => web.window.localStorage.getItem(_key);

  @override
  Future<void> write(String contents) async =>
      web.window.localStorage.setItem(_key, contents);
}
