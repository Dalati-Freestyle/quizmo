import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'host_log_store.dart';

HostLogFile createHostLogFile(String name) => _HostLogFile(name);

/// Most characters of the saved logs of the devices.
const maxStoredDeviceLogs = 4 * 1024 * 1024;

final class _HostLogFile implements HostLogFile {
  _HostLogFile(this._name);

  final String _name;

  Future<File> _open(String extension) async => File(
    p.join(
      (await getApplicationSupportDirectory()).path,
      'recovery',
      '$_name.$extension',
    ),
  );

  @override
  Future<String?> read() async {
    final file = await _open('json');
    return await file.exists() ? file.readAsString() : null;
  }

  @override
  Future<void> write(String contents) async {
    final pending = await _open('pending');
    await pending.parent.create(recursive: true);
    await pending.writeAsString(contents, flush: true);
    await pending.rename((await _open('json')).path);
  }

  @override
  Future<void> delete() async {
    final file = await _open('json');
    if (await file.exists()) await file.delete();
  }
}
