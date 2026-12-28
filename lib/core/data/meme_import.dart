/// Importing meme sets into the library (#116): what an archive changes, and
/// applying the user's decisions. Pure Dart; nothing is stored here.
///
/// * Pictures whose id (SHA-256) is already in the library are never stored
///   again; new ids are added.
/// * A set with a known id is either aligned (default: afterwards it holds
///   exactly the pictures and version of the file, surplus local pictures
///   leave it), merged (local pictures stay, new ones join, a new version),
///   copied (new id) or skipped.
/// * Pictures in the library whose text boxes or crop differ from the file
///   keep either the local or the imported ones, never a mix.
library;

import 'dart:math' as math;

import '../models/models.dart';
import 'meme_archive.dart';

/// What happens with a set of the archive whose id is already known.
enum MemeSetImportMode {
  /// The set becomes exactly the one of the file (same pictures, version).
  align,

  /// Local pictures stay, new ones are added, the set gets a new version.
  merge,

  /// The set is imported as a new set with a new id.
  copy,

  /// The set is not imported.
  skip,
}

/// Which text boxes a picture keeps when file and library differ.
enum MemeBoxChoice { local, imported }

/// A picture of the archive that is in the library with other boxes.
final class MemeBoxConflict {
  /// Creates the conflict.
  const MemeBoxConflict({required this.local, required this.imported});

  final MemeImage local;
  final MemeImage imported;

  /// The id of the picture.
  String get imageId => local.id;
}

/// What importing one set of an archive would change.
final class MemeSetImportPlan {
  /// Creates the plan.
  const MemeSetImportPlan({
    required this.incoming,
    required this.existing,
    required this.newImageIds,
    required this.surplusImageIds,
    required this.boxConflicts,
  });

  /// The set as it is in the file.
  final IncomingMemeSet incoming;

  /// The set with the same id in the library, if any.
  final MemeSet? existing;

  /// Pictures of the file that the local set lacks.
  final List<String> newImageIds;

  /// Pictures of the local set that the file lacks.
  final List<String> surplusImageIds;

  /// Pictures that are known with other text boxes.
  final List<MemeBoxConflict> boxConflicts;

  /// Whether the set is new to the library.
  bool get isNew => existing == null;

  /// Whether importing changes nothing.
  bool get unchanged =>
      existing != null &&
      existing!.versionId == incoming.set.versionId &&
      existing!.name == incoming.set.name &&
      newImageIds.isEmpty &&
      surplusImageIds.isEmpty &&
      boxConflicts.isEmpty;
}

/// The plan of importing [archive] into [library].
List<MemeSetImportPlan> planMemeImport(
  MemeLibrary library,
  MemeArchive archive,
) => [
  for (final incoming in archive.sets)
    _plan(library, incoming, library.sets[incoming.set.id]),
];

MemeSetImportPlan _plan(
  MemeLibrary library,
  IncomingMemeSet incoming,
  MemeSet? existing,
) {
  final local = existing?.imageIds.toSet() ?? const <String>{};
  final file = incoming.set.imageIds.toSet();
  return MemeSetImportPlan(
    incoming: incoming,
    existing: existing,
    newImageIds: [
      for (final id in incoming.set.imageIds)
        if (!local.contains(id)) id,
    ],
    surplusImageIds: [
      for (final id in existing?.imageIds ?? const <String>[])
        if (!file.contains(id)) id,
    ],
    boxConflicts: [
      for (final image in incoming.images)
        if (library.images[image.id] case final known?
            when (known.boxes != image.boxes || known.crop != image.crop) &&
                (image.isTagged || image.crop != null))
          MemeBoxConflict(local: known, imported: image),
    ],
  );
}

/// The decision for one set.
final class MemeSetDecision {
  /// Creates the decision.
  const MemeSetDecision({
    this.mode = MemeSetImportMode.align,
    this.excludedImageIds = const {},
  });

  /// What happens with a known set (new sets are always added unless
  /// [MemeSetImportMode.skip]).
  final MemeSetImportMode mode;

  /// Pictures not to import (merge: similar pictures the user did not
  /// select in the duplicate check).
  final Set<String> excludedImageIds;
}

