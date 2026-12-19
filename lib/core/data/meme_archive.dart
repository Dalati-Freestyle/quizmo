/// Exchange of meme sets and Meme-Party quizzes as a ZIP with a folder per
/// set (#116, `*.quizmo-memes.zip`), and the plain folder import.
///
/// ```text
/// manifest.json      schemaVersion, kind, optional quiz, sets
/// classic/           one folder per set (folder name = set name)
///   set.json         id, versionId, name, order of the pictures
///   drake.jpg        unchanged bytes
///   drake.json       picture id (SHA-256), name and text boxes
/// ```
library;

import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../models/models.dart';
import 'meme_box_suggestions.dart';

/// Marks a Quizmo meme archive in its manifest.
const memeArchiveKind = 'quizmo-memes';

/// File name ending of exported meme archives.
const memeArchiveExtension = '.quizmo-memes.zip';

/// A meme archive that cannot be read.
final class MemeArchiveException implements Exception {
  /// Creates the exception.
  const MemeArchiveException(this.message);

  /// What is wrong, for the user.
  final String message;

  @override
  String toString() => 'MemeArchiveException: $message';
}

/// The archive needs a newer Quizmo.
final class MemeArchiveUpdateRequiredException extends MemeArchiveException {
  /// Creates the exception.
  const MemeArchiveUpdateRequiredException(this.requiredVersion)
    : super('Diese Datei braucht eine neuere Quizmo-Version.');

  /// The schema the file was written with.
  final int requiredVersion;
}

/// One set read from an archive or folder, with its pictures.
final class IncomingMemeSet {
  /// Creates the set.
  const IncomingMemeSet({required this.set, required this.images});

  /// The set; ids of sets read from a plain folder are new.
  final MemeSet set;

  /// Its templates in order (picture bytes included).
  final List<MemeImage> images;
}

/// Puts a checked picture aside and returns an asset that reads it from
/// there (`MediaStaging.keep`).
typedef MediaKeeper = MediaAsset Function(MediaAsset asset);

/// The files of an archive, each read (and unpacked) only when asked for and
/// never kept: a library of GIFs is larger than the memory of a phone.
final class _ArchiveEntries extends UnmodifiableMapBase<String, Uint8List> {
  _ArchiveEntries(Archive archive)
    : _entries = {
        for (final file in archive.files)
          if (file.isFile && !_ignored(file.name)) _normalise(file.name): file,
      };

  final Map<String, ArchiveFile> _entries;

  @override
  Iterable<String> get keys => _entries.keys;

  @override
  bool containsKey(Object? key) => _entries.containsKey(key);

  @override
  Uint8List? operator [](Object? key) {
    final file = _entries[key];
    if (file == null) return null;
    final output = OutputMemoryStream(size: math.max(file.size, 1));
    try {
      file.writeContent(output);
    } on Exception {
      throw const MemeArchiveException(
        'Die Datei ist kein gültiges ZIP-Archiv.',
      );
    }
    return _own(output.getBytes());
  }
}

/// The content of an archive: sets and, for a Meme-Party, the quiz.
final class MemeArchive {
  /// Creates the content.
  const MemeArchive({required this.sets, this.quiz, this.skipped = const []});

  /// The sets in the archive.
  final List<IncomingMemeSet> sets;

  /// The Meme-Party quiz, when the archive carries one.
  final Quiz? quiz;

  /// Files that were not imported (unsupported format), for the report.
  final List<String> skipped;
}

/// Writes [sets] (and [quiz], a Meme-Party) of [library] as a ZIP.
Uint8List encodeMemeArchive(
  MemeLibrary library,
  List<MemeSet> sets, {
  Quiz? quiz,
}) {
  final output = OutputMemoryStream();
  writeMemeArchive(library, sets, output, quiz: quiz);
  return Uint8List.fromList(output.getBytes());
}

