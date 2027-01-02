/// Keeping a meme set of this device in step with the same set on the own
/// server: what both had in common last time, and what has to happen now.
/// Pure Dart; `presentation/memes/meme_set_sync.dart` does it.
///
/// A difference alone does not say who changed something. The last common
/// state ([MemeSyncBase]) does: a template that was in it and is gone here
/// was removed here, one that was never in it is new.
///
/// * New and changed templates of the server come here, those removed there
///   leave the set here.
/// * New and changed templates of this device go to the server.
/// * A template removed here is a question for the person, because the answer
///   is for everybody ([MemeSyncPlan.removedHere]).
/// * Where both changed a template the server wins.
library;

import 'dart:convert';

import '../models/models.dart';
import '../net/meme_server_store.dart';
import 'quiz_repository.dart';

/// Tells whether name, text boxes and crop of a template are the same. Boxes
/// travel converted to the whole picture and back, so tiny differences do
/// not count.
String memeLayoutPrint(MemeImage image) => _prints[image] ??= jsonEncode([
  image.name,
  [for (final box in image.boxes) _rounded(box.toJson())],
  if (image.crop case final crop?) _rounded(crop.toJson()),
]);

final _prints = Expando<String>('memeLayoutPrint');

Object? _rounded(Object? json) => switch (json) {
  final double value => (value * 1000).round() / 1000,
  final Map<String, Object?> map => {
    for (final MapEntry(:key, :value) in map.entries) key: _rounded(value),
  },
  final List<Object?> list => [for (final value in list) _rounded(value)],
  _ => json,
};

/// The last common state of a set here and on the server.
final class MemeSyncBase {
  /// Creates the state; an empty one before the first time.
  const MemeSyncBase({
    this.hash = '',
    this.name = '',
    this.templates = const {},
  });

  /// Restores the state from [json].
  factory MemeSyncBase.fromJson(JsonMap json) => MemeSyncBase(
    hash: json.readString('hash'),
    name: json.readString('name'),
    templates: {
      for (final MapEntry(:key, :value) in json.readObject('templates').entries)
        key: value! as String,
    },
  );

  /// [MemeServerSetInfo.hash] of the server's set.
  final String hash;

  /// The name of the set.
  final String name;

  /// [memeLayoutPrint] of the server's template by id, for every template
  /// this device had.
  final Map<String, String> templates;

  /// Returns a copy.
  MemeSyncBase copyWith({
    String? hash,
    String? name,
    Map<String, String>? templates,
  }) => MemeSyncBase(
    hash: hash ?? this.hash,
    name: name ?? this.name,
    templates: templates ?? this.templates,
  );

  /// Serializes the state.
  JsonMap toJson() => {'hash': hash, 'name': name, 'templates': templates};
}

/// What brings a set here and on the server together.
final class MemeSyncPlan {
  const MemeSyncPlan._({
    required this.download,
    required this.adopt,
    required this.upload,
    required this.edited,
    required this.removedThere,
    required this.removedHere,
    required this.takesName,
    required this.givesName,
  });

  /// Compares the set [setId] of [library] with [server].
  factory MemeSyncPlan.of(
    MemeLibrary library,
    String setId,
    MemeServerSet server,
    MemeSyncBase base,
  ) {
    final set = library.sets[setId]!;
    final here = set.imageIds.toSet();
    final there = {for (final image in server.images) image.id};
    final download = <MemeImage>[];
    final adopt = <MemeImage>[];
    final edited = <MemeImage>[];
    final removedHere = <String>{};
    for (final image in server.images) {
      final before = base.templates[image.id];
      final own = library.images[image.id];
      if (!here.contains(image.id) || own == null) {
        // Without its picture the template is not here, whatever the set says.
        if (before != null && !here.contains(image.id)) {
          removedHere.add(image.id);
        } else {
          download.add(image);
        }
        continue;
      }
      final mine = memeLayoutPrint(own);
      final theirs = memeLayoutPrint(image);
      if (mine == theirs) continue;
      final changedHere = before == null
          // The first time the server is right, unless nobody has set the
          // text boxes there yet.
          ? own.isTagged && !image.isTagged
          : before == theirs;
      (changedHere ? edited : adopt).add(changedHere ? own : image);
    }
    final gone = [
      for (final id in set.imageIds)
        if (!there.contains(id)) id,
    ];
    final renamedHere = base.name.isNotEmpty && base.name == server.name;
    return MemeSyncPlan._(
      download: download,
      adopt: adopt,
      edited: edited,
      removedHere: removedHere,
      removedThere: {
        for (final id in gone)
          if (base.templates.containsKey(id)) id,
      },
      upload: [
        for (final id in gone)
          if (!base.templates.containsKey(id)) ?library.images[id],
      ],
      takesName: set.name != server.name && !renamedHere,
      givesName: set.name != server.name && renamedHere,
    );
  }