/// The library after importing [plans] with the user's [decisions] (by set
/// id, default: align) and [boxChoices] (by picture id, default: local).
MemeLibrary applyMemeImport(
  MemeLibrary library,
  List<MemeSetImportPlan> plans, {
  Map<String, MemeSetDecision> decisions = const {},
  Map<String, MemeBoxChoice> boxChoices = const {},
  math.Random? random,
}) {
  var result = library;
  for (final plan in plans) {
    final decision = decisions[plan.incoming.set.id] ?? const MemeSetDecision();
    if (decision.mode == MemeSetImportMode.skip) continue;
    final excluded = decision.excludedImageIds;
    final images = [
      for (final image in plan.incoming.images)
        if (!excluded.contains(image.id)) image,
    ];
    // In one step: a set may hold thousands of pictures.
    final changed = <MemeImage>[];
    for (final image in images) {
      final known = result.images[image.id];
      if (known == null) {
        changed.add(image);
      } else {
        var kept = known.withPosterOf(image);
        if (boxChoices[image.id] == MemeBoxChoice.imported) {
          kept = kept.withLayout(image.boxes, image.crop);
        }
        if (kept != known) changed.add(kept);
      }
    }
    if (changed.isNotEmpty) result = result.withImages(changed);
    final incoming = plan.incoming.set;
    final ids = [for (final image in images) image.id];
    final existing = result.sets[incoming.id];
    if (existing == null) {
      result = result.withSet(
        ids.length == incoming.imageIds.length
            ? incoming
            : incoming.copyWith(versionId: newMemeUuid(random), imageIds: ids),
      );
      continue;
    }
    switch (decision.mode) {
      case MemeSetImportMode.align:
        result = result.withSet(
          ids.length == incoming.imageIds.length
              ? incoming
              : incoming.copyWith(
                  versionId: newMemeUuid(random),
                  imageIds: ids,
                ),
        );
      case MemeSetImportMode.merge:
        final merged = [
          ...existing.imageIds,
          for (final id in ids)
            if (!existing.imageIds.contains(id)) id,
        ];
        if (merged.length != existing.imageIds.length) {
          result = result.withSet(
            existing.copyWith(versionId: newMemeUuid(random), imageIds: merged),
          );
        }
      case MemeSetImportMode.copy:
        result = result.withSet(
          MemeSet(
            id: newMemeUuid(random),
            versionId: newMemeUuid(random),
            name: '${incoming.name} (Kopie)',
            imageIds: ids,
          ),
        );
      case MemeSetImportMode.skip:
        break;
    }
  }
  return result;
}

/// [quiz] (a Meme-Party) pointing at the current version of every set the
/// library holds; the quiz itself when nothing changes. Local quizzes follow
/// local set changes (adding, removing, merging pictures).
Quiz withCurrentSetVersions(Quiz quiz, MemeLibrary library) {
  if (quiz.format case final MemeFormat format) {
    final sets = [
      for (final ref in format.sets) library.sets[ref.id]?.ref ?? ref,
    ];
    if (sets.indexed.every((e) => e.$2 == format.sets[e.$1])) return quiz;
    return quiz.copyWith(format: format.copyWith(sets: sets));
  }
  return quiz;
}

/// [quiz] (a Meme-Party) playing [merged] in place of the sets [oldIds] that
/// were merged into it (#198), once and where the first of them stood; the
/// quiz itself when it uses none of them.
Quiz withMergedSets(Quiz quiz, Set<String> oldIds, MemeSetRef merged) {
  if (quiz.format case final MemeFormat format) {
    final first = format.sets.indexWhere((ref) => oldIds.contains(ref.id));
    if (first < 0) return quiz;
    // Own shares (#164): the merged set takes the sum of its parts. Above
    // the maximum all shares shrink alike.
    final weights = format.weights;
    final sum = oldIds.fold(0, (sum, id) => sum + (weights[id] ?? 0));
    final scale = sum > MemeFormat.maxWeight ? MemeFormat.maxWeight / sum : 1;
    return quiz.copyWith(
      format: format.copyWith(
        weights: weights.isEmpty
            ? null
            : {
                for (final MapEntry(key: id, value: weight) in weights.entries)
                  if (!oldIds.contains(id))
                    id: weight == 0 ? 0 : (weight * scale).ceil(),
                merged.id: (sum * scale).round(),
              },
        sets: [
          for (final (index, ref) in format.sets.indexed)
            if (index == first) merged else if (!oldIds.contains(ref.id)) ref,
        ],
      ),
    );
  }
  return quiz;
}