/// [encodeMemeArchive] into [output], one picture after the other: with a
/// file as output the archive is never in memory as a whole.
void writeMemeArchive(
  MemeLibrary library,
  List<MemeSet> sets,
  OutputStream output, {
  Quiz? quiz,
}) {
  final zip = ZipEncoder()..startEncode(output);
  void add(String name, List<int> bytes) =>
      zip.add(ArchiveFile.bytes(name, bytes));
  // Pictures and videos are compressed already.
  void addMedium(String name, Uint8List bytes) =>
      zip.add(ArchiveFile.noCompress(name, bytes.length, bytes));
  final folders = <String>{};
  add(
    'manifest.json',
    utf8.encode(
      const JsonEncoder.withIndent('  ').convert({
        'schemaVersion': Quiz.currentSchemaVersion,
        'kind': memeArchiveKind,
        if (quiz != null) 'quiz': quiz.toJson(),
        'sets': [for (final set in sets) set.ref.toJson()],
      }),
    ),
  );
  for (final set in sets) {
    final folder = _unique(_safeName(set.name, 'set'), folders);
    final files = <String>{};
    final entries = <JsonMap>[];
    for (final image in library.imagesOf(set)) {
      final stem = _unique(_safeName(image.name, 'meme'), files);
      final file = '$stem.${_extension(image.asset.mimeType)}';
      addMedium('$folder/$file', image.asset.bytes!);
      if (image.poster case final poster? when poster.hasData) {
        addMedium(
          '$folder/$stem$_posterSuffix.${_extension(poster.mimeType)}',
          poster.bytes!,
        );
      }
      add(
        '$folder/$stem.json',
        utf8.encode(
          const JsonEncoder.withIndent('  ').convert({
            'id': image.id,
            'name': image.name,
            'boxes': [for (final box in image.boxes) box.toJson()],
          }),
        ),
      );
      entries.add({'id': image.id, 'file': file});
    }
    add(
      '$folder/set.json',
      utf8.encode(
        const JsonEncoder.withIndent('  ').convert({
          'id': set.id,
          'versionId': set.versionId,
          'name': set.name,
          'images': entries,
        }),
      ),
    );
  }
  zip.endEncode();
}

/// Reads a meme archive or a ZIP of plain folders. [fallbackName] names the
/// set of pictures that lie directly in the root (e.g. the ZIP's name).
///
/// Everything is checked before anything is returned: a broken file throws
/// [MemeArchiveException] and imports nothing.
MemeArchive decodeMemeArchive(
  Uint8List bytes, {
  String fallbackName = 'Memes',
}) => decodeMemeArchiveStream(
  InputMemoryStream(bytes),
  fallbackName: fallbackName,
);

/// [decodeMemeArchive] from [input]. With a file stream (apps,
/// `meme_archive_file.dart`) every entry is read from the disk on its own, so
/// the archive is never held in memory as a whole (#125). [keep] puts every
/// picture aside as soon as it is checked, so they do not pile up either.
MemeArchive decodeMemeArchiveStream(
  InputStream input, {
  String fallbackName = 'Memes',
  MediaKeeper? keep,
}) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeStream(input);
  } on Object {
    throw const MemeArchiveException('Die Datei ist kein gültiges ZIP-Archiv.');
  }
  final files = _ArchiveEntries(archive);
  final manifest = files['manifest.json'];
  if (manifest == null) {
    final plain = memeSetsFromFiles(
      files,
      fallbackName: fallbackName,
      keep: keep,
    );
    if (plain.sets.isEmpty) {
      throw const MemeArchiveException(
        'Im Archiv wurden keine Meme-Vorlagen (PNG, JPEG, WebP, GIF, MP4) gefunden.',
      );
    }
    return plain;
  }
  final JsonMap json;
  try {
    json = jsonDecode(utf8.decode(manifest)) as JsonMap;
  } on Object {
    throw const MemeArchiveException('manifest.json ist beschädigt.');
  }
  final version = json['schemaVersion'];
  if (version is! int || json['kind'] != memeArchiveKind) {
    throw const MemeArchiveException(
      'manifest.json gehört zu keinem Quizmo-Meme-Archiv.',
    );
  }
  if (version > Quiz.currentSchemaVersion) {
    throw MemeArchiveUpdateRequiredException(version);
  }
  try {
    final quiz = switch (json.readObjectOrNull('quiz')) {
      final JsonMap value => Quiz.fromJson(value),
      null => null,
    };
    if (quiz != null && quiz.format is! MemeFormat) {
      throw const MemeArchiveException(
        'Das Quiz im Archiv ist keine Meme-Party.',
      );
    }
    final sets = <IncomingMemeSet>[];
    final setFiles = files.keys.where((path) => path.endsWith('/set.json'));
    for (final path in setFiles) {
      final folder = path.substring(0, path.length - 'set.json'.length);
      sets.add(_readSet(folder, files, keep));
    }
    if (sets.map((s) => s.set.id).toSet().length != sets.length) {
      throw const MemeArchiveException('Ein Meme-Set kommt doppelt vor.');
    }
    if (quiz case Quiz(format: final MemeFormat format)) {
      final ids = {for (final s in sets) s.set.id: s.set.versionId};
      for (final ref in format.sets) {
        if (ids[ref.id] != ref.versionId) {
          throw MemeArchiveException(
            'Das Set „${ref.name}“ des Quiz fehlt im Archiv.',
          );
        }
      }
    }
    return MemeArchive(sets: sets, quiz: quiz);
  } on MemeArchiveException {
    rethrow;
  } on QuizSchemaUpdateRequiredException catch (error) {
    throw MemeArchiveUpdateRequiredException(error.requiredVersion);
  } on Object catch (error) {
    throw MemeArchiveException('Das Archiv ist beschädigt: $error');
  }
}

