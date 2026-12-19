/// Tidying up the meme library (#196): one template after the other, the
/// badly rated ones first, each kept, edited or deleted. Nothing changes the
/// library before [applyMemeCleanup]. Pure Dart.
library;

import '../models/json.dart';
import '../models/meme.dart';
import '../models/meme_feedback.dart';

/// What the host decided about a template.
enum MemeCleanupChoice {
  /// Stays (with the edited boxes, if any).
  keep,

  /// Leaves every set and the library.
  remove,

  /// Not decided: comes up again the next time.
  later,
}

/// The templates of every set of [library] to look at, in this order: bad
/// verdicts (most first, then the higher share), box proposals, templates
/// nobody rated, and the well rated ones. Templates kept in an earlier clean
/// up are left out until somebody finds them bad or proposes boxes again;
/// [all] brings them back.
List<String> memeCleanupQueue(MemeLibrary library, {bool all = false}) {
  MemeTemplateFeedback of(String id) =>
      library.feedback[id] ?? const MemeTemplateFeedback();
  int bad(MemeTemplateFeedback feedback) =>
      all ? feedback.bad : feedback.openBad;
  int group(MemeTemplateFeedback feedback) => bad(feedback) > 0
      ? 0
      : feedback.proposals.isNotEmpty
      ? 1
      : feedback.isEmpty
      ? 2
      : 3;
  final ids = {
    for (final set in library.sortedSets)
      for (final id in set.imageIds)
        if (library.images.containsKey(id) && (all || of(id).needsReview)) id,
  }.toList();
  final place = {for (final (index, id) in ids.indexed) id: index};
  return ids..sort((a, b) {
    final (fa, fb) = (of(a), of(b));
    final byGroup = group(fa).compareTo(group(fb));
    if (byGroup != 0) return byGroup;
    final byBad = bad(fb).compareTo(bad(fa));
    if (byBad != 0) return byBad;
    final byShare = fb.badShare.compareTo(fa.badShare);
    if (byShare != 0) return byShare;
    return place[a]!.compareTo(place[b]!); // sort() is not stable
  });
}

/// The decisions of one clean up, until they are applied.
final class MemeCleanup {
  /// Starts with the templates of [queue]; [all] as in [memeCleanupQueue].
  MemeCleanup(this.queue, {this.all = false});

  /// Goes on with the clean up stored as [json] (#200), at the same template;
  /// `null` when nothing was decided in it. Decisions on templates that left
  /// [library] are dropped, new templates join the ones still to come.
  static MemeCleanup? resume(MemeLibrary library, JsonMap json) {
    final all = json.readBool('all');
    final known = memeCleanupQueue(library, all: true).toSet();
    final decided = <String, MemeCleanupChoice>{};
    for (final entry in json.readList('decided', (entry) => entry)) {
      final id = entry.readString('id');
      final choice = MemeCleanupChoice.values
          .asNameMap()[entry.readString('choice')];
      if (choice != null && known.contains(id)) decided[id] = choice;
    }
    final edits = {
      for (final entry in json.readList('edits', (entry) => entry))
        if (known.contains(entry.readString('id')))
          entry.readString('id'): MemeImage.layoutFromJson(entry),
    };
    if (decided.isEmpty && edits.isEmpty) return null;
    final open = [
      for (final id in memeCleanupQueue(library, all: all))
        if (!decided.containsKey(id)) id,
    ];
    final current = json.readStringOrNull('current');
    final rest = open.remove(current) ? [current!, ...open] : open;
    return MemeCleanup([...decided.keys, ...rest], all: all)
      ..choices.addAll(decided)
      ..edits.addAll({for (final e in edits.entries) e.key: e.value.$1})
      ..crops.addAll({for (final e in edits.entries) e.key: ?e.value.$2})
      .._position = decided.length;
  }

  /// The decisions, the edited boxes and the place, without the templates
  /// still to come (the library knows them).
  JsonMap toJson() => {
    'version': 1,
    'all': all,
    'current': ?current,
    // In the order of the queue, for the undo.
    'decided': [
      for (final id in queue.take(_position))
        {'id': id, 'choice': choices[id]!.name},
    ],
    'edits': [
      for (final MapEntry(key: id, value: boxes) in edits.entries)
        {
          'id': id,
          'boxes': [for (final box in boxes) box.toJson()],
          'crop': ?_cropToJson(crops[id], boxes),
        },
    ],
  };

