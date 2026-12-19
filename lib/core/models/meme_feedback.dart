/// What players said about meme templates, kept in the device's meme
/// library across every party (#116, #140): verdicts (good/bad) and the text
/// box suggestions (boxes removed, added or moved). Anonymous: no player
/// names, only counts and dates. The host reviews it in one place and
/// applies a suggestion, removes a template or discards the feedback.
library;

import 'dart:math' as math;

import 'package:equatable/equatable.dart';

import 'json.dart';
import 'meme.dart';
import 'meme_game.dart';

/// What was counted about a template. Counts are kept per device (see
/// [MemeTemplateFeedback.others]), so libraries that are synchronised again
/// and again (#223) never count anything twice.
typedef MemeCounts = ({int good, int bad, int reviews, int rerolled, int used});

const MemeCounts _zero = (good: 0, bad: 0, reviews: 0, rerolled: 0, used: 0);

MemeCounts _most(MemeCounts a, MemeCounts b) => (
  good: math.max(a.good, b.good),
  bad: math.max(a.bad, b.bad),
  reviews: math.max(a.reviews, b.reviews),
  rerolled: math.max(a.rerolled, b.rerolled),
  used: math.max(a.used, b.used),
);

JsonMap _countsToJson(MemeCounts counts) => {
  if (counts.good > 0) 'good': counts.good,
  if (counts.bad > 0) 'bad': counts.bad,
  if (counts.reviews > 0) 'reviews': counts.reviews,
  if (counts.rerolled > 0) 'rerolled': counts.rerolled,
  if (counts.used > 0) 'used': counts.used,
};

int _count(JsonMap json, String key) {
  final value = json.readIntOrNull(key) ?? 0;
  if (value < 0) throw JsonContractException('"$key" darf nicht negativ sein.');
  return value;
}

MemeCounts _countsFromJson(JsonMap json) => (
  good: _count(json, 'good'),
  bad: _count(json, 'bad'),
  reviews: _count(json, 'reviews'),
  rerolled: _count(json, 'rerolled'),
  used: _count(json, 'used'),
);

/// One proposed set of boxes for a template; equal proposals add up.
final class MemeBoxProposal extends Equatable {
  /// A proposal made [count] times on this device and, as far as known from a
  /// sync, on [others].
  const MemeBoxProposal({
    required this.boxes,
    required int count,
    required this.lastAt,
    this.crop,
    this.others = const {},
  }) : own = count;

  factory MemeBoxProposal.fromJson(JsonMap json) => MemeBoxProposal(
    boxes: json.readList('boxes', MemeTextBox.fromJson),
    count: _count(json, 'count'),
    lastAt: DateTime.fromMicrosecondsSinceEpoch(
      json.readInt('lastAtMicros'),
      isUtc: true,
    ),
    crop: switch (json.readObjectOrNull('crop')) {
      final JsonMap value => MemeCrop.fromJson(value),
      null => null,
    },
    others: {
      for (final entry in (json.readObjectOrNull('others') ?? const {}).entries)
        entry.key: entry.value! as int,
    },
  );

  final List<MemeTextBox> boxes;

  /// The part of the picture the [boxes] stand on (#214); `null`: all of it.
  final MemeCrop? crop;

  /// How often it was proposed on this device.
  final int own;

  /// How often on other devices, by device id.
  final Map<String, int> others;

  /// How many players proposed exactly these boxes.
  int get count => others.values.fold(own, (sum, count) => sum + count);
  final DateTime lastAt;

  bool _same(List<MemeTextBox> boxes, MemeCrop? crop) =>
      this.crop == crop && _sameBoxes(this.boxes, boxes);

  MemeBoxProposal _with({int? own, Map<String, int>? others, DateTime? at}) =>
      MemeBoxProposal(
        boxes: boxes,
        count: own ?? this.own,
        lastAt: at ?? lastAt,
        crop: crop,
        others: others ?? this.others,
      );

  JsonMap toJson() => {
    'boxes': [for (final box in boxes) box.toJson()],
    'count': own,
    'lastAtMicros': lastAt.microsecondsSinceEpoch,
    'crop': ?crop?.toJson(),
    if (others.isNotEmpty) 'others': others,
  };

  @override
  List<Object?> get props => [boxes, own, lastAt, crop, others];
}

