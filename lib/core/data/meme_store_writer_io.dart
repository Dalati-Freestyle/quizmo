/// Turns a meme archive (`*.quizmo-memes.zip`) or a folder with the same
/// layout into a meme store directory (`meme_store_writer.dart`) the server
/// hands out file by file.
///
/// The archive may be far larger than the memory: the ZIP is read entry by
/// entry from the file, and every picture goes in pieces of 64 KiB through
/// the SHA-256 into a temporary file that is renamed to its id. Only the
/// JSON files and the metadata of the templates are ever held in memory.
///
/// Uses `dart:io`; nothing reachable from `main.dart` may import this file
/// (AGENTS.md rule 4). It is used by `tool/import_meme_store.dart`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/models.dart';
import 'meme_store_writer.dart';

/// What [importMemeStore] did (or, in a dry run, would do).
final class MemeStoreImportSummary {
  /// Creates the summary.
  const MemeStoreImportSummary({
    required this.dryRun,
    required this.fromManifest,
    required this.sets,
    required this.pictures,
    required this.assets,
    required this.filesWritten,
    required this.bytesWritten,
    required this.duplicates,
    required this.alreadyStored,
    required this.untagged,
    required this.skipped,
    required this.large,
  });

  /// Whether nothing was written.
  final bool dryRun;

  /// Whether the input was a Quizmo meme archive (not plain folders).
  final bool fromManifest;

  /// The imported sets as they are in the catalog now.
  final List<MemeStoreCatalogEntry> sets;

  /// Templates over all imported sets.
  final int pictures;

  /// Different files (pictures, videos, posters) the imported sets use.
  final int assets;

  /// Files written to the store (in a dry run: that would be written).
  final int filesWritten;

  /// Bytes of those files.
  final int bytesWritten;

  /// Files skipped because the same bytes came earlier in this input.
  final int duplicates;

  /// Files skipped because the store had them already (earlier run).
  final int alreadyStored;

  /// Templates without text boxes.
  final int untagged;

  /// Files of the input that were not imported, with the reason.
  final List<String> skipped;

  /// Files above the editor's default upload limit ([maxMediaBytes]); they
  /// are imported (the model has no size limit) and only listed.
  final List<String> large;
}

/// Imports the archive or folder at [inputPath] into the store [outputPath].
///
/// Pictures are written first; a file whose id is in the store already is
/// not written again (it is still read and hashed), so an interrupted run
/// can simply be repeated. The set
/// files and at last `catalog.json` are replaced atomically; sets of an
/// existing catalog stay, a set with the same id is replaced. With [dryRun]
/// everything is read and checked but nothing is written.
///
/// Throws [MemeStoreException] for an input that cannot be imported; the
/// catalog is untouched then.
MemeStoreImportSummary importMemeStore(
  String inputPath,
  String outputPath, {
  bool dryRun = false,
  void Function(String message)? log,
}) {
  final type = FileSystemEntity.typeSync(inputPath);
  if (type == FileSystemEntityType.notFound) {
    throw MemeStoreException('"$inputPath" does not exist.');
  }
  final isFolder = type == FileSystemEntityType.directory;
  if (isFolder &&
      (p.equals(inputPath, outputPath) || p.isWithin(inputPath, outputPath))) {
    throw const MemeStoreException(
      'The output directory must not be inside the input folder.',
    );
  }
  if (FileSystemEntity.typeSync(outputPath) == FileSystemEntityType.file) {
    throw MemeStoreException('"$outputPath" is a file, not a directory.');
  }
  final source = isFolder ? _FolderSource(inputPath) : _ZipSource(inputPath);
  try {
    return _Import(source, outputPath, dryRun, log ?? (_) {}).run(
      memeStoreFallbackName(p.basename(p.normalize(p.absolute(inputPath)))),
    );
  } on FileSystemException catch (error) {
    throw MemeStoreException('File error: $error');
  } finally {
    source.close();
  }
}

/// The files of the input by entry name.
abstract interface class _Source {
  /// Entry names ([memeStoreEntryName]).
  Iterable<String> get paths;

