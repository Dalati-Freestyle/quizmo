/// The whole library of a device as one document (#222, #224): quizzes, meme
/// sets with the counts of their templates, the question pool with its
/// statistics and the running clean up. Media are only named in it; they
/// follow in the same file ([LibraryContainer]) or are fetched one by one
/// where they are missing (a sync in the LAN).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/models.dart';

/// Marks a library document.
const libraryDocumentKind = 'quizmo-library';

/// Newest version of the document this app reads and the one it writes.
const libraryDocumentVersion = 1;

/// File name ending of an exported library.
const libraryFileExtension = '.quizmo-library';

/// A library document that cannot be used; [message] is a message key.
final class LibraryDocumentException implements Exception {
  const LibraryDocumentException(this.message);

  static const damaged = LibraryDocumentException(
    'Die Bibliotheksdatei ist beschädigt. Es wurde nichts übernommen.',
  );
  static const update = LibraryDocumentException(
    'Diese Bibliothek braucht eine neuere Quizmo-Version. Bitte Quizmo aktualisieren und erneut versuchen.',
  );

  final String message;

  @override
  String toString() => message;
}

/// The device a library comes from or goes to.
final class LibraryDevice {
  const LibraryDevice({required this.id, required this.name});

  factory LibraryDevice.fromJson(JsonMap json) => LibraryDevice(
    id: switch (json.readString('id')) {
      final id when RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(id) => id,
      _ => throw const JsonContractException('Invalid device.'),
    },
    name: json.readString('name'),
  );

  /// Random and fixed per device: whose counts are whose.
  final String id;
  final String name;

  JsonMap toJson() => {'id': id, 'name': name};
}

/// What a device holds, as far as it is exchanged.
final class LibraryContents {
  const LibraryContents({
    this.quizzes = const [],
    this.memes = const MemeLibrary(),
    this.pool = const QuestionPool(),
    this.cleanup,
  });

  final List<Quiz> quizzes;
  final MemeLibrary memes;
  final QuestionPool pool;

  /// The running clean up as it is stored (`MemeCleanup.toJson`).
  final JsonMap? cleanup;

  /// Only what is chosen: without quizzes, only [setIds], without the pool.
  LibraryContents only({
    bool quizzes = true,
    Set<String>? setIds,
    bool pool = true,
  }) {
    final sets = {
      for (final set in memes.sets.values)
        if (setIds == null || setIds.contains(set.id)) set.id: set,
    };
    return LibraryContents(
      quizzes: quizzes ? this.quizzes : const [],
      pool: pool ? this.pool : const QuestionPool(),
      memes: MemeLibrary(
        images: memes.images,
        sets: sets,
        feedback: memes.feedback,
      ),
      cleanup: sets.isEmpty ? null : cleanup,
    );
  }

  /// As [device] hands it out: templates of its sets only, no trash, counts
  /// under the id of the device.
  LibraryContents sentFrom(LibraryDevice device) {
    final used = {for (final set in memes.sets.values) ...set.imageIds};
    return LibraryContents(
      quizzes: quizzes,
      cleanup: cleanup,
      memes: MemeLibrary(
        images: {
          for (final entry in memes.images.entries)
            if (used.contains(entry.key)) entry.key: entry.value,
        },
        sets: memes.sets,
        feedback: {
          for (final entry in memes.feedback.entries)
            if (used.contains(entry.key))
              entry.key: entry.value.sentFrom(device.id),
        },
      ),
      pool: QuestionPool([
        for (final entry in pool.entries) entry.sentFrom(device.id),
      ]),
    );
  }

  JsonMap toJson() => {
    'quizzes': [for (final quiz in quizzes) quiz.toJson()],
    'memes': memes.toJson(),
    'pool': pool.toJson(),
    'cleanup': ?cleanup,
  };
}

/// One medium of a library.
final class LibraryMedium {
  const LibraryMedium({
    required this.id,
    required this.mimeType,
    required this.bytes,
  });

  final String id;
  final String mimeType;

  /// Its size.
  final int bytes;
}

/// A library document: who it is from, what it holds and which media belong
/// to it.
final class LibraryDocument {
  LibraryDocument._(this.device, this.createdAt, this._contents, this.media);

