/// Turns a meme archive (`*.quizmo-memes.zip`) or a folder with the same
/// layout into encrypted blocks (#228) a server hands out without knowing
/// what they are. The operator's key never leaves the operator's machine and
/// the installed apps that host.
///
/// The archive may be far larger than the memory: the ZIP is read entry by
/// entry from the file, and only one picture at a time is in memory.
///
/// Uses `dart:io`; nothing reachable from `main.dart` may import this file
/// (AGENTS.md rule 4). It is used by `tool/import_meme_store.dart`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:zxing2/qrcode.dart';

import '../crypto/library_key.dart';
import '../crypto/media_vault.dart';
import '../crypto/streaming_aead.dart' show DamagedDataException;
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
    required this.unused,
    required this.pruned,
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

  /// Media written to the store (in a dry run: that would be written).
  final int filesWritten;

  /// Bytes of those media before they are encrypted.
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

  /// Blocks in the store no set of this key needs (an earlier import, or
  /// another key).
  final int unused;

  /// Whether those were deleted.
  final bool pruned;
}

/// Imports the archive or folder at [inputPath] into the store [outputPath],
/// encrypted with [key].
///
/// Pictures are written first; one that is in the store already is not
/// written again (it is still read and hashed), so an interrupted run can
/// simply be repeated. The set files and at last the catalog follow, each in
/// one step; sets of an existing catalog stay unless [replaceAll], a set with
/// the same id is replaced. With [prune] every block this catalog does not
/// need is deleted afterwards. With [dryRun] everything is read and checked
/// but nothing is written.
///
/// Throws [MemeStoreException] for an input that cannot be imported; the
/// catalog is untouched then.
Future<MemeStoreImportSummary> importMemeStore(
  String inputPath,
  String outputPath, {
  required LibraryKey key,
  bool dryRun = false,
  bool replaceAll = false,
  bool prune = false,
  void Function(String message)? log,
  DateTime Function() now = DateTime.now,
}) async {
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
  if (File(p.join(outputPath, 'catalog.json')).existsSync()) {
    throw MemeStoreException(
      '"$outputPath" holds the unencrypted sets of an older Quizmo. Import '
      'into an empty directory and delete the old one, on the server too.',
    );
  }
  final source = isFolder ? _FolderSource(inputPath) : _ZipSource(inputPath);
  try {
    return await _Import(
      source: source,
      outputPath: outputPath,
      key: key,
      dryRun: dryRun,
      replaceAll: replaceAll,
      prune: prune,
      log: log ?? (_) {},
      now: now,
    ).run(
      memeStoreFallbackName(p.basename(p.normalize(p.absolute(inputPath)))),
    );
  } on FileSystemException catch (error) {
    throw MemeStoreException('File error: $error');
  } finally {
    source.close();
  }
}

/// The key in the file [keyPath] for the store [outputPath]. The first import
/// creates it, together with its QR code as a picture next to it.
///
/// A missing file next to a store that has blocks already is most likely a
/// typo or a lost key: only [newKey] creates another key then.
({LibraryKey key, bool created}) openLibraryKey(
  String keyPath,
  String outputPath, {
  bool newKey = false,
}) {
  if (p.equals(keyPath, outputPath) || p.isWithin(outputPath, keyPath)) {
    throw const MemeStoreException(
      'The key file must not be in the output directory: that one goes to '
      'the server, the key never does.',
    );
  }
  final file = File(keyPath);
  try {
    if (file.existsSync()) {
      if (newKey) {
        throw MemeStoreException(
          '"$keyPath" exists already. Name another file for the new key.',
        );
      }
      final key = _parseKey(file);
      _writeKeyPicture(key, '$keyPath.png');
      return (key: key, created: false);
    }
    final output = Directory(outputPath);
    if (!newKey &&
        output.existsSync() &&
        output.listSync().any((entry) => isBlockId(p.basename(entry.path)))) {
      throw MemeStoreException(
        '"$keyPath" does not exist, but "$outputPath" holds encrypted sets. '
        'Name the key file they were imported with, or add --new-key.',
      );
    }
    final key = LibraryKey.random();
    file.parent.createSync(recursive: true);
    file.createSync(exclusive: true);
    // Only the owner may read it; Windows inherits the folder's rights.
    if (!Platform.isWindows) Process.runSync('chmod', ['600', keyPath]);
    file.writeAsStringSync('${key.text}\n', flush: true);
    _writeKeyPicture(key, '$keyPath.png');
    return (key: key, created: true);
  } on FileSystemException catch (error) {
    throw MemeStoreException('File error: $error');
  }
}