  /// Size of the entry in bytes.
  int sizeOf(String path);

  /// The whole entry; only for small JSON files.
  Uint8List read(String path);

  /// Sends the entry to [sink] piece by piece.
  void pipe(String path, Sink<List<int>> sink);

  /// Releases the input.
  void close();
}

final class _FolderSource implements _Source {
  _FolderSource(String root) {
    final directory = Directory(root);
    for (final entity in directory.listSync(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      final name = memeStoreEntryName(p.relative(entity.path, from: root));
      if (name != null) _files[name] = entity;
    }
  }

  final _files = <String, File>{};
  final _buffer = Uint8List(_pieceBytes);

  @override
  Iterable<String> get paths => _files.keys;

  @override
  int sizeOf(String path) => _files[path]!.lengthSync();

  @override
  Uint8List read(String path) => _files[path]!.readAsBytesSync();

  @override
  void pipe(String path, Sink<List<int>> sink) {
    final file = _files[path]!.openSync();
    try {
      for (;;) {
        final count = file.readIntoSync(_buffer);
        if (count <= 0) break;
        sink.add(Uint8List.sublistView(_buffer, 0, count));
      }
    } finally {
      file.closeSync();
    }
  }

  @override
  void close() {}
}

final class _ZipSource implements _Source {
  _ZipSource(String path) {
    try {
      _input = InputFileStream(path);
      // Reads the central directory only; `verify` checks size and CRC-32
      // of an entry while it is decompressed, not here.
      final archive = ZipDecoder().decodeStream(_input!, verify: true);
      for (final file in archive.files) {
        if (!file.isFile || file.isSymbolicLink) continue;
        final name = memeStoreEntryName(file.name);
        if (name != null) _files[name] = file;
      }
    } on Object catch (error) {
      close();
      throw MemeStoreException('"$path" is not a valid ZIP archive: $error');
    }
  }

  InputFileStream? _input;
  final _files = <String, ArchiveFile>{};

  @override
  Iterable<String> get paths => _files.keys;

  @override
  int sizeOf(String path) => _files[path]!.size;

  @override
  Uint8List read(String path) {
    final bytes = BytesBuilder(copy: true);
    pipe(path, _CallbackSink(bytes.add));
    return bytes.takeBytes();
  }

  @override
  void pipe(String path, Sink<List<int>> sink) {
    try {
      // Decompresses straight into the sink: the entry keeps no copy of its
      // content, and the sink gets it in pieces.
      final output = SinkOutputStream(sink);
      _files[path]!.writeContent(output);
      output.flush();
    } on MemeStoreException {
      rethrow;
    } on FileSystemException {
      rethrow;
    } on Object catch (error) {
      throw MemeStoreException('"$path" in the archive is damaged: $error');
    }
  }

  @override
  void close() {
    _input?.closeSync();
    _input = null;
  }
}

const _pieceBytes = 64 * 1024;

final class _CallbackSink implements Sink<List<int>> {
  _CallbackSink(this._onData);
  final void Function(List<int> piece) _onData;

  @override
  void add(List<int> data) => _onData(data);

  @override
  void close() {}
}

final class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// Takes one file piece by piece: hashes it, remembers its first bytes and,
/// when [file] is given, writes it there.
final class _AssetSink implements Sink<List<int>> {
  _AssetSink(this.file);

  final RandomAccessFile? file;
  final _digest = _DigestSink();
  late final ByteConversionSink _hash = sha256.startChunkedConversion(_digest);

  /// The first [memeStoreSignatureBytes] bytes.
  final head = <int>[];

  /// Bytes taken so far.
  int length = 0;

  @override
  void add(List<int> data) {
    if (data.isEmpty) return;
    if (head.length < memeStoreSignatureBytes) {
      head.addAll(data.take(memeStoreSignatureBytes - head.length));
    }
    length += data.length;
    _hash.add(data);
    file?.writeFromSync(data);
  }

  @override
  void close() {}

  /// Ends the file and returns its SHA-256.
  String finish() {
    _hash.close();
    return _digest.value!.toString();
  }
}

final class _Import {
  _Import(this.source, this.outputPath, this.dryRun, this.log);

