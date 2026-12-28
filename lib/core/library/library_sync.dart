/// Bringing the library of one device onto another (#222, #223, #224): what is
/// new, what differs, and the library afterwards. Pure rules, shared by the
/// sync in the LAN and the import of a file.
///
/// * One way: what only the receiver has stays, deletions never travel.
/// * [LibrarySyncMode.overwrite]: where both differ, the sender counts.
/// * [LibrarySyncMode.merge]: every [SyncDifference] needs an answer before
///   anything changes; what is equal or on one device only needs none.
/// * Counts are kept per device and never added up twice.
library;

import 'dart:convert';

import '../data/meme_import.dart' show withCurrentSetVersions;
import '../models/models.dart';
import 'library_document.dart';

/// What happens with things both devices have.
enum LibrarySyncMode { overwrite, merge }

/// Whose version counts.
enum SyncSide { receiver, sender }

/// Something both devices have in different versions.
sealed class SyncDifference {
  const SyncDifference();

  /// Identifies the difference among the choices.
  String get key;
}

/// A quiz that is not the same on both devices.
final class QuizDifference extends SyncDifference {
  const QuizDifference(this.local, this.incoming);
  final Quiz local;
  final Quiz incoming;

  @override
  String get key => 'quiz:${local.id}';
}

/// A meme set with another name.
final class MemeSetDifference extends SyncDifference {
  const MemeSetDifference(this.local, this.incoming);
  final MemeSet local;
  final MemeSet incoming;

  @override
  String get key => 'set:${local.id}';
}

/// A meme template with other text boxes, another crop or name.
final class TemplateDifference extends SyncDifference {
  const TemplateDifference(this.local, this.incoming);
  final MemeImage local;
  final MemeImage incoming;

  @override
  String get key => 'meme:${local.id}';
}

/// A question of the pool that was changed there, or has another difficulty.
final class PoolDifference extends SyncDifference {
  const PoolDifference(this.local, this.incoming);
  final PoolEntry local;
  final PoolEntry incoming;

  @override
  String get key => 'pool:${local.id}';
}

/// Different decisions about a template in the running clean ups (#223).
final class CleanupDifference extends SyncDifference {
  const CleanupDifference(this.template, this.local, this.incoming);
  final MemeImage template;
  final CleanupDecision local;
  final CleanupDecision incoming;

  @override
  String get key => 'cleanup:${template.id}';
}

/// What a running clean up says about one template.
final class CleanupDecision {
  const CleanupDecision({this.choice, this.edit});

  /// Name of the `MemeCleanupChoice`, `null` when only the boxes changed.
  final String? choice;

  /// The changed boxes as stored.
  final JsonMap? edit;

  /// Put off is no decision.
  bool get isOpen => (choice == null || choice == 'later') && edit == null;

  /// [image] with the changed boxes.
  MemeImage on(MemeImage image) {
    if (edit case final edit?) {
      final (boxes, crop) = MemeImage.layoutFromJson(edit);
      return image.withLayout(boxes, crop);
    }
    return image;
  }

  String get _key => jsonEncode([choice == 'later' ? null : choice, edit]);
}

/// How many things are new, the same on both devices, or different.
typedef SyncCounts = ({int added, int same, int different});

/// What a sync would do.
final class LibrarySyncPlan {
  const LibrarySyncPlan({
    required this.quizzes,
    required this.sets,
    required this.templates,
    required this.questions,
    required this.differences,
    required this.replacesCleanup,
  });

  final SyncCounts quizzes;
  final SyncCounts sets;
  final SyncCounts templates;
  final SyncCounts questions;

  /// What a merge asks about.
  final List<SyncDifference> differences;

  /// Whether overwriting replaces a running clean up of the receiver.
  final bool replacesCleanup;

  /// Differences without an answer in [choices].
  Iterable<SyncDifference> open(Map<String, SyncSide> choices) =>
      differences.where((difference) => !choices.containsKey(difference.key));
}

/// The library after a sync, and which quizzes have to be saved.
final class LibrarySyncResult {
  const LibrarySyncResult({
    required this.quizzes,
    required this.replaced,
    required this.memes,
    required this.pool,
    required this.cleanup,
  });

  /// New and changed quizzes; every other one stays as it is.
  final List<Quiz> quizzes;

  /// The receiver's versions that are replaced: they go into the history.
  final List<Quiz> replaced;
  final MemeLibrary memes;
  final QuestionPool pool;
  final JsonMap? cleanup;
}

