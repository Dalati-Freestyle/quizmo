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

import '../models/media_attachment.dart';
import 'media_store.dart';

/// Bytes in the file [path]; after an import moved it, in [movedTo].
final class FileMediaSource implements MediaSource {
  const FileMediaSource(this.path, [this.movedTo]);

  final String path;
  final String? movedTo;

  @override
  int? lengthSync() {
    for (final path in [path, ?movedTo]) {
      try {
        return File(path).lengthSync();
      } on FileSystemException {
        // Moved meanwhile, or gone.
      }
    }
    return null;
  }

  @override
  Uint8List? readSync({int? max}) {
    for (final path in [path, ?movedTo]) {
      try {
        if (max == null) return File(path).readAsBytesSync();
        final file = File(path).openSync();
        try {
          return file.readSync(max);
        } finally {
          file.closeSync();
        }
      } on FileSystemException {
        // Moved meanwhile, or gone.
      }
    }
    return null;
  }
}

/// The file behind [source], wherever it lies now; `null` when it is gone.
File? fileOfSource(MediaSource? source) {
  if (source is! FileMediaSource) return null;
  for (final path in [source.path, ?source.movedTo]) {
    final file = File(path);
    if (file.existsSync()) return file;
  }
  return null;
}

/// Files of a running import in [folder], on their way to the store below
/// [root].
final class FileMediaStaging implements MediaStaging {
  const FileMediaStaging(this.folder, this.root);

  final String folder;
  final String root;

  @override
  MediaAsset keep(MediaAsset asset) {
    final target = p.join(root, asset.id.substring(0, 2), asset.id);
    final FileMediaSource source;
    if (File(target).existsSync()) {
      source = FileMediaSource(target);
    } else {
      final path = p.join(folder, asset.id);
      if (!File(path).existsSync()) {
        File(path).writeAsBytesSync(asset.bytes!, flush: true);
      }
      source = FileMediaSource(path, target);
    }
    return MediaAsset.stored(
      id: asset.id,
      mimeType: asset.mimeType,
      source: source,
      sentAspectRatio: asset.sentAspectRatio,
    );
  }

  @override
  Future<void> dispose() async {
    try {
      await Directory(folder).delete(recursive: true);
    } on FileSystemException {
      // Removed with the next start.
    }
  }
}

final class FileMediaStore extends MediaStore {
  /// Creates a store in [directory], resolved on first use.
  FileMediaStore(this._directory);

  final Future<Directory> Function() _directory;
  Directory? _resolved;

  static final _id = RegExp(r'^[a-f0-9]{64}$');

  Future<Directory> get _root async => _resolved ??= await _directory();

  Future<File> _file(String id) async =>
      File(p.join((await _root).path, id.substring(0, 2), id));

  /// Next to the store, so taking a file over is a rename.
  Future<Directory> get _incoming async =>
      Directory('${(await _root).path}-incoming');

  @override
  Future<Map<String, MediaSource>?> sourcesOf(Iterable<String> ids) async {
    final root = (await _root).path;
    return {
      for (final id in ids)
        if (_id.hasMatch(id) && await contains(id))
          id: FileMediaSource(p.join(root, id.substring(0, 2), id)),
    };
  }

  @override
  Future<MediaStaging?> createStaging() async {
    // Listing the store first also clears what a crash left behind.
    await contains('');
    final folder = p.join(
      (await _incoming).path,
      '${DateTime.now().microsecondsSinceEpoch}',
    );
    await Directory(folder).create(recursive: true);
    return FileMediaStaging(folder, (await _root).path);
  }

  @override
  Future<bool> adopt(String id, MediaSource source) async {
    if (source is! FileMediaSource || !_id.hasMatch(id)) return false;
    final file = await _file(id);
    try {
      if (await file.exists()) return true;
      await file.parent.create(recursive: true);
      await File(source.path).rename(file.path);
      return true;
    } on FileSystemException {
      return false;
    }
  }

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
    try {
      await (await _incoming).delete(recursive: true);
    } on FileSystemException {
      // The usual case: no import was interrupted.
    }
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
