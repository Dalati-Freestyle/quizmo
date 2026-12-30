import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'host_log_store.dart';

HostLogFile createHostLogFile() => _HostLogFile();

final class _HostLogFile implements HostLogFile {
  Future<File> _open(String name) async => File(
    p.join((await getApplicationSupportDirectory()).path, 'recovery', name),
  );

  @override
  Future<String?> read() async {
    final file = await _open('diagnostics.json');
    return await file.exists() ? file.readAsString() : null;
  }

  @override
  Future<void> write(String contents) async {
    final pending = await _open('diagnostics.pending');
    await pending.parent.create(recursive: true);
    await pending.writeAsString(contents, flush: true);
    await pending.rename((await _open('diagnostics.json')).path);
  }
}
