/// The fixed meme sets of a server: the list of sets, the content of one set
/// and the plan that turns a meme archive (`*.quizmo-memes.zip`, see
/// `meme_archive.dart`) or a folder with the same layout into them.
///
/// On the server all of it lies encrypted (#228): one flat folder of blocks,
/// whose names follow from the operator's key (`library_key.dart`):
///
/// ```text
/// catalog   {"version":1,"number","sets":[{"id","versionId","name","count","hash"}]}
/// set       {"id","versionId","name","images":[MemeImage without data]}
/// asset     unchanged bytes of one picture, video or poster
/// ```
///
/// This file is pure Dart (layout, JSON, planning). The part that reads and
/// writes files is `meme_store_writer_io.dart`.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/models.dart';
import 'meme_archive.dart' show memeArchiveExtension, memeArchiveKind;
import 'meme_box_suggestions.dart';

/// Version of the store layout, written to the catalog.
const memeStoreVersion = 1;

/// Largest JSON file (manifest, `set.json`, sidecar, box file) an import
/// reads into memory.
const memeStoreMaxJsonBytes = 32 * 1024 * 1024;

/// How many leading bytes [memeStoreSignatureMatches] looks at.
const memeStoreSignatureBytes = 12;

final _assetIdPattern = RegExp(r'^[a-f0-9]{64}$');

/// Whether [id] is a lowercase hex SHA-256.
bool isMemeStoreAssetId(String id) => _assetIdPattern.hasMatch(id);

/// An input that cannot be imported, or a store that cannot be read.
final class MemeStoreException implements Exception {
  /// Creates the exception.
  const MemeStoreException(this.message);

  /// What is wrong.
  final String message;

  @override
  String toString() => 'MemeStoreException: $message';
}

/// One set in the catalog.
final class MemeStoreCatalogEntry {
  /// Creates the entry.
  const MemeStoreCatalogEntry({
    required this.id,
    required this.versionId,
    required this.name,
    required this.count,
    required this.hash,
  });

  /// Restores an entry from [json].
  factory MemeStoreCatalogEntry.fromJson(JsonMap json) => MemeStoreCatalogEntry(
    id: json.readString('id'),
    versionId: json.readString('versionId'),
    name: json.readString('name'),
    count: json.readIntOrNull('count') ?? 0,
    hash: json.readString('hash'),
  );

  /// Fixed id of the set.
  final String id;

  /// Version of the set.
  final String versionId;

  /// Name of the set.
  final String name;

  /// Number of templates in the set.
  final int count;

  /// SHA-256 of the set's content ([MemeStoreSet.encode]): its block follows
  /// from it, and no other content passes for the set.
  final String hash;

  /// The reference a meme quiz stores.
  MemeSetRef get ref => MemeSetRef(id: id, versionId: versionId, name: name);

  /// Serializes the entry.
  JsonMap toJson() => {
    'id': id,
    'versionId': versionId,
    'name': name,
    'count': count,
    'hash': hash,
  };
}

/// The list of the sets.
final class MemeStoreCatalog {
  /// Creates a catalog.
  const MemeStoreCatalog({this.sets = const [], this.number = 0});

  /// Restores a catalog from [json]; a newer layout is refused.
  factory MemeStoreCatalog.fromJson(JsonMap json) {
    final version = json['version'];
    if (version is! int || version < 1) {
      throw const MemeStoreException('The catalog has no valid version.');
    }
    if (version > memeStoreVersion) {
      throw MemeStoreException(
        'The catalog has version $version; this tool writes version '
        '$memeStoreVersion.',
      );
    }
    return MemeStoreCatalog(
      number: json.readInt('number'),
      sets: json.readList('sets', MemeStoreCatalogEntry.fromJson),
    );
  }

  /// Decodes the content of the catalog.
  factory MemeStoreCatalog.decode(String contents) {
    try {
      return MemeStoreCatalog.fromJson(jsonDecode(contents) as JsonMap);
    } on MemeStoreException {
      rethrow;
    } on Object catch (error) {
      throw MemeStoreException('The catalog is damaged: $error');
    }
  }

  /// Grows with every import, so an app notices when a server hands out an
  /// old list.
  final int number;