  /// Templates of the server this device lacks (without bytes).
  final List<MemeImage> download;

  /// Templates whose name, boxes and crop come from the server.
  final List<MemeImage> adopt;

  /// Templates only this device has.
  final List<MemeImage> upload;

  /// Templates of this device whose name, boxes or crop go to the server.
  final List<MemeImage> edited;

  /// Templates that were removed on the server.
  final Set<String> removedThere;

  /// Templates that were removed here and are still on the server.
  final Set<String> removedHere;

  /// Whether the name of the set comes from the server or goes there.
  final bool takesName, givesName;

  /// Whether the server lacks something.
  bool get pushes => upload.isNotEmpty || edited.isNotEmpty || givesName;

  /// [library] with everything of [server] that needs no picture, and the
  /// new common state.
  (MemeLibrary, MemeSyncBase) apply(
    MemeLibrary library,
    String setId,
    MemeServerSet server,
    String hash,
    MemeSyncBase base,
  ) {
    var next = library;
    if (adopt.isNotEmpty) {
      next = next.withImages([
        for (final image in adopt)
          if (next.images[image.id] case final own?)
            own.copyWith(name: image.name).withLayout(image.boxes, image.crop),
      ]);
    }
    next = next.removeFromSet(setId, removedThere);
    if (takesName) next = next.renameSet(setId, server.name);
    next = withServerVersion(next, setId, server);
    final here = next.sets[setId]?.imageIds.toSet() ?? const <String>{};
    return (
      next,
      MemeSyncBase(
        hash: hash,
        name: server.name,
        templates: {
          for (final image in server.images)
            if (here.contains(image.id) || base.templates.containsKey(image.id))
              image.id: memeLayoutPrint(image),
        },
      ),
    );
  }

  /// Gives the set [setId] the version and the order of [server] once it
  /// holds exactly the same templates.
  static MemeLibrary withServerVersion(
    MemeLibrary library,
    String setId,
    MemeServerSet server,
  ) {
    final set = library.sets[setId];
    if (set == null) return library;
    final ids = [for (final image in server.images) image.id];
    if (set.imageIds.length != ids.length ||
        !set.imageIds.toSet().containsAll(ids)) {
      return library;
    }
    final next = set.copyWith(versionId: server.versionId, imageIds: ids);
    return next == set ? library : library.withSet(next);
  }
}

/// Whether the set [setId] of [library] is as it was in [base].
bool memeSetUnchanged(MemeLibrary library, String setId, MemeSyncBase base) {
  final set = library.sets[setId];
  return set != null &&
      set.name == base.name &&
      set.imageIds.length == base.templates.length &&
      set.imageIds.every(
        (id) => switch (library.images[id]) {
          final image? => base.templates[id] == memeLayoutPrint(image),
          null => false,
        },
      );
}

/// Remembers on this device which sets are kept in step, by set id.
final class MemeSyncRepository {
  /// Keeps them in [_store].
  const MemeSyncRepository(this._store);

  final QuizLibraryStore _store;

  /// The sets that are kept in step; none when nothing readable is stored.
  Future<Map<String, MemeSyncBase>> load() async {
    try {
      final contents = await _store.read();
      if (contents == null || contents.isEmpty) return {};
      final json = jsonDecode(contents) as JsonMap;
      return {
        for (final MapEntry(:key, :value) in json.readObject('sets').entries)
          key: MemeSyncBase.fromJson(value! as JsonMap),
      };
    } on Object {
      return {};
    }
  }

  /// Replaces them by [sets].
  Future<void> save(Map<String, MemeSyncBase> sets) => _store.write(
    jsonEncode({
      'version': 1,
      'sets': {
        for (final MapEntry(:key, :value) in sets.entries) key: value.toJson(),
      },
    }),
  );
}