IncomingMemeSet _readSet(
  String folder,
  Map<String, Uint8List> files,
  MediaKeeper? keep,
) {
  final json = jsonDecode(utf8.decode(files['${folder}set.json']!)) as JsonMap;
  final images = <MemeImage>[];
  for (final entry in json.readList('images', (e) => e)) {
    final file = entry.readString('file');
    final bytes = files['$folder$file'];
    if (bytes == null) {
      throw MemeArchiveException('Bild „$folder$file“ fehlt im Archiv.');
    }
    final read = _asset(bytes, file);
    if (read == null) {
      throw MemeArchiveException(
        'Bild „$folder$file“ ist kein gültiges PNG, JPEG, WebP, GIF oder MP4.',
      );
    }
    if (read.id != entry.readString('id')) {
      throw MemeArchiveException(
        'Bild „$folder$file“ ist beschädigt: sein Inhalt passt nicht zur '
        'Prüfsumme im Archiv. Die Datei wurde vermutlich unvollständig '
        'kopiert; lade sie erneut herunter.',
      );
    }
    final asset = keep?.call(read) ?? read;
    final sidecar = _sidecar(files, folder, file);
    images.add(
      MemeImage(
        asset: asset,
        poster: asset.mimeType == _video
            ? _poster(files, folder, file, keep)
            : null,
        name: sidecar?.readStringOrNull('name') ?? _stem(file),
        boxes: sidecar?['boxes'] == null
            ? const []
            : sidecar!.readList('boxes', MemeTextBox.fromJson),
      ),
    );
  }
  final set = MemeSet(
    id: json.readString('id'),
    versionId: json.readString('versionId'),
    name: json.readString('name'),
    imageIds: [for (final image in images) image.id],
  );
  final errors = [
    ...set.validationErrors,
    for (final image in images) ...image.validationErrors,
  ];
  if (errors.isNotEmpty) throw MemeArchiveException(errors.join(' '));
  return IncomingMemeSet(set: set, images: images);
}

/// Builds new sets from plain files: every top folder is a set, pictures in
/// the root form a set called [fallbackName]. A `name.json` next to a picture
/// gives its text boxes; so does a `quizmo-meme-boxes.json` (written by an
/// AI, `docs/ai-meme-guide.md`) in the picture's folder or the root.
/// Unsupported files are listed in [MemeArchive.skipped].
MemeArchive memeSetsFromFiles(
  Map<String, Uint8List> files, {
  required String fallbackName,
  MediaKeeper? keep,
}) {
  final byFolder = <String, List<MemeImage>>{};
  final seen = <String, Set<String>>{};
  final skipped = <String>[];
  final paths = files.keys.toList()..sort();
  // AI box files by directory ('' = root, applies everywhere).
  final suggested = <String, Map<String, List<MemeTextBox>>>{};
  for (final path in paths) {
    if (memeMatchName(path) != memeMatchName(memeBoxFileName) ||
        !path.toLowerCase().endsWith('.json')) {
      continue;
    }
    final directory = path.contains('/')
        ? path.substring(0, path.lastIndexOf('/') + 1)
        : '';
    try {
      suggested[directory] = parseMemeBoxFile(utf8.decode(files[path]!));
    } on Object {
      skipped.add(path);
    }
  }
  for (final path in paths) {
    if (path.toLowerCase().endsWith('.json')) continue;
    if (_isPoster(path)) {
      // Belongs to the video next to it; alone it is an ordinary picture.
      final directory = path.contains('/')
          ? path.substring(0, path.lastIndexOf('/') + 1)
          : '';
      final video =
          '${_stem(path).substring(0, _stem(path).length - _posterSuffix.length)}.mp4';
      if (paths.any(
        (other) => other.toLowerCase() == '$directory$video'.toLowerCase(),
      )) {
        continue;
      }
    }
    final slash = path.indexOf('/');
    final folder = slash < 0 ? fallbackName : path.substring(0, slash);
    final read = _asset(files[path]!, path);
    if (read == null) {
      skipped.add(path);
      continue;
    }
    final asset = keep?.call(read) ?? read;
    final directory = path.contains('/')
        ? path.substring(0, path.lastIndexOf('/') + 1)
        : '';
    final file = path.substring(directory.length);
    JsonMap? sidecar;
    try {
      sidecar = _sidecar(files, directory, file);
    } on Object {
      sidecar = null;
    }
    List<MemeTextBox> boxes;
    try {
      boxes = sidecar?['boxes'] == null
          ? const []
          : sidecar!.readList('boxes', MemeTextBox.fromJson);
    } on Object {
      boxes = const [];
    }
    if (boxes.isEmpty) {
      boxes =
          suggested[directory]?[memeMatchName(file)] ??
          suggested['']?[memeMatchName(file)] ??
          const [];
    }
    final images = byFolder.putIfAbsent(folder, () => []);
    if (!seen.putIfAbsent(folder, () => {}).add(asset.id)) continue;
    images.add(
      MemeImage(
        asset: asset,
        name: _stem(file),
        boxes: boxes,
        poster: asset.mimeType == _video
            ? _poster(files, directory, file, keep)
            : null,
      ),
    );
  }
  return MemeArchive(
    sets: [
      for (final MapEntry(key: name, value: images) in byFolder.entries)
        if (images.isNotEmpty)
          IncomingMemeSet(
            set: MemeSet(
              id: newMemeUuid(),
              versionId: newMemeUuid(),
              name: name.trim().isEmpty ? fallbackName : name,
              imageIds: [for (final image in images) image.id],
            ),
            images: images,
          ),
    ],
    skipped: skipped,
  );
}