  /// The sets of the store.
  final List<MemeStoreCatalogEntry> sets;

  /// This catalog with [added]: a set with a known id replaces that set (and
  /// keeps its place), every other set is appended. The [number] must be
  /// higher than before.
  MemeStoreCatalog merged(
    Iterable<MemeStoreCatalogEntry> added, {
    required int number,
  }) {
    final byId = {for (final entry in added) entry.id: entry};
    final known = {for (final entry in sets) entry.id};
    return MemeStoreCatalog(
      number: number,
      sets: [
        for (final entry in sets) byId[entry.id] ?? entry,
        for (final entry in byId.values)
          if (!known.contains(entry.id)) entry,
      ],
    );
  }

  /// Serializes the catalog.
  JsonMap toJson() => {
    'version': memeStoreVersion,
    'number': number,
    'sets': [for (final entry in sets) entry.toJson()],
  };

  /// Encodes the catalog.
  String encode() => jsonEncode(toJson());
}

/// The content of one set with the metadata of its
/// templates (no picture bytes).
final class MemeStoreSet {
  /// Creates the set.
  const MemeStoreSet({
    required this.id,
    required this.versionId,
    required this.name,
    required this.images,
  });

  /// Restores a set from [json]; every template goes through
  /// [MemeImage.fromJson].
  factory MemeStoreSet.fromJson(JsonMap json) => MemeStoreSet(
    id: json.readString('id'),
    versionId: json.readString('versionId'),
    name: json.readString('name'),
    images: json.readList('images', MemeImage.fromJson),
  );

  /// Fixed id of the set.
  final String id;

  /// Version of the set.
  final String versionId;

  /// Name of the set.
  final String name;

  /// The templates in order, without bytes.
  final List<MemeImage> images;

  /// The set as the library keeps it.
  MemeSet get set => MemeSet(
    id: id,
    versionId: versionId,
    name: name,
    imageIds: [for (final image in images) image.id],
  );

  /// Its line in the catalog.
  MemeStoreCatalogEntry get catalogEntry => MemeStoreCatalogEntry(
    id: id,
    versionId: versionId,
    name: name,
    count: images.length,
    hash: sha256.convert(utf8.encode(encode())).toString(),
  );

  /// Serializes the set; every template is exactly
  /// `MemeImage.toJson(includeData: false)`.
  JsonMap toJson() => {
    'id': id,
    'versionId': versionId,
    'name': name,
    'images': [for (final image in images) image.toJson(includeData: false)],
  };

  /// Encodes the set for its block.
  String encode() => jsonEncode(toJson());
}

/// MIME type of a meme template file by its extension, `null` for a file
/// that is no supported template (PNG, JPEG, WebP, GIF, MP4).
String? memeStoreMimeType(String path) {
  final dot = path.lastIndexOf('.');
  return switch (dot < 0 ? '' : path.substring(dot + 1).toLowerCase()) {
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'webp' => 'image/webp',
    'gif' => 'image/gif',
    'mp4' => 'video/mp4',
    _ => null,
  };
}

/// Whether the first bytes of a file ([head], at least
/// [memeStoreSignatureBytes] of them when the file is that long) fit
/// [mimeType]; the same check as `MediaAsset.validate`.
bool memeStoreSignatureMatches(String mimeType, List<int> head) {
  bool starts(List<int> signature) =>
      head.length >= signature.length &&
      signature.indexed.every((e) => head[e.$1] == e.$2);
  String chunk(int start, int end) =>
      head.length < end ? '' : String.fromCharCodes(head.sublist(start, end));
  return switch (mimeType) {
    'image/png' => starts(const [137, 80, 78, 71, 13, 10, 26, 10]),
    'image/jpeg' => starts(const [255, 216, 255]),
    'image/webp' => chunk(0, 4) == 'RIFF' && chunk(8, 12) == 'WEBP',
    'image/gif' => chunk(0, 6) == 'GIF87a' || chunk(0, 6) == 'GIF89a',
    'video/mp4' => chunk(4, 8) == 'ftyp',
    _ => false,
  };
}

