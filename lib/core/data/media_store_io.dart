/// The media store of the apps (#125): one file per id below a folder,
/// spread over 256 sub-folders by the first two characters of the id.
///
/// ```text
/// media/ab/ab12…ef   unchanged bytes, the name is their SHA-256
/// ```
///
/// A file appears under its name only when it is complete (written to
/// `<id>.part`, then renamed), so a crash never leaves a broken picture.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'media_store.dart';

final class FileMediaStore extends MediaStore {
  /// Creates a store in [directory], resolved on first use.
  FileMediaStore(this._directory);

  final Future<Directory> Function() _directory;
  Directory? _resolved;

  static final _id = RegExp(r'^[a-f0-9]{64}$');

  Future<Directory> get _root async => _resolved ??= await _directory();

  Future<File> _file(String id) async =>
      File(p.join((await _root).path, id.substring(0, 2), id));

  @override
  Future<Uint8List?> readRaw(String id) async {
    if (!_id.hasMatch(id)) return null;
    final file = await _file(id);
    try {
      return await file.readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> writeRaw(String id, Uint8List bytes) async {
    final file = await _file(id);
    await file.parent.create(recursive: true);
    final part = File('${file.path}.part');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(file.path);
  }

  @override
  Future<Set<String>> listIds() async {
    final root = await _root;
    if (!await root.exists()) return {};
    final ids = <String>{};
    await for (final entity in root.list(recursive: true)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (_id.hasMatch(name)) {
        ids.add(name);
      } else if (name.endsWith('.part')) {
        // Left over from an interrupted write.
        await entity.delete().catchError((Object _) => entity);
      }
    }
    return ids;
  }

  @override
  Future<void> deleteRaw(String id) async {
    try {
      await (await _file(id)).delete();
    } on FileSystemException {
      // Already gone.
    }
  }
}