  /// The document of [contents] of [device]. [lengthOf] gives the size of a
  /// medium; templates whose picture is gone are left out.
  factory LibraryDocument.of(
    LibraryContents contents, {
    required LibraryDevice device,
    required DateTime createdAt,
    required int? Function(MediaAsset asset) lengthOf,
  }) {
    final gone = {
      for (final image in contents.memes.images.values)
        if (lengthOf(image.asset) == null) image.id,
    };
    final memes = contents.memes;
    final sent = LibraryContents(
      quizzes: contents.quizzes,
      pool: contents.pool,
      cleanup: contents.cleanup,
      memes: gone.isEmpty
          ? memes
          : MemeLibrary(
              images: {
                for (final entry in memes.images.entries)
                  if (!gone.contains(entry.key)) entry.key: entry.value,
              },
              sets: {
                for (final set in memes.sets.values)
                  set.id: set.copyWith(
                    imageIds: [
                      for (final id in set.imageIds)
                        if (!gone.contains(id)) id,
                    ],
                  ),
              },
              feedback: memes.feedback,
            ),
    ).sentFrom(device);
    final assets = <String, MediaAsset>{};
    final json = MediaAsset.collectInto(
      (asset) => assets[asset.id] = asset,
      sent.toJson,
    );
    return LibraryDocument._(device, createdAt, json, [
      for (final asset in assets.values)
        LibraryMedium(
          id: asset.id,
          mimeType: asset.mimeType,
          bytes:
              lengthOf(asset) ??
              (throw const LibraryDocumentException(
                'Ein Bild, Ton oder Video fehlt auf diesem Gerät.',
              )),
        ),
    ])..assets = assets;
  }

  /// Reads the [encode]d document. Nothing is guessed: a damaged one throws,
  /// a newer one asks for an update.
  factory LibraryDocument.decode(List<int> bytes) {
    final JsonMap json;
    try {
      json = jsonDecode(utf8.decode(bytes)) as JsonMap;
    } on Object {
      throw LibraryDocumentException.damaged;
    }
    final version = json['version'];
    final schema = json['schemaVersion'];
    if (json['kind'] != libraryDocumentKind ||
        version is! int ||
        schema is! int) {
      throw LibraryDocumentException.damaged;
    }
    if (version > libraryDocumentVersion ||
        schema > Quiz.currentSchemaVersion) {
      throw LibraryDocumentException.update;
    }
    try {
      final ids = <String>{};
      final document = LibraryDocument._(
        LibraryDevice.fromJson(json.readObject('device')),
        DateTime.fromMicrosecondsSinceEpoch(
          json.readInt('createdAtMicros'),
          isUtc: true,
        ),
        json.readObject('contents'),
        json.readList('media', (entry) {
          final medium = LibraryMedium(
            id: entry.readString('id'),
            mimeType: entry.readString('mimeType'),
            bytes: entry.readInt('bytes'),
          );
          if (!_sha.hasMatch(medium.id) ||
              medium.bytes <= 0 ||
              !ids.add(medium.id)) {
            throw LibraryDocumentException.damaged;
          }
          return medium;
        }),
      );
      // Everything is read once before anybody builds on it, and every
      // medium it needs is there.
      final contents = document.contents();
      for (final quiz in contents.quizzes) {
        quiz.validate();
      }
      if (!ids.containsAll(_referenced(document._contents))) {
        throw LibraryDocumentException.damaged;
      }
      return document;
    } on LibraryDocumentException {
      rethrow;
    } on Object {
      throw LibraryDocumentException.damaged;
    }
  }

  static final _sha = RegExp(r'^[0-9a-f]{64}$');

  static Set<String> _referenced(Object? value) {
    final ids = <String>{};
    void walk(Object? value) {
      if (value is List) {
        value.forEach(walk);
      } else if (value is Map) {
        if (value case {'id': final String id, 'mimeType': String _}
            when _sha.hasMatch(id)) {
          ids.add(id);
        }
        value.values.forEach(walk);
      }
    }

    walk(value);
    return ids;
  }

  final LibraryDevice device;
  final DateTime createdAt;
  final JsonMap _contents;

  /// The media in the order of a [LibraryContainer].
  final List<LibraryMedium> media;