  final _Source source;
  final String outputPath;
  final bool dryRun;
  final void Function(String message) log;

  /// Ids this run has seen (stored now, or would be in a dry run).
  final _seen = <String>{};
  final _skipped = <String>[];
  final _large = <String>[];
  final _largeIds = <String>{};
  var _filesWritten = 0;
  var _bytesWritten = 0;
  var _duplicates = 0;
  var _alreadyStored = 0;
  var _temporaryCount = 0;

  Directory get _temporary => Directory(p.join(outputPath, '.tmp'));

  MemeStoreImportSummary run(String fallbackName) {
    final plan = planMemeStore(
      source.paths,
      _readText,
      fallbackName: fallbackName,
    );
    for (final path in plan.skipped) {
      _skip(path, plan.fromManifest ? 'not part of a set' : 'not supported');
    }
    // Read before anything is written: a broken catalog stops the run.
    final catalogFile = File(p.join(outputPath, memeStoreCatalogFile));
    final catalog = catalogFile.existsSync()
        ? MemeStoreCatalog.decode(catalogFile.readAsStringSync())
        : const MemeStoreCatalog();

    if (!dryRun) {
      Directory(p.join(outputPath, memeStoreAssetsFolder))
          .createSync(recursive: true);
      Directory(p.join(outputPath, memeStoreSetsFolder))
          .createSync(recursive: true);
      _clearTemporary();
      _temporary.createSync(recursive: true);
    }
    final sets = <MemeStoreSet>[];
    try {
      final total = plan.sets.fold(0, (sum, set) => sum + set.pictures.length);
      var done = 0;
      for (final planned in plan.sets) {
        final images = <MemeImage>[];
        final ids = <String>{};
        for (final picture in planned.pictures) {
          final image = _template(picture, strict: plan.fromManifest);
          // Plain folders: the same picture twice in a set counts once.
          if (image != null && ids.add(image.id)) images.add(image);
          if (++done % 500 == 0) log('$done / $total templates ...');
        }
        if (images.isEmpty) continue;
        final set = MemeStoreSet(
          id: planned.id ?? plainMemeSetId(planned.name),
          versionId:
              planned.versionId ??
              plainMemeSetVersionId([for (final image in images) image.id]),
          name: planned.name,
          images: images,
        );
        final errors = set.set.validationErrors;
        if (errors.isNotEmpty) {
          throw MemeStoreException(
            'The set "${set.name}": ${errors.join(' ')}',
          );
        }
        sets.add(set);
      }
      if (sets.isEmpty) {
        throw const MemeStoreException(
          'No meme templates (PNG, JPEG, WebP, GIF, MP4) found in the input.',
        );
      }
      if (sets.map((set) => set.id).toSet().length != sets.length) {
        throw const MemeStoreException('Two sets of the input share an id.');
      }
      // Every picture is in place: now the sets, and the catalog last.
      if (!dryRun) {
        for (final set in sets) {
          _writeAtomically(memeStoreSetPath(set.id), set.encode());
        }
        _writeAtomically(
          memeStoreCatalogFile,
          catalog.merged([for (final set in sets) set.catalogEntry]).encode(),
        );
      }
    } finally {
      if (!dryRun) _clearTemporary();
    }
    return MemeStoreImportSummary(
      dryRun: dryRun,
      fromManifest: plan.fromManifest,
      sets: [for (final set in sets) set.catalogEntry],
      pictures: sets.fold(0, (sum, set) => sum + set.images.length),
      assets: _seen.length,
      filesWritten: _filesWritten,
      bytesWritten: _bytesWritten,
      duplicates: _duplicates,
      alreadyStored: _alreadyStored,
      untagged: sets.fold(
        0,
        (sum, set) => sum + set.images.where((image) => !image.isTagged).length,
      ),
      skipped: _skipped,
      large: _large,
    );
  }

  String _readText(String path) {
    if (source.sizeOf(path) > memeStoreMaxJsonBytes) {
      throw MemeStoreException('"$path" is too large for a JSON file.');
    }
    try {
      return utf8.decode(source.read(path));
    } on FormatException {
      throw MemeStoreException('"$path" is not a UTF-8 text file.');
    }
  }

