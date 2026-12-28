/// Tidying up the meme library (#196): one template after the other, what
/// needs a look first (#221), each kept, edited or deleted. Nothing changes the
/// library before [applyMemeCleanup]. Pure Dart.
library;

import 'dart:math' as math;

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

/// Why a template comes up in the clean up, the strongest first (#221).
enum MemeCleanupReason {
  /// Players proposed boxes nobody looked at yet.
  newProposal,

  /// More bad than good verdicts, some of them new.
  mostlyBad,

  /// Players often drew another template instead.
  oftenRerolled,

  /// New bad verdicts, but more good ones.
  someBad,

  /// Nobody looked at it so far.
  neverReviewed,

  /// Looked at before (only when every template is shown again).
  again,
}

/// The weights of the order of the clean up, all in one place (#221).
abstract final class MemeCleanupWeights {
  /// New box proposals bring a template to the front, whatever else is known.
  static const newProposal = 100000;

  /// Mostly bad verdicts come next, the more new ones the earlier.
  static const mostlyBad = 50000;
  static const perOpenBad = 100;
  static const maxOpenBad = 99;

  /// What people looked at or rated goes back strongly.
  static const perReview = -300;
  static const maxReviews = 20;
  static const perVerdict = -100;
  static const maxVerdicts = 20;

  /// Mostly good verdicts as well.
  static const mostlyGood = -1500;

  /// Often used goes back a little, often drawn away comes forward a little.
  static const perUse = -10;
  static const maxUses = 40;
  static const perReroll = 10;
  static const maxRerolls = 40;

  /// From this many on "often drawn away" is a reason of its own.
  static const oftenRerolled = 3;
}

/// Whether [feedback] counts as mostly bad with verdicts still open.
bool _mostlyBad(MemeTemplateFeedback feedback, {required bool all}) =>
    (all ? feedback.bad : feedback.openBad) > 0 && feedback.badShare > 0.5;

bool _proposed(MemeTemplateFeedback feedback, {required bool all}) =>
    all ? feedback.proposals.isNotEmpty : feedback.hasNewProposals;

/// How early a template with [feedback] comes up; larger is earlier. [all]
/// counts verdicts and proposals that were dealt with before as new.
int memeCleanupPriority(MemeTemplateFeedback feedback, {bool all = false}) {
  var priority = 0;
  if (_proposed(feedback, all: all)) {
    priority += MemeCleanupWeights.newProposal;
  }
  if (_mostlyBad(feedback, all: all)) {
    final open = all ? feedback.bad : feedback.openBad;
    priority +=
        MemeCleanupWeights.mostlyBad +
        MemeCleanupWeights.perOpenBad *
            math.min<int>(open, MemeCleanupWeights.maxOpenBad) +
        (feedback.badShare * 99).round();
  } else {
    priority +=
        MemeCleanupWeights.perVerdict *
        math.min<int>(
          feedback.good + feedback.bad,
          MemeCleanupWeights.maxVerdicts,
        );
    if (feedback.good > feedback.bad) priority += MemeCleanupWeights.mostlyGood;
  }
  return priority +
      MemeCleanupWeights.perReview *
          math.min<int>(feedback.reviews, MemeCleanupWeights.maxReviews) +
      MemeCleanupWeights.perUse *
          math.min<int>(feedback.used, MemeCleanupWeights.maxUses) +
      MemeCleanupWeights.perReroll *
          math.min<int>(feedback.rerolled, MemeCleanupWeights.maxRerolls);
}

/// The strongest reason to look at a template with [feedback].
MemeCleanupReason memeCleanupReason(MemeTemplateFeedback feedback) =>
    feedback.hasNewProposals
    ? MemeCleanupReason.newProposal
    : _mostlyBad(feedback, all: false)
    ? MemeCleanupReason.mostlyBad
    : feedback.rerolled >= MemeCleanupWeights.oftenRerolled &&
          feedback.rerolled > feedback.used
    ? MemeCleanupReason.oftenRerolled
    : feedback.openBad > 0
    ? MemeCleanupReason.someBad
    : feedback.reviews == 0
    ? MemeCleanupReason.neverReviewed
    : MemeCleanupReason.again;

/// The templates of every set of [library] to look at, by
/// [memeCleanupPriority]; equal ones keep the order of the sets. Templates
/// kept in an earlier clean up are left out until somebody finds them bad or
/// proposes boxes again; [all] brings them back.
List<String> memeCleanupQueue(MemeLibrary library, {bool all = false}) {
  final priorities = <String, int>{};
  for (final set in library.sortedSets) {
    for (final id in set.imageIds) {
      if (priorities.containsKey(id) || !library.images.containsKey(id)) {
        continue;
      }
      final feedback = library.feedback[id] ?? const MemeTemplateFeedback();
      if (all || feedback.needsReview) {
        priorities[id] = memeCleanupPriority(feedback, all: all);
      }
    }
  }
  final ids = priorities.keys.toList();
  final place = {for (final (index, id) in ids.indexed) id: index};
  return ids..sort((a, b) {
    final byPriority = priorities[b]!.compareTo(priorities[a]!);
    // sort() is not stable.
    return byPriority != 0 ? byPriority : place[a]!.compareTo(place[b]!);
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
  // Keeping and editing are a look of a person, once each (#219); putting off
  // is none.
  for (final id in {...cleanup.kept, ...cleanup.changed}) {
    if (!next.images.containsKey(id)) continue;
    final feedback = (next.feedback[id] ?? const MemeTemplateFeedback())
        .withReview();
    next = next.withTemplateFeedback(
      id,
      cleanup.kept.contains(id) ? feedback.reviewed(now) : feedback,
    );
  }
  return cleanup.removed.isEmpty ? next : next.deleteTemplates(cleanup.removed);
}