/// The content of [quiz] without what differs between devices anyway: when it
/// was made or saved, and the versions of its meme sets.
String _quizContent(Quiz quiz) {
  final json = MediaAsset.collectInto((_) {}, quiz.toJson)
    ..remove('createdAtMicros')
    ..remove('updatedAtMicros');
  if (quiz.format case MemeFormat(:final sets)) {
    json['format'] = {
      ...json['format']! as JsonMap,
      'sets': [for (final ref in sets) ref.id],
    };
  }
  return jsonEncode(json);
}

bool _hasLayout(MemeImage image) => image.isTagged || image.crop != null;

bool _sameLayout(MemeImage a, MemeImage b) {
  if (a.crop != b.crop || a.boxes.length != b.boxes.length) return false;
  for (var i = 0; i < a.boxes.length; i++) {
    if (a.boxes[i] != b.boxes[i]) return false;
  }
  return true;
}

/// Text boxes only one device has are no difference: they are taken.
bool _templatesDiffer(MemeImage local, MemeImage incoming) =>
    (_hasLayout(local) &&
        _hasLayout(incoming) &&
        !_sameLayout(local, incoming)) ||
    (local.name != incoming.name &&
        local.name.isNotEmpty &&
        incoming.name.isNotEmpty);

/// Finds the pool entry of the receiver an incoming one belongs to: the same
/// entry, the same quiz question, or the same content.
final class _PoolMatcher {
  _PoolMatcher(QuestionPool pool)
    : _byId = {for (final entry in pool.entries) entry.id: entry},
      _byOrigin = {for (final entry in pool.entries) ?entry.origin: entry},
      _bySignature = {
        for (final entry in pool.entries)
          QuestionPool.contentSignature(entry.question): entry,
      };

  final Map<String, PoolEntry> _byId;
  final Map<String, PoolEntry> _byOrigin;
  final Map<String, PoolEntry> _bySignature;

  PoolEntry? find(PoolEntry incoming) =>
      _byId[incoming.id] ??
      _byOrigin[incoming.origin] ??
      _bySignature[QuestionPool.contentSignature(incoming.question)];
}

/// A question taken from a quiz follows that quiz; only one that was changed
/// in the pool, or lives there only, can differ.
bool _questionsDiffer(PoolEntry local, PoolEntry incoming) =>
    (local.difficulty != null &&
        incoming.difficulty != null &&
        local.difficulty != incoming.difficulty) ||
    ((local.editedInPool || incoming.editedInPool || local.origin == null) &&
        QuestionPool.contentSignature(local.question) !=
            QuestionPool.contentSignature(incoming.question));

Map<String, CleanupDecision> _decisions(JsonMap? cleanup) {
  if (cleanup == null) return const {};
  final choices = {
    for (final entry in cleanup.readList('decided', (entry) => entry))
      entry.readString('id'): entry.readString('choice'),
  };
  final edits = {
    for (final entry in cleanup.readList('edits', (entry) => entry))
      entry.readString('id'): {...entry}..remove('id'),
  };
  return {
    for (final id in {...choices.keys, ...edits.keys})
      id: CleanupDecision(choice: choices[id], edit: edits[id]),
  };
}