LibraryKey _parseKey(File file) {
  LibraryKey? key;
  try {
    key = LibraryKey.tryParse(file.readAsStringSync());
  } on Exception {
    key = null;
  }
  return key ??
      (throw MemeStoreException('"${file.path}" is no key file of Quizmo.'));
}

void _writeKeyPicture(LibraryKey key, String path) {
  final file = File(path);
  if (file.existsSync()) return;
  final matrix = Encoder.encode(key.text, ErrorCorrectionLevel.m).matrix!;
  const scale = 12;
  const margin = 4;
  final side = (matrix.width + 2 * margin) * scale;
  final picture = img.Image(width: side, height: side)
    ..clear(img.ColorRgb8(255, 255, 255));
  for (var y = 0; y < matrix.height; y++) {
    for (var x = 0; x < matrix.width; x++) {
      if (matrix.get(x, y) != 1) continue;
      img.fillRect(
        picture,
        x1: (x + margin) * scale,
        y1: (y + margin) * scale,
        x2: (x + margin + 1) * scale - 1,
        y2: (y + margin + 1) * scale - 1,
        color: img.ColorRgb8(0, 0, 0),
      );
    }
  }
  file.createSync(exclusive: true);
  if (!Platform.isWindows) Process.runSync('chmod', ['600', path]);
  file.writeAsBytesSync(img.encodePng(picture), flush: true);
}

/// The files of the input by entry name.
abstract interface class _Source {
  /// Entry names ([memeStoreEntryName]).
  Iterable<String> get paths;

  /// Size of the entry in bytes.
  int sizeOf(String path);

  /// The whole entry.
  Uint8List read(String path);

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

  @override
  Iterable<String> get paths => _files.keys;

  @override
  int sizeOf(String path) => _files[path]!.lengthSync();

