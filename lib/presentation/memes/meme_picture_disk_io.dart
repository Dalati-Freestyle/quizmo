/// Apps: one file per picture in a folder of the temporary directory.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/net/meme_lan_store.dart';

/// Most bytes the cache keeps.
const int memePictureDiskBytes = 1536 * 1024 * 1024;

/// The disk cache of this device.
MemePictureDisk? createMemePictureDisk() => _FolderDisk();

Future<Directory> _folder() async =>
    Directory(p.join((await getTemporaryDirectory()).path, 'meme-stream'));

final class _FolderDisk implements MemePictureDisk {
  Directory? _dir;
  final _sizes = <String, int>{};
  int _bytes = 0;

  @override
  Future<void> open(String party) async {
    final dir = await _folder();
    final mark = File(p.join(dir.path, 'party'));
    if (dir.existsSync() &&
        (!mark.existsSync() || mark.readAsStringSync() != party)) {
      await dir.delete(recursive: true);
    }
    await dir.create(recursive: true);
    await mark.writeAsString(party);
    _dir = dir;
    _sizes.clear();
    _bytes = 0;
    // Oldest first, so the oldest go first when the cache is full.
    final files =
        dir
            .listSync()
            .whereType<File>()
            .where((f) => p.basename(f.path) != 'party')
            .toList()
          ..sort(
            (a, b) => a.statSync().modified.compareTo(b.statSync().modified),
          );
    for (final file in files) {
      final size = file.lengthSync();
      _sizes[p.basename(file.path)] = size;
      _bytes += size;
    }
  }

  @override
  Future<Uint8List?> read(String id) async {
    final dir = _dir;
    if (dir == null || !_sizes.containsKey(id)) return null;
    try {
      return await File(p.join(dir.path, id)).readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> write(String id, Uint8List bytes) async {
    final dir = _dir;
    if (dir == null || _sizes.containsKey(id)) return;
    while (_bytes + bytes.length > memePictureDiskBytes && _sizes.isNotEmpty) {
      final oldest = _sizes.keys.first;
      _bytes -= _sizes.remove(oldest)!;
      try {
        await File(p.join(dir.path, oldest)).delete();
      } on FileSystemException {
        // Already gone.
      }
    }
    await File(p.join(dir.path, id)).writeAsBytes(bytes, flush: true);
    _sizes[id] = bytes.length;
    _bytes += bytes.length;
  }

  @override
  Future<void> clear() async {
    final dir = _dir;
    _sizes.clear();
    _bytes = 0;
    if (dir != null && dir.existsSync()) await dir.delete(recursive: true);
  }
}

/// Makes the numbers of the picture source readable for measurements
/// (`adb logcat | grep quizmo-meme-stats`).
void publishMemeStats(String json) => debugPrint('quizmo-meme-stats $json');