/// Compares the library of this device ([local]) with the one of the sender
/// ([incoming]).
LibrarySyncPlan planLibrarySync(
  LibraryContents local,
  LibraryContents incoming,
) {
  final differences = <SyncDifference>[];
  SyncCounts count<T>(
    Iterable<T> items,
    (bool known, bool same) Function(T item) check,
  ) {
    var (added, same, different) = (0, 0, 0);
    for (final item in items) {
      switch (check(item)) {
        case (false, _):
          added++;
        case (true, true):
          same++;
        case (true, false):
          different++;
      }
    }
    return (added: added, same: same, different: different);
  }

  final quizzes = {for (final quiz in local.quizzes) quiz.id: quiz};
  final quizCounts = count(incoming.quizzes, (quiz) {
    final known = quizzes[quiz.id];
    if (known == null) return (false, false);
    final same = _quizContent(known) == _quizContent(quiz);
    if (!same) differences.add(QuizDifference(known, quiz));
    return (true, same);
  });

  final setCounts = count(incoming.memes.sets.values, (set) {
    final known = local.memes.sets[set.id];
    if (known == null) return (false, false);
    if (known.name != set.name) differences.add(MemeSetDifference(known, set));
    return (
      true,
      known.name == set.name && set.imageIds.every(known.imageIds.contains),
    );
  });
  // A template in the library that is in no set any more is as good as new.
  final templateCounts = count(incoming.memes.images.values, (image) {
    final known = local.memes.images[image.id];
    if (known == null) return (false, false);
    final differ = _templatesDiffer(known, image);
    if (differ) differences.add(TemplateDifference(known, image));
    return (true, !differ);
  });

  final matcher = _PoolMatcher(local.pool);
  final matched = <String>{};
  final questionCounts = count(incoming.pool.entries, (entry) {
    final known = matcher.find(entry);
    if (known == null) return (false, false);
    final differ = _questionsDiffer(known, entry);
    if (differ && matched.add(known.id)) {
      differences.add(PoolDifference(known, entry));
    }
    return (true, !differ);
  });

  final own = _decisions(local.cleanup);
  for (final MapEntry(key: id, value: theirs) in _decisions(
    incoming.cleanup,
  ).entries) {
    final mine = own[id];
    final template = local.memes.images[id] ?? incoming.memes.images[id];
    if (mine == null || template == null || mine.isOpen || theirs.isOpen) {
      continue;
    }
    if (mine._key != theirs._key) {
      differences.add(CleanupDifference(template, mine, theirs));
    }
  }

  return LibrarySyncPlan(
    quizzes: quizCounts,
    sets: setCounts,
    templates: templateCounts,
    questions: questionCounts,
    differences: differences,
    replacesCleanup:
        local.cleanup != null &&
        incoming.cleanup != null &&
        jsonEncode(local.cleanup) != jsonEncode(incoming.cleanup),
  );
}

/// The library of the device [self] after taking [incoming] over.
///
/// A merge needs a choice for every difference of [plan] and throws a
/// [StateError] without one: nothing is ever decided silently.
LibrarySyncResult applyLibrarySync(
  LibraryContents local,
  LibraryContents incoming,
  LibrarySyncPlan plan, {
  required LibrarySyncMode mode,
  required String self,
  required DateTime now,
  required String Function() createId,
  Map<String, SyncSide> choices = const {},
}) {
  final overwrite = mode == LibrarySyncMode.overwrite;
  if (!overwrite && plan.open(choices).isNotEmpty) {
    throw StateError('Not every difference is decided.');
  }
  final differing = {for (final d in plan.differences) d.key};

  /// Whether the sender's version of something both have counts.
  bool sender(String key) =>
      overwrite || (differing.contains(key) && choices[key] == SyncSide.sender);

  final memes = _memes(
    local.memes,
    incoming.memes,
    sender: sender,
    overwrite: overwrite,
    self: self,
  );

  final known = {for (final quiz in local.quizzes) quiz.id: quiz};
  final changed = <String, Quiz>{};
  final replaced = <Quiz>[];
  for (final quiz in incoming.quizzes) {
    final key = 'quiz:${quiz.id}';
    final mine = known[quiz.id];
    if (mine == null) {
      changed[quiz.id] = quiz;
    } else if (differing.contains(key) && sender(key)) {
      changed[quiz.id] = quiz;
      replaced.add(mine);
    }
  }
  // Every Meme-Party plays the sets as they are here now.
  for (final quiz in [...local.quizzes, ...incoming.quizzes]) {
    final current = changed[quiz.id] ?? known[quiz.id] ?? quiz;
    final follows = withCurrentSetVersions(current, memes);
    if (!identical(follows, current)) changed[quiz.id] = follows;
  }

  return LibrarySyncResult(
    quizzes: changed.values.toList(),
    replaced: replaced,
    memes: memes,
    pool:
        _pool(
              local.pool,
              incoming.pool,
              sender: sender,
              self: self,
              createId: createId,
            )
            .syncFrom(
              [
                for (final quiz in local.quizzes) changed[quiz.id] ?? quiz,
                for (final quiz in changed.values)
                  if (!known.containsKey(quiz.id)) quiz,
              ],
              createId: createId,
              now: now,
            )
            .pool,
    cleanup: _cleanup(
      local.cleanup,
      incoming.cleanup,
      sender: sender,
      overwrite: overwrite,
    ),
  );
}

