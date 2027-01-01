import 'package:web/web.dart' as web;

import 'host_log_store.dart';

HostLogFile createHostLogFile(String name) => _HostLogFile(name);

/// Most characters of the saved logs of the devices: the browser gives a
/// page about 5 million for everything.
const maxStoredDeviceLogs = 1024 * 1024;

final class _HostLogFile implements HostLogFile {
  _HostLogFile(String name) : _key = 'quizmo-host-$name-v1';

  final String _key;

  @override
  Future<String?> read() async => web.window.localStorage.getItem(_key);

  @override
  Future<void> write(String contents) async =>
      web.window.localStorage.setItem(_key, contents);

  @override
  Future<void> delete() async => web.window.localStorage.removeItem(_key);
}