/// The feedback on one template.
final class MemeTemplateFeedback extends Equatable {
  /// The counts are the ones of this device.
  const MemeTemplateFeedback({
    int good = 0,
    int bad = 0,
    int reviews = 0,
    int rerolled = 0,
    int used = 0,
    this.others = const {},
    this.proposals = const [],
    this.lastAt,
    this.reviewedAt,
    this.reviewedBad = 0,
  }) : own = (
         good: good,
         bad: bad,
         reviews: reviews,
         rerolled: rerolled,
         used: used,
       );

  const MemeTemplateFeedback._(
    this.own, {
    this.others = const {},
    this.proposals = const [],
    this.lastAt,
    this.reviewedAt,
    this.reviewedBad = 0,
  });

  factory MemeTemplateFeedback.fromJson(JsonMap json) {
    final reviewed = json.readIntOrNull('reviewedAtMicros');
    final own = _countsFromJson(json);
    return MemeTemplateFeedback._(
      // Kept before reviews were counted (#219): that was one.
      reviewed != null && json['reviews'] == null && json['others'] == null
          ? (
              good: own.good,
              bad: own.bad,
              reviews: 1,
              rerolled: own.rerolled,
              used: own.used,
            )
          : own,
      others: {
        for (final entry
            in (json.readObjectOrNull('others') ?? const {}).entries)
          entry.key: _countsFromJson(entry.value! as JsonMap),
      },
      proposals: json['proposals'] == null
          ? const []
          : json.readList('proposals', MemeBoxProposal.fromJson),
      lastAt: switch (json.readIntOrNull('lastAtMicros')) {
        final micros? => DateTime.fromMicrosecondsSinceEpoch(
          micros,
          isUtc: true,
        ),
        null => null,
      },
      reviewedAt: reviewed == null
          ? null
          : DateTime.fromMicrosecondsSinceEpoch(reviewed, isUtc: true),
      reviewedBad: _count(json, 'reviewedBad'),
    );
  }

  /// What was counted on this device.
  final MemeCounts own;

  /// What other devices counted, by device id, as far as a sync brought it.
  final Map<String, MemeCounts> others;

  int _sum(int Function(MemeCounts counts) of) =>
      others.values.fold(of(own), (sum, counts) => sum + of(counts));

  /// Verdicts of players.
  int get good => _sum((counts) => counts.good);
  int get bad => _sum((counts) => counts.bad);

  /// How often a person looked at the template in the clean up and kept or
  /// edited it (#219).
  int get reviews => _sum((counts) => counts.reviews);

  /// How often a player drew another template instead (#220).
  int get rerolled => _sum((counts) => counts.rerolled);

  /// How many memes were handed in with it (#220).
  int get used => _sum((counts) => counts.used);

  /// Box proposals, the most frequent first.
  final List<MemeBoxProposal> proposals;
  final DateTime? lastAt;

  /// When the host kept the template while tidying up (#196), and how many
  /// bad verdicts it had then.
  final DateTime? reviewedAt;
  final int reviewedBad;

  /// Bad verdicts since the host kept the template.
  int get openBad => bad > reviewedBad ? bad - reviewedBad : 0;

  /// Whether somebody proposed boxes since the host kept the template.
  bool get hasNewProposals => switch (reviewedAt) {
    null => proposals.isNotEmpty,
    final at => proposals.any((proposal) => proposal.lastAt.isAfter(at)),
  };

  /// Whether a clean up should show the template: never kept before, or
  /// found bad or given new box proposals since.
  bool get needsReview => reviewedAt == null || openBad > 0 || hasNewProposals;

  /// Whether players said nothing (a review by the host does not count, nor
  /// does how often the template was played).
  bool get isEmpty => good == 0 && bad == 0 && proposals.isEmpty;

  /// Whether there is nothing at all to remember.
  bool get isBlank =>
      isEmpty && reviewedAt == null && own == _zero && others.isEmpty;

  /// Share of bad verdicts (0 without verdicts).
  double get badShare => good + bad == 0 ? 0 : bad / (good + bad);