MemeLibrary _memes(
  MemeLibrary local,
  MemeLibrary incoming, {
  required bool Function(String key) sender,
  required bool overwrite,
  required String self,
}) {
  final images = {...local.images};
  final feedback = {...local.feedback};
  for (final image in incoming.images.values) {
    final known = images[image.id];
    if (known == null) {
      images[image.id] = image;
    } else {
      var next = known.withPosterOf(image);
      final takes = sender('meme:${image.id}');
      if (_hasLayout(image) && (takes || !_hasLayout(known))) {
        next = next.withLayout(image.boxes, image.crop);
      }
      if (image.name.isNotEmpty && (takes || known.name.isEmpty)) {
        next = next.copyWith(name: image.name);
      }
      images[image.id] = next;
    }
    // Counts are never asked about (#223).
    final theirs = incoming.feedback[image.id]?.receivedOn(self);
    final mine = feedback[image.id];
    final value = overwrite || mine == null
        ? theirs
        : theirs == null
        ? mine
        : mine.mergedWith(theirs);
    if (value == null || value.isBlank) {
      feedback.remove(image.id);
    } else {
      feedback[image.id] = value;
    }
  }
  final sets = {...local.sets};
  for (final set in incoming.sets.values) {
    final known = sets[set.id];
    if (known == null) {
      sets[set.id] = set;
      continue;
    }
    // The pictures of both: nothing leaves a set by a sync.
    final (first, second) = overwrite ? (set, known) : (known, set);
    final ids = {...first.imageIds, ...second.imageIds}.toList();
    sets[set.id] = known.copyWith(
      name: sender('set:${set.id}') ? set.name : known.name,
      imageIds: ids,
      // The version names the pictures: equal pictures, equal version.
      versionId: ids.length == set.imageIds.length
          ? set.versionId
          : ids.length == known.imageIds.length
          ? known.versionId
          : newMemeUuid(),
    );
  }
  return MemeLibrary(
    images: images,
    sets: sets,
    trashedSets: [
      for (final set in local.trashedSets)
        if (!incoming.sets.containsKey(set.id)) set,
    ],
    feedback: feedback,
  );
}

QuestionPool _pool(
  QuestionPool local,
  QuestionPool incoming, {
  required bool Function(String key) sender,
  required String self,
  required String Function() createId,
}) {
  final matcher = _PoolMatcher(local);
  final entries = {for (final entry in local.entries) entry.id: entry};
  final added = <String, PoolEntry>{};
  for (final raw in incoming.entries) {
    final theirs = raw.receivedOn(self);
    final found = matcher.find(theirs);
    if (found == null) {
      var id = theirs.id;
      while (entries.containsKey(id) || added.containsKey(id)) {
        id = createId();
      }
      added[id] = theirs.copyWith(
        question: questionWithId(theirs.question, id),
      );
      continue;
    }
    final mine = entries[found.id]!;
    final takes = sender('pool:${mine.id}');
    final tags = [
      ...mine.tags,
      for (final tag in theirs.tags)
        if (!mine.tags.any((own) => own.toLowerCase() == tag.toLowerCase()))
          tag,
    ];
    entries[mine.id] = mine
        .copyWith(
          question: takes ? questionWithId(theirs.question, mine.id) : null,
          editedInPool: takes ? theirs.editedInPool : null,
          tags: tags,
          difficulty: takes
              ? theirs.difficulty ?? mine.difficulty
              : mine.difficulty ?? theirs.difficulty,
          source: mine.source ?? theirs.source,
          origin: mine.origin ?? theirs.origin,
        )
        // Statistics always come together, whichever question counts.
        .withCountsOf(theirs);
  }
  return QuestionPool([...entries.values, ...added.values]);
}

JsonMap? _cleanup(
  JsonMap? local,
  JsonMap? incoming, {
  required bool Function(String key) sender,
  required bool overwrite,
}) {
  if (incoming == null) return local;
  if (local == null || overwrite) return incoming;
  final decisions = {..._decisions(local)};
  for (final MapEntry(key: id, value: theirs) in _decisions(incoming).entries) {
    final mine = decisions[id];
    if (mine == null ||
        mine.isOpen ||
        (!theirs.isOpen && mine._key != theirs._key && sender('cleanup:$id'))) {
      decisions[id] = theirs;
    }
  }
  return {
    ...local,
    'decided': [
      for (final MapEntry(key: id, value: decision) in decisions.entries)
        if (decision.choice case final choice?) {'id': id, 'choice': choice},
    ],
    'edits': [
      for (final MapEntry(key: id, value: decision) in decisions.entries)
        if (decision.edit case final edit?) {'id': id, ...edit},
    ],
  };
}