  void _skip(String path, String reason) {
    _skipped.add('$path ($reason)');
    log('Skipped $path: $reason.');
  }

  /// The template of [picture] with its bytes stored; `null` when the file
  /// is no valid picture (plain folders only, an archive throws).
  MemeImage? _template(PlannedMemePicture picture, {required bool strict}) {
    final id = _store(
      picture.path,
      picture.mimeType,
      expectedId: picture.expectedId,
    );
    if (id == null) {
      if (strict) {
        throw MemeStoreException(
          'Picture "${picture.path}" is damaged (empty, not the promised '
          'content or not a ${picture.mimeType} file).',
        );
      }
      _skip(picture.path, 'empty or not a ${picture.mimeType} file');
      return null;
    }
    final size = source.sizeOf(picture.path);
    if (size > maxMediaBytes && _largeIds.add(id)) {
      _large.add(
        '${picture.path} (${(size / (1024 * 1024)).toStringAsFixed(1)} MiB)',
      );
    }
    MediaAsset? poster;
    for (final path in picture.posterPaths) {
      final mimeType = memeStoreMimeType(path)!;
      final posterId = _store(path, mimeType);
      if (posterId == null) {
        _skip(path, 'empty or not a $mimeType file');
        continue;
      }
      poster = MediaAsset(id: posterId, mimeType: mimeType);
      break;
    }
    final image = MemeImage(
      asset: MediaAsset(id: id, mimeType: picture.mimeType),
      poster: poster,
      name: picture.name,
      boxes: picture.boxes,
      crop: picture.crop,
    );
    final errors = image.validationErrors;
    if (errors.isNotEmpty) {
      throw MemeStoreException(
        'Picture "${picture.path}": ${errors.join(' ')}',
      );
    }
    return image;
  }

  /// Puts the entry [path] into the store and returns its id; `null` when
  /// its content is empty, does not fit [mimeType] or is not [expectedId].
  ///
  /// The entry is always read to its end and hashed, so a damaged input is
  /// noticed even when the store has the promised file already.
  String? _store(String path, String mimeType, {String? expectedId}) {
    // The archive names the id: what the store has is hashed, not written.
    final known =
        expectedId != null &&
        (_seen.contains(expectedId) ||
            _storedLength(expectedId) == source.sizeOf(path));
    final temporary = dryRun || known
        ? null
        : File(p.join(_temporary.path, 'asset-${_temporaryCount++}'));
    final handle = temporary?.openSync(mode: FileMode.write);
    final sink = _AssetSink(handle);
    final String id;
    try {
      source.pipe(path, sink);
      id = sink.finish();
    } finally {
      handle?.closeSync();
      if (temporary != null && sink.length == 0) temporary.deleteSync();
    }
    if (sink.length == 0 ||
        !memeStoreSignatureMatches(mimeType, sink.head) ||
        expectedId != null && expectedId != id) {
      if (temporary != null && temporary.existsSync()) temporary.deleteSync();
      return null;
    }
    if (!_seen.add(id)) {
      _duplicates++;
      temporary?.deleteSync();
    } else if (_storedLength(id) == sink.length) {
      _alreadyStored++;
      temporary?.deleteSync();
    } else {
      temporary?.renameSync(p.join(outputPath, memeStoreAssetPath(id)));
      _filesWritten++;
      _bytesWritten += sink.length;
    }
    return id;
  }

  /// Size of the stored asset [id], `null` when the store does not have it.
  int? _storedLength(String id) {
    final file = File(p.join(outputPath, memeStoreAssetPath(id)));
    return file.existsSync() ? file.lengthSync() : null;
  }

  void _writeAtomically(String relativePath, String contents) {
    final target = p.join(outputPath, relativePath);
    final pending = File('$target.pending')
      ..writeAsStringSync(contents, flush: true);
    pending.renameSync(target);
  }

  void _clearTemporary() {
    if (_temporary.existsSync()) _temporary.deleteSync(recursive: true);
  }
}