  MemeTemplateFeedback _with({
    MemeCounts? own,
    Map<String, MemeCounts>? others,
    List<MemeBoxProposal>? proposals,
    DateTime? lastAt,
    DateTime? reviewedAt,
    int? reviewedBad,
  }) => MemeTemplateFeedback._(
    own ?? this.own,
    others: others ?? this.others,
    proposals: proposals ?? this.proposals,
    lastAt: lastAt ?? this.lastAt,
    reviewedAt: reviewedAt ?? this.reviewedAt,
    reviewedBad: reviewedBad ?? this.reviewedBad,
  );

  MemeTemplateFeedback withVerdicts(int good, int bad, DateTime at) => _with(
    own: (
      good: own.good + good,
      bad: own.bad + bad,
      reviews: own.reviews,
      rerolled: own.rerolled,
      used: own.used,
    ),
    lastAt: at,
  );

  /// How often a party drew another template instead, and how many memes were
  /// handed in with this one (#220).
  MemeTemplateFeedback withPlays({int rerolled = 0, int used = 0}) => _with(
    own: (
      good: own.good,
      bad: own.bad,
      reviews: own.reviews,
      rerolled: own.rerolled + rerolled,
      used: own.used + used,
    ),
  );

  /// One more look of a person in the clean up (#219).
  MemeTemplateFeedback withReview() => _with(
    own: (
      good: own.good,
      bad: own.bad,
      reviews: own.reviews + 1,
      rerolled: own.rerolled,
      used: own.used,
    ),
  );

  MemeTemplateFeedback withProposal(
    List<MemeTextBox> boxes,
    DateTime at, {
    MemeCrop? crop,
  }) {
    final next = [...proposals];
    final index = next.indexWhere((p) => p._same(boxes, crop));
    if (index >= 0) {
      next[index] = next[index]._with(own: next[index].own + 1, at: at);
    } else {
      next.add(MemeBoxProposal(boxes: boxes, count: 1, lastAt: at, crop: crop));
    }
    return _with(proposals: _sorted(next), lastAt: at);
  }