JsonMap? _sidecar(Map<String, Uint8List> files, String folder, String file) {
  final bytes = files['$folder${_stem(file)}.json'];
  if (bytes == null) return null;
  return jsonDecode(utf8.decode(bytes)) as JsonMap;
}

const _video = 'video/mp4';

/// A video template `name.mp4` takes its still frame from `name.poster.jpg`
/// (or `.jpeg`, `.png`, `.webp`) next to it.
const _posterSuffix = '.poster';

bool _isPoster(String path) {
  final dot = path.lastIndexOf('.');
  final extension = dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
  return const {'png', 'jpg', 'jpeg', 'webp'}.contains(extension) &&
      _stem(path).toLowerCase().endsWith(_posterSuffix);
}

/// The poster of the video [file] in [folder], `null` when there is none
/// (or it is no still picture).
MediaAsset? _poster(
  Map<String, Uint8List> files,
  String folder,
  String file,
  MediaKeeper? keep,
) {
  for (final extension in const ['jpg', 'jpeg', 'png', 'webp']) {
    final bytes = files['$folder${_stem(file)}$_posterSuffix.$extension'];
    if (bytes == null) continue;
    final asset = _asset(bytes, '.$extension');
    if (asset != null && memePosterTypes.contains(asset.mimeType)) {
      return keep?.call(asset) ?? asset;
    }
  }
  return null;
}

/// The picture as an asset (unchanged bytes), `null` when it is no
/// supported meme picture.
MediaAsset? _asset(Uint8List bytes, String path) {
  final dot = path.lastIndexOf('.');
  final extension = dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
  if (!const {'png', 'jpg', 'jpeg', 'webp', 'gif', 'mp4'}.contains(extension)) {
    return null;
  }
  try {
    return MediaAsset.upload(bytes, extension);
    // Only a file that is no picture; running out of memory is no damage and
    // must not be reported as one.
  } on JsonContractException {
    return null;
  }
}

/// [bytes] in a list of their own. An entry read from the archive may be a
/// view into the whole archive; keeping such a view in the library would
/// keep the entire archive in memory.
Uint8List _own(Uint8List bytes) =>
    bytes.lengthInBytes == bytes.buffer.lengthInBytes
    ? bytes
    : Uint8List.fromList(bytes);

String _normalise(String path) =>
    path.replaceAll(r'\', '/').replaceFirst(RegExp('^/+'), '');

bool _ignored(String path) {
  final name = _normalise(path);
  return name.startsWith('__MACOSX/') ||
      name.split('/').any((part) => part.startsWith('.')) ||
      name.endsWith('Thumbs.db');
}

String _stem(String file) {
  final name = file.contains('/')
      ? file.substring(file.lastIndexOf('/') + 1)
      : file;
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? name : name.substring(0, dot);
}

String _extension(String mimeType) => switch (mimeType) {
  'image/png' => 'png',
  'image/jpeg' => 'jpg',
  'image/webp' => 'webp',
  'image/gif' => 'gif',
  'video/mp4' => 'mp4',
  _ => 'bin',
};

String _safeName(String name, String fallback) {
  final cleaned = name
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), '-')
      .replaceAll(RegExp(r'^\.+'), '');
  return cleaned.isEmpty ? fallback : cleaned;
}

String _unique(String name, Set<String> taken) {
  var candidate = name;
  for (var i = 2; !taken.add(candidate.toLowerCase()); i++) {
    candidate = '$name-$i';
  }
  return candidate;
}