  /// The assets of an own document, to hand their bytes out.
  Map<String, MediaAsset> assets = const {};

  /// Size of all media together.
  int get mediaBytes => media.fold(0, (sum, medium) => sum + medium.bytes);

  /// What the document holds, to look at: media are references, and stand in
  /// with empty bytes where a quiz needs them. With [withMedia] it is read
  /// inside of `MediaAsset.sourceFrom` or `provideFrom`, which bring them.
  LibraryContents contents({bool withMedia = false}) {
    R read<R>(R Function() read) =>
        withMedia ? read() : MediaAsset.provideFrom((_) => _placeholder, read);
    final quizzes = read(() => _contents.readList('quizzes', Quiz.fromJson));
    if ({for (final quiz in quizzes) quiz.id}.length != quizzes.length) {
      throw LibraryDocumentException.damaged;
    }
    final memes = MemeLibrary.fromJson(_contents.readObject('memes'));
    for (final set in memes.sets.values) {
      if (!set.imageIds.every(memes.images.containsKey)) {
        throw LibraryDocumentException.damaged;
      }
    }
    return LibraryContents(
      quizzes: quizzes,
      memes: memes,
      pool: read(
        () => QuestionPool.decode(jsonEncode(_contents.readObject('pool'))),
      ),
      cleanup: _contents.readObjectOrNull('cleanup'),
    );
  }

  static final _placeholder = Uint8List(0);

  Uint8List encode() => utf8.encode(
    jsonEncode({
      'kind': libraryDocumentKind,
      'version': libraryDocumentVersion,
      'schemaVersion': Quiz.currentSchemaVersion,
      'device': device.toJson(),
      'createdAtMicros': createdAt.microsecondsSinceEpoch,
      'contents': _contents,
      'media': [
        for (final medium in media)
          {'id': medium.id, 'mimeType': medium.mimeType, 'bytes': medium.bytes},
      ],
    }),
  );
}

/// The exported file: a fixed head with the size and SHA-256 of the document,
/// the document, then every medium one after the other. No ZIP: a library may
/// be larger than 4 GB, and every medium is found without reading the rest.
abstract final class LibraryContainer {
  static final Uint8List _magic = ascii.encode('QUIZMO-LIBRARY\n');

  /// Size of the head in front of the document.
  static const headBytes = 15 + 4 + 32;

  /// The head and the document, everything in front of the media.
  static Uint8List start(LibraryDocument document) {
    final encoded = document.encode();
    final size = ByteData(4)..setUint32(0, encoded.length);
    return (BytesBuilder(copy: false)
          ..add(_magic)
          ..add(size.buffer.asUint8List())
          ..add(sha256.convert(encoded).bytes)
          ..add(encoded))
        .takeBytes();
  }

  /// Size of the document behind [head] (its first [headBytes] bytes).
  static int documentBytes(Uint8List head) {
    if (head.length < headBytes) throw LibraryDocumentException.damaged;
    for (var i = 0; i < _magic.length; i++) {
      if (head[i] != _magic[i]) {
        throw const LibraryDocumentException(
          'Das ist keine Quizmo-Bibliothek. Die Datei endet auf .quizmo-library.',
        );
      }
    }
    return ByteData.sublistView(head).getUint32(15);
  }

  /// The document of a container of [length] bytes with this [head], checked
  /// against its hash and the size of the file.
  static LibraryDocument open(Uint8List head, Uint8List encoded, int length) {
    final hash = sha256.convert(encoded).bytes;
    for (var i = 0; i < hash.length; i++) {
      if (head[19 + i] != hash[i]) throw LibraryDocumentException.damaged;
    }
    final document = LibraryDocument.decode(encoded);
    if (headBytes + encoded.length + document.mediaBytes != length) {
      throw LibraryDocumentException.damaged;
    }
    return document;
  }

  /// Where the media of [document] start in a container with a document of
  /// [documentBytes] bytes, by id.
  static Map<String, int> offsets(LibraryDocument document, int documentBytes) {
    var at = headBytes + documentBytes;
    return {
      for (final medium in document.media)
        medium.id: (at += medium.bytes) - medium.bytes,
    };
  }
}