  static List<MemeBoxProposal> _sorted(List<MemeBoxProposal> proposals) {
    final place = {for (final (i, p) in proposals.indexed) p: i};
    return proposals..sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      return byCount != 0 ? byCount : place[a]!.compareTo(place[b]!);
    });
  }

  MemeTemplateFeedback withoutProposal(MemeBoxProposal proposal) => _with(
    proposals: [
      for (final p in proposals)
        if (p != proposal) p,
    ],
  );

  /// Without the proposal of exactly [boxes] on [crop], if there is one.
  MemeTemplateFeedback withoutBoxes(List<MemeTextBox> boxes, {MemeCrop? crop}) {
    final known = proposals.where((p) => p._same(boxes, crop));
    return known.isEmpty ? this : withoutProposal(known.first);
  }

  /// Kept by the host at [at]: the verdicts so far are dealt with.
  MemeTemplateFeedback reviewed(DateTime at) =>
      _with(reviewedAt: at, reviewedBad: bad);

  /// Without what players said; how often the template was played and looked
  /// at stays.
  MemeTemplateFeedback discarded() => MemeTemplateFeedback._(
    (
      good: 0,
      bad: 0,
      reviews: own.reviews,
      rerolled: own.rerolled,
      used: own.used,
    ),
    others: {
      for (final MapEntry(key: id, value: counts) in others.entries)
        id: (
          good: 0,
          bad: 0,
          reviews: counts.reviews,
          rerolled: counts.rerolled,
          used: counts.used,
        ),
    },
    reviewedAt: reviewedAt,
  );

  /// As the device called [device] sends it: its own counts under its id.
  MemeTemplateFeedback sentFrom(String device) => MemeTemplateFeedback._(
    _zero,
    others: {...others, if (own != _zero) device: own},
    proposals: [
      for (final p in proposals)
        p._with(own: 0, others: {...p.others, if (p.own > 0) device: p.own}),
    ],
    lastAt: lastAt,
    reviewedAt: reviewedAt,
    reviewedBad: reviewedBad,
  );

  /// As the device called [device] reads it: what the sender knew of it are
  /// its own counts again.
  MemeTemplateFeedback receivedOn(String device) => MemeTemplateFeedback._(
    others[device] ?? _zero,
    others: {...others}..remove(device),
    proposals: [
      for (final p in proposals)
        p._with(
          own: p.others[device] ?? 0,
          others: {...p.others}..remove(device),
        ),
    ],
    lastAt: lastAt,
    reviewedAt: reviewedAt,
    reviewedBad: reviewedBad,
  );

  /// The counts of both devices together (#223). Every device's counts only
  /// grow, so the larger one is the newer one: merging the same again, in
  /// either direction, changes nothing.
  MemeTemplateFeedback mergedWith(MemeTemplateFeedback other) {
    final merged = [...proposals];
    for (final p in other.proposals) {
      final index = merged.indexWhere((known) => known._same(p.boxes, p.crop));
      if (index < 0) {
        merged.add(p);
        continue;
      }
      final known = merged[index];
      merged[index] = known._with(
        own: math.max(known.own, p.own),
        others: {
          ...known.others,
          for (final MapEntry(key: id, value: count) in p.others.entries)
            id: math.max(known.others[id] ?? 0, count),
        },
        at: _later(known.lastAt, p.lastAt),
      );
    }
    final next = MemeTemplateFeedback._(
      _most(own, other.own),
      others: {
        ...others,
        for (final MapEntry(key: id, value: counts) in other.others.entries)
          id: _most(others[id] ?? _zero, counts),
      },
      proposals: _sorted(merged),
      lastAt: _later(lastAt, other.lastAt),
      reviewedAt: _later(reviewedAt, other.reviewedAt),
    );
    final reviewedBad = switch ((reviewedAt, other.reviewedAt)) {
      (null, _) => other.reviewedBad,
      (_, null) => this.reviewedBad,
      // Both were looked at: what is still open stays open.
      _ => math.max<int>(0, next.bad - math.max<int>(openBad, other.openBad)),
    };
    return next._with(reviewedBad: reviewedBad);
  }

  static DateTime? _later(DateTime? a, DateTime? b) => a == null
      ? b
      : b == null || a.isAfter(b)
      ? a
      : b;

  JsonMap toJson() => {
    ..._countsToJson(own),
    // Told apart from a library that did not count reviews yet.
    if (reviewedAt != null) 'reviews': own.reviews,
    if (others.isNotEmpty)
      'others': {
        for (final entry in others.entries)
          entry.key: _countsToJson(entry.value),
      },
    if (proposals.isNotEmpty)
      'proposals': [for (final p in proposals) p.toJson()],
    if (lastAt != null) 'lastAtMicros': lastAt!.microsecondsSinceEpoch,
    if (reviewedAt != null)
      'reviewedAtMicros': reviewedAt!.microsecondsSinceEpoch,
    if (reviewedBad > 0) 'reviewedBad': reviewedBad,
  };

  @override
  List<Object?> get props => [
    own,
    others,
    proposals,
    lastAt,
    reviewedAt,
    reviewedBad,
  ];
}

bool _sameBoxes(List<MemeTextBox> a, List<MemeTextBox> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The verdicts and box suggestions of the party [meme], and how often its
/// templates were drawn away and used (#220), as feedback per template, to be added to the library ([MemeLibrary.withFeedback]).
Map<String, MemeTemplateFeedback> memeFeedbackOf(MemeState meme, DateTime at) {
  final result = <String, MemeTemplateFeedback>{};
  for (final MapEntry(key: id, value: verdicts)
      in meme.templateVerdicts.entries) {
    final good = verdicts.values.where((v) => v == MemeTemplateVerdict.good);
    final bad = verdicts.values.where((v) => v == MemeTemplateVerdict.bad);
    if (good.isEmpty && bad.isEmpty) continue;
    result[id] = (result[id] ?? const MemeTemplateFeedback()).withVerdicts(
      good.length,
      bad.length,
      at,
    );
  }
  for (final suggestion in meme.boxSuggestions) {
    result[suggestion.imageId] =
        (result[suggestion.imageId] ?? const MemeTemplateFeedback())
            .withProposal(suggestion.boxes, at, crop: suggestion.crop);
  }
  for (final id in {...meme.rerolledCounts.keys, ...meme.handedInCounts.keys}) {
    result[id] = (result[id] ?? const MemeTemplateFeedback()).withPlays(
      rerolled: meme.rerolledCounts[id] ?? 0,
      used: meme.handedInCounts[id] ?? 0,
    );
  }
  return result;
}