  /// Read by [MemeImage.layoutFromJson].
  static JsonMap? _cropToJson(MemeCrop? crop, List<MemeTextBox> boxes) =>
      crop == null
      ? null
      : {
          ...crop.toJson(),
          'boxes': [for (final box in boxes) box.toJson()],
        };

  /// Whether templates kept before are shown again.
  final bool all;

  /// Template ids in the order they are shown.
  final List<String> queue;

  /// Decisions so far.
  final Map<String, MemeCleanupChoice> choices = {};

  /// Edited boxes by template.
  final Map<String, List<MemeTextBox>> edits = {};

  /// Crops of edited templates (#214); an edited one without an entry shows
  /// the whole picture.
  final Map<String, MemeCrop> crops = {};

  int _position = 0;

  /// How many templates were decided (or put off).
  int get position => _position;

  /// The template on the card, `null` at the end.
  String? get current => _position < queue.length ? queue[_position] : null;

  /// The template behind it.
  String? get next =>
      _position + 1 < queue.length ? queue[_position + 1] : null;

  /// Whether there is a decision to take back.
  bool get canUndo => _position > 0;

  /// Templates to delete.
  Set<String> get removed => _with(MemeCleanupChoice.remove);

  /// Templates to keep.
  Set<String> get kept => _with(MemeCleanupChoice.keep);

  /// Templates with new boxes that are not deleted; an edit counts even when
  /// the template was put off.
  Set<String> get changed => {
    for (final id in edits.keys)
      if (choices[id] != MemeCleanupChoice.remove) id,
  };

  /// Whether applying would change anything.
  bool get hasChanges =>
      removed.isNotEmpty || kept.isNotEmpty || changed.isNotEmpty;

  Set<String> _with(MemeCleanupChoice choice) => {
    for (final entry in choices.entries)
      if (entry.value == choice) entry.key,
  };

  /// Decides about the template on the card and goes on.
  void decide(MemeCleanupChoice choice) {
    final id = current;
    if (id == null) return;
    choices[id] = choice;
    _position++;
  }

  /// Goes back to the template before; its edited boxes stay.
  void undo() {
    if (!canUndo) return;
    _position--;
    choices.remove(queue[_position]);
  }

  /// Keeps [id] after all (the summary).
  void rescue(String id) => choices[id] = MemeCleanupChoice.keep;

  /// New [boxes] for [id], standing on [crop] (`null`: the whole picture).
  void edit(String id, List<MemeTextBox> boxes, {MemeCrop? crop}) {
    edits[id] = boxes;
    if (crop == null || crop.isFull) {
      crops.remove(id);
    } else {
      crops[id] = crop;
    }
  }

  /// [image] with the changes of this clean up.
  MemeImage edited(MemeImage image) => switch (edits[image.id]) {
    final boxes? => image.withLayout(boxes, crops[image.id]),
    null => image,
  };
}

/// [library] after the decisions of [cleanup], in one step: every set gets at
/// most one new version. Deleted templates leave all sets and the library;
/// a picture of a set in the trash stays stored for that set. Kept templates
/// are marked as looked at ([now]).
MemeLibrary applyMemeCleanup(
  MemeLibrary library,
  MemeCleanup cleanup, {
  required DateTime now,
}) {
  var next = library;
  for (final id in cleanup.changed) {
    final image = next.images[id];
    final boxes = cleanup.edits[id]!;
    if (image == null) continue;
    next = next
        .withImage(cleanup.edited(image))
        .withTemplateFeedback(
          id,
          next.feedback[id]?.withoutBoxes(boxes, crop: cleanup.crops[id]),
        );
  }
  for (final id in cleanup.kept) {
    if (!next.images.containsKey(id)) continue;
    next = next.withTemplateFeedback(
      id,
      (next.feedback[id] ?? const MemeTemplateFeedback()).reviewed(now),
    );
  }
  return cleanup.removed.isEmpty ? next : next.deleteTemplates(cleanup.removed);
}