  @override
  Uint8List read(String path) => _files[path]!.readAsBytesSync();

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
    try {
      // Decompresses straight into the builder: the entry keeps no copy of
      // its content.
      final bytes = BytesBuilder();
      final output = SinkOutputStream(_CallbackSink(bytes.add));
      _files[path]!.writeContent(output);
      output.flush();
      return bytes.takeBytes();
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

final class _CallbackSink implements Sink<List<int>> {
  _CallbackSink(this._onData);
  final void Function(List<int> piece) _onData;

  @override
  void add(List<int> data) => _onData(data);

  @override
  void close() {}
}

final class _Import {
  _Import({
    required this.source,
    required this.outputPath,
    required this.key,
    required this.dryRun,
    required this.replaceAll,
    required this.prune,
    required this.log,
    required this.now,
  });

  final _Source source;
  final String outputPath;
  final LibraryKey key;
  final bool dryRun;
  final bool replaceAll;
  final bool prune;
  final void Function(String message) log;
  final DateTime Function() now;

  /// Asset ids this run has seen (stored now, or would be in a dry run).
  final _seen = <String>{};

  /// Blocks of the new catalog.
  final _needed = <String>{};
  final _skipped = <String>[];
  final _large = <String>[];
  final _largeIds = <String>{};
  var _filesWritten = 0;
  var _bytesWritten = 0;
  var _duplicates = 0;
  var _alreadyStored = 0;

  File _file(String block) => File(p.join(outputPath, block));

  Future<MemeStoreImportSummary> run(String fallbackName) async {
    final plan = planMemeStore(
      source.paths,
      _readText,
      fallbackName: fallbackName,
    );
    for (final path in plan.skipped) {
      _skip(path, plan.fromManifest ? 'not part of a set' : 'not supported');
    }
    // Read before anything is written: a broken catalog stops the run.
    final catalogBlock = await key.catalogBlock();
    final before = await _readCatalog(catalogBlock);

    if (!dryRun) {
      Directory(outputPath).createSync(recursive: true);
      _clearPending();
    }
    final sets = <MemeStoreSet>[];
    final MemeStoreCatalog catalog;
    var unused = 0;
    try {
      final total = plan.sets.fold(0, (sum, set) => sum + set.pictures.length);
      var done = 0;
      for (final planned in plan.sets) {
        final images = <MemeImage>[];
        final ids = <String>{};
        for (final picture in planned.pictures) {
          final image = await _template(picture, strict: plan.fromManifest);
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
      // The clock keeps the number growing even when the store starts anew
      // with the same key.
      final seconds = now().millisecondsSinceEpoch ~/ 1000;
      catalog = (replaceAll ? const MemeStoreCatalog() : before).merged([
        for (final set in sets) set.catalogEntry,
      ], number: seconds > before.number ? seconds : before.number + 1);
      // Every picture is in place: now the sets, and the catalog last.
      if (!dryRun) {
        for (final set in sets) {
          final block = await key.setBlock(set.catalogEntry.hash);
          await _write(block, utf8.encode(set.encode()));
        }
        // An app or a bot may have written to the same folder meanwhile (#260).
        if ((await _readCatalog(catalogBlock)).number != before.number) {
          throw const MemeStoreException(
            'Somebody else changed the sets meanwhile. Run the import again.',
          );
        }
        await _write(catalogBlock, utf8.encode(catalog.encode()));
      }
      unused = await _removeUnused(catalogBlock, catalog, sets);
    } finally {
      if (!dryRun) _clearPending();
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
      unused: unused,
      pruned: prune && !dryRun,
    );
  }

  Future<MemeStoreCatalog> _readCatalog(String block) async {
    final file = _file(block);
    if (!file.existsSync()) return const MemeStoreCatalog();
    try {
      return MemeStoreCatalog.decode(
        utf8.decode(await key.open(block, file.readAsBytesSync())),
      );
    } on DamagedDataException {
      throw const MemeStoreException('The catalog of the store is damaged.');
    }
  }

  /// Counts, and with [prune] deletes, what [catalog] does not need.
  Future<int> _removeUnused(
    String catalogBlock,
    MemeStoreCatalog catalog,
    List<MemeStoreSet> written,
  ) async {
    final output = Directory(outputPath);
    if (!output.existsSync()) return 0;
    final known = {for (final set in written) set.catalogEntry.hash};
    _needed.add(catalogBlock);
    for (final entry in catalog.sets) {
      final block = await key.setBlock(entry.hash);
      _needed.add(block);
      if (known.contains(entry.hash)) continue;
      final MemeStoreSet set;
      try {
        set = MemeStoreSet.fromJson(
          jsonDecode(
            utf8.decode(await key.open(block, _file(block).readAsBytesSync())),
          ) as JsonMap,
        );
      } on Object {
        throw MemeStoreException(
          'The set "${entry.name}" in the store is damaged. Import it again.',
        );
      }
      for (final image in set.images) {
        for (final asset in [image.asset, ?image.poster]) {
          _needed.add((await key.grantFor(asset.id, asset.mimeType)).blockId);
        }
      }
    }
    var count = 0;
    for (final entry in output.listSync()) {
      final name = p.basename(entry.path);
      if (entry is! File || !isBlockId(name) || _needed.contains(name)) {
        continue;
      }
      count++;
      if (prune && !dryRun) entry.deleteSync();
    }
    return count;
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
  Future<MemeImage?> _template(
    PlannedMemePicture picture, {
    required bool strict,
  }) async {
    final id = await _store(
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
      final posterId = await _store(path, mimeType);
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
  Future<String?> _store(
    String path,
    String mimeType, {
    String? expectedId,
  }) async {
    final bytes = source.read(path);
    if (bytes.isEmpty ||
        !memeStoreSignatureMatches(
          mimeType,
          Uint8List.sublistView(
            bytes,
            0,
            bytes.length < memeStoreSignatureBytes
                ? bytes.length
                : memeStoreSignatureBytes,
          ),
        )) {
      return null;
    }
    final id = sha256.convert(bytes).toString();
    if (expectedId != null && expectedId != id) return null;
    if (!_seen.add(id)) {
      _duplicates++;
      return id;
    }
    final block = (await key.grantFor(id, mimeType)).blockId;
    _needed.add(block);
    final file = _file(block);
    if (file.existsSync() &&
        file.lengthSync() == MediaVault.blockLength(bytes.length)) {
      _alreadyStored++;
      return id;
    }
    if (!dryRun) await _write(block, bytes);
    _filesWritten++;
    _bytesWritten += bytes.length;
    return id;
  }

  /// Writes the block in one step: it is there completely or not at all.
  Future<void> _write(String block, Uint8List bytes) async {
    final pending = File('${_file(block).path}$_pendingSuffix')
      ..writeAsBytesSync(await key.seal(block, bytes), flush: true);
    pending.renameSync(_file(block).path);
  }

  static const _pendingSuffix = '.pending';

  /// Removes what an interrupted run left behind.
  void _clearPending() {
    for (final entry in Directory(outputPath).listSync()) {
      if (entry is File && entry.path.endsWith(_pendingSuffix)) {
        entry.deleteSync();
      }
    }
  }
}
