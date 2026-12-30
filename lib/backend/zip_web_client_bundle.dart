/// A [WebClientBundle] backed by a zip archive.
///
/// The Flutter Web build is a deep tree (`assets/`, `canvaskit/`, `icons/`,
/// …). Flutter's `pubspec.yaml` only bundles files that sit *directly* in a
/// declared asset folder, so shipping that tree verbatim would mean listing
/// every nested directory by hand and re-listing it after every upgrade.
/// Packing the build into a single zip sidesteps that entirely.
///
/// The archive is decoded once and then kept in memory. Decoding a zip only
/// reads the central directory; the (compressed) payload of an entry is
/// inflated lazily on the first request and cached afterwards, so a client that
/// never asks for `canvaskit.wasm` never pays for it. Browsers take the payload
/// as it is ([ZipWebClientBundle.describe]), so usually nothing is inflated.
///
/// This library is pure Dart — it works on every platform, which keeps the
/// `dart:io` and Flutter specific parts down to "where do the bytes come from".
library;

import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'web_client_bundle.dart';

/// Supplies the raw bytes of the zip archive.
typedef ArchiveLoader = Future<Uint8List> Function();

/// Serves the Flutter Web build from a zip archive.
final class ZipWebClientBundle implements DescribedWebClientBundle {
  /// Creates a bundle that decodes the archive returned by [loadArchive].
  ZipWebClientBundle({
    required ArchiveLoader loadArchive,
    this.description = 'zip archive',
  }) : _loadArchive = loadArchive;

  /// Creates a bundle over an already loaded [bytes] archive.
  ZipWebClientBundle.fromBytes(
    Uint8List bytes, {
    this.description = 'zip archive',
  }) : _loadArchive = (() async => bytes);

  @override
  final String description;

  final ArchiveLoader _loadArchive;
  final Map<String, Uint8List> _cache = {};
  final Map<String, WebFileInfo> _described = {};

  Uint8List _bytes = Uint8List(0);
  Map<String, ZipFileHeader> _headers = const {};
  Archive? _archive;
  Future<int>? _preparing;

  @override
  Future<int> prepare() => _preparing ??= _decode();

  @override
  Future<Uint8List?> read(String path) async {
    if (path.isEmpty) return null;
    final cached = _cache[path];
    if (cached != null) return cached;

    await prepare();
    final entry = _archive?.findFile(path);
    if (entry == null || !entry.isFile) return null;

    final bytes = entry.readBytes();
    if (bytes == null) return null;
    return _cache[path] = bytes;
  }

  @override
  Future<WebFileInfo?> describe(String path) async {
    if (_described[path] case final known?) return known;
    await prepare();
    final header = _headers[path];
    if (header == null || !(_archive?.findFile(path)?.isFile ?? false)) {
      return null;
    }
    return _described[path] = WebFileInfo(
      tag:
          '${header.crc32.toRadixString(16)}'
          '${header.uncompressedSize.toRadixString(16)}',
      gzip: _gzipOf(header),
    );
  }

  /// A zip entry and a gzip stream hold the very same deflate data, only the
  /// frame around it differs: 10 bytes before, checksum and size after it.
  Uint8List? _gzipOf(ZipFileHeader header) {
    const deflate = 8;
    final size = header.compressedSize;
    if (header.compressionMethod != deflate ||
        size > header.uncompressedSize * 0.9) {
      return null;
    }
    final data = ByteData.sublistView(_bytes);
    final local = header.localHeaderOffset;
    final start =
        local +
        30 +
        data.getUint16(local + 26, Endian.little) +
        data.getUint16(local + 28, Endian.little);
    final packed = Uint8List(size + 18)
      ..setAll(0, const [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0xff])
      ..setRange(10, 10 + size, _bytes, start);
    ByteData.sublistView(packed)
      ..setUint32(size + 10, header.crc32, Endian.little)
      ..setUint32(size + 14, header.uncompressedSize, Endian.little);
    return packed;
  }

  Future<int> _decode() async {
    final bytes = await _loadArchive();
    if (bytes.isEmpty) return 0;
    final decoder = ZipDecoder();
    final archive = decoder.decodeBytes(bytes);
    _bytes = bytes;
    _headers = {
      for (final header in decoder.directory.fileHeaders)
        header.filename: header,
    };
    _archive = archive;
    return archive.files.where((file) => file.isFile).length;
  }
}