/// The name of an archive entry or file as the import uses it (forward
/// slashes, no leading slash), `null` for files that are never imported
/// (hidden files, `__MACOSX`, `Thumbs.db`).
String? memeStoreEntryName(String path) {
  final name = path.replaceAll(r'\', '/').replaceFirst(RegExp('^/+'), '');
  final ignored =
      name.isEmpty ||
      name.startsWith('__MACOSX/') ||
      name.split('/').any((part) => part.startsWith('.')) ||
      name.endsWith('Thumbs.db');
  return ignored ? null : name;
}

/// The set name for pictures in the root of the input called [fileName]
/// (`public.quizmo-memes.zip` → `public`).
String memeStoreFallbackName(String fileName) {
  final lower = fileName.toLowerCase();
  for (final ending in const [memeArchiveExtension, '.zip']) {
    if (lower.endsWith(ending) && lower.length > ending.length) {
      return fileName.substring(0, fileName.length - ending.length);
    }
  }
  return fileName.trim().isEmpty ? 'Memes' : fileName;
}

/// One template of a [MemeStorePlan]: where its bytes are and what is known
/// about it before they are read.
final class PlannedMemePicture {
  /// Creates the picture.
  const PlannedMemePicture({
    required this.path,
    required this.mimeType,
    required this.name,
    this.boxes = const [],
    this.crop,
    this.expectedId,
    this.posterPaths = const [],
  });

  /// Entry name of the bytes in the input.
  final String path;

  /// MIME type by the file extension.
  final String mimeType;

  /// Name of the template.
  final String name;

  /// Its text boxes; empty when it is not tagged.
  final List<MemeTextBox> boxes;

  /// The part of the picture it shows, `null` for all of it.
  final MemeCrop? crop;

  /// The SHA-256 the archive promises (`set.json`); `null` for plain folders.
  final String? expectedId;

  /// Candidates for the poster of a video, best first.
  final List<String> posterPaths;
}

/// One set of a [MemeStorePlan].
final class PlannedMemeSet {
  /// Creates the set.
  const PlannedMemeSet({
    required this.name,
    required this.pictures,
    this.id,
    this.versionId,
  });

  /// Id from `set.json`; `null` for a plain folder (see [plainMemeSetId]).
  final String? id;

  /// Version from `set.json`; `null` for a plain folder.
  final String? versionId;

  /// Name of the set.
  final String name;

  /// Its templates in order.
  final List<PlannedMemePicture> pictures;
}

/// What an import is going to do, decided from the file names and the small
/// JSON files only.
final class MemeStorePlan {
  /// Creates the plan.
  const MemeStorePlan({
    required this.sets,
    required this.fromManifest,
    this.skipped = const [],
  });

  /// The sets to import.
  final List<PlannedMemeSet> sets;

  /// Whether the input is a Quizmo meme archive (with `manifest.json`): ids
  /// and versions come from it and every damage is an error. Otherwise the
  /// input is plain folders: a file that is no picture is skipped.
  final bool fromManifest;

  /// Files that are not imported (unsupported or not part of a set).
  final List<String> skipped;
}

/// Plans the import of an input with the entries [paths] (names from
/// [memeStoreEntryName]). [readText] returns the content of a small JSON
/// entry. Nothing but JSON is read here.
///
/// With a `manifest.json` the input is a meme archive and is checked like
/// `decodeMemeArchive` does (a broken one throws [MemeStoreException]);
/// without one every top folder is a set and pictures in the root form the
/// set [fallbackName], like `memeSetsFromFiles`.
MemeStorePlan planMemeStore(
  Iterable<String> paths,
  String Function(String path) readText, {
  required String fallbackName,
}) {
  final all = paths.toSet();
  if (!all.contains('manifest.json')) {
    final plan = _planPlainFolders(all, readText, fallbackName);
    if (plan.sets.isEmpty) {
      throw const MemeStoreException(
        'No meme templates (PNG, JPEG, WebP, GIF, MP4) found in the input.',
      );
    }
    return plan;
  }
  final JsonMap manifest;
  try {
    manifest = jsonDecode(readText('manifest.json')) as JsonMap;
  } on MemeStoreException {
    rethrow;
  } on Object {
    throw const MemeStoreException('manifest.json is damaged.');
  }
  final version = manifest['schemaVersion'];
  if (version is! int || manifest['kind'] != memeArchiveKind) {
    throw const MemeStoreException(
      'manifest.json does not belong to a Quizmo meme archive.',
    );
  }
  if (version > Quiz.currentSchemaVersion) {
    throw MemeStoreException(
      'The archive was written with schema $version; this tool reads up to '
      '${Quiz.currentSchemaVersion}. Update Quizmo and try again.',
    );
  }
  final used = <String>{'manifest.json'};
  final sets = <PlannedMemeSet>[];
  final setFiles = all.where((path) => path.endsWith('/set.json')).toList()
    ..sort();
  for (final path in setFiles) {
    final folder = path.substring(0, path.length - 'set.json'.length);
    used.add(path);
    try {
      sets.add(_planArchiveSet(folder, all, readText, used));
    } on MemeStoreException {
      rethrow;
    } on Object catch (error) {
      throw MemeStoreException('The set in "$folder" is damaged: $error');
    }
  }
  if (sets.isEmpty) {
    throw const MemeStoreException('The archive contains no meme set.');
  }
  if (sets.map((set) => set.id).toSet().length != sets.length) {
    throw const MemeStoreException('A meme set occurs twice in the archive.');
  }
  return MemeStorePlan(
    sets: sets,
    fromManifest: true,
    skipped: [
      for (final path in all.toList()..sort())
        if (!used.contains(path)) path,
    ],
  );
}

PlannedMemeSet _planArchiveSet(
  String folder,
  Set<String> all,
  String Function(String path) readText,
  Set<String> used,
) {
  final json = jsonDecode(readText('${folder}set.json')) as JsonMap;
  final pictures = <PlannedMemePicture>[];
  for (final entry in json.readList('images', (e) => e)) {
    final file = entry.readString('file');
    final path = '$folder$file';
    if (!all.contains(path)) {
      throw MemeStoreException('Picture "$path" is missing in the archive.');
    }
    final mimeType = memeStoreMimeType(file);
    final id = entry.readString('id');
    if (mimeType == null || !isMemeStoreAssetId(id)) {
      throw MemeStoreException('Picture "$path" is damaged.');
    }
    used.add(path);
    final sidecarPath = '$folder${_stem(file)}.json';
    final sidecar = all.contains(sidecarPath)
        ? jsonDecode(readText(sidecarPath)) as JsonMap
        : null;
    if (sidecar != null) used.add(sidecarPath);
    final (boxes, crop) = MemeImage.layoutFromJson(sidecar ?? const {});
    final posters = mimeType == _video
        ? _posterPaths(all, folder, file)
        : const <String>[];
    used.addAll(posters);
    pictures.add(
      PlannedMemePicture(
        path: path,
        mimeType: mimeType,
        expectedId: id,
        name: sidecar?.readStringOrNull('name') ?? _stem(file),
        boxes: boxes,
        crop: crop,
        posterPaths: posters,
      ),
    );
  }
  final set = MemeSet(
    id: json.readString('id'),
    versionId: json.readString('versionId'),
    name: json.readString('name'),
    imageIds: [for (final picture in pictures) picture.expectedId!],
  );
  final errors = [
    ...set.validationErrors,
    for (final picture in pictures)
      ...MemeImage(
        asset: MediaAsset(id: picture.expectedId!, mimeType: picture.mimeType),
        boxes: picture.boxes,
        crop: picture.crop,
      ).validationErrors,
  ];
  if (errors.isNotEmpty) {
    throw MemeStoreException('The set in "$folder": ${errors.join(' ')}');
  }
  return PlannedMemeSet(
    id: set.id,
    versionId: set.versionId,
    name: set.name,
    pictures: pictures,
  );
}

MemeStorePlan _planPlainFolders(
  Set<String> all,
  String Function(String path) readText,
  String fallbackName,
) {
  final paths = all.toList()..sort();
  final lowerPaths = {for (final path in paths) path.toLowerCase()};
  final skipped = <String>[];
  // AI box files by directory ('' = root, applies everywhere).
  final suggested = <String, Map<String, List<MemeTextBox>>>{};
  for (final path in paths) {
    if (memeMatchName(path) != memeMatchName(memeBoxFileName) ||
        !path.toLowerCase().endsWith('.json')) {
      continue;
    }
    try {
      suggested[_directory(path)] = parseMemeBoxFile(readText(path));
    } on Object {
      skipped.add(path);
    }
  }
  final byFolder = <String, List<PlannedMemePicture>>{};
  for (final path in paths) {
    if (path.toLowerCase().endsWith('.json')) continue;
    final directory = _directory(path);
    if (_isPoster(path)) {
      // Belongs to the video next to it; alone it is an ordinary picture.
      final stem = _stem(path);
      final video =
          '${stem.substring(0, stem.length - _posterSuffix.length)}.mp4';
      if (lowerPaths.contains('$directory$video'.toLowerCase())) continue;
    }
    final mimeType = memeStoreMimeType(path);
    if (mimeType == null) {
      skipped.add(path);
      continue;
    }
    final slash = path.indexOf('/');
    final folder = slash < 0 ? fallbackName : path.substring(0, slash);
    final file = path.substring(directory.length);
    var boxes = const <MemeTextBox>[];
    MemeCrop? crop;
    final sidecarPath = '$directory${_stem(file)}.json';
    if (all.contains(sidecarPath)) {
      try {
        final sidecar = jsonDecode(readText(sidecarPath)) as JsonMap;
        (boxes, crop) = MemeImage.layoutFromJson(sidecar);
      } on Object {
        boxes = const [];
      }
    }
    if (boxes.isEmpty && crop == null) {
      boxes =
          suggested[directory]?[memeMatchName(file)] ??
          suggested['']?[memeMatchName(file)] ??
          const [];
    }
    if (boxes.length > memeMaxBoxes) boxes = const [];
    byFolder
        .putIfAbsent(folder, () => [])
        .add(
          PlannedMemePicture(
            path: path,
            mimeType: mimeType,
            name: _stem(file),
            boxes: boxes,
            crop: crop,
            posterPaths: mimeType == _video
                ? _posterPaths(all, directory, file)
                : const [],
          ),
        );
  }
  return MemeStorePlan(
    fromManifest: false,
    skipped: skipped,
    sets: [
      for (final MapEntry(key: name, value: pictures) in byFolder.entries)
        PlannedMemeSet(
          name: name.trim().isEmpty ? fallbackName : name,
          pictures: pictures,
        ),
    ],
  );
}

/// The id of a set read from a plain folder called [name]. Unlike the app's
/// folder import (a new random id every time) it is derived from the name,
/// so importing the same folder again replaces the set instead of adding a
/// second one.
String plainMemeSetId(String name) =>
    _uuidOf('quizmo-meme-store-set:${name.trim().toLowerCase()}');

/// The version of a set read from a plain folder: derived from its
/// templates, so it changes exactly when a picture is added or removed.
String plainMemeSetVersionId(Iterable<String> imageIds) =>
    _uuidOf('quizmo-meme-store-version:${(imageIds.toList()..sort()).join()}');

String _uuidOf(String seed) {
  final hex = sha256.convert(utf8.encode(seed)).toString();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20, 32)}';
}

const _video = 'video/mp4';

/// A video template `name.mp4` takes its still frame from `name.poster.jpg`
/// (or `.jpeg`, `.png`, `.webp`) next to it.
const _posterSuffix = '.poster';

bool _isPoster(String path) =>
    memePosterTypes.contains(memeStoreMimeType(path)) &&
    _stem(path).toLowerCase().endsWith(_posterSuffix);

List<String> _posterPaths(Set<String> all, String folder, String file) => [
  for (final extension in const ['jpg', 'jpeg', 'png', 'webp'])
    if (all.contains('$folder${_stem(file)}$_posterSuffix.$extension'))
      '$folder${_stem(file)}$_posterSuffix.$extension',
];

String _directory(String path) =>
    path.contains('/') ? path.substring(0, path.lastIndexOf('/') + 1) : '';

String _stem(String file) {
  final name = file.contains('/')
      ? file.substring(file.lastIndexOf('/') + 1)
      : file;
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? name : name.substring(0, dot);
}
