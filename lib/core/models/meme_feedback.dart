/// What players said about meme templates, kept in the device's meme
/// library across every party (#116, #140): verdicts (good/bad) and the text
/// box suggestions (boxes removed, added or moved). Anonymous: no player
/// names, only counts and dates. The host reviews it in one place and
/// applies a suggestion, removes a template or discards the feedback.
library;

import 'package:equatable/equatable.dart';

import 'json.dart';
import 'meme.dart';
import 'meme_game.dart';

/// One proposed set of boxes for a template; equal proposals add up.
final class MemeBoxProposal extends Equatable {
  const MemeBoxProposal({
    required this.boxes,
    required this.count,
    required this.lastAt,
    this.crop,
  });

  factory MemeBoxProposal.fromJson(JsonMap json) => MemeBoxProposal(
    boxes: json.readList('boxes', MemeTextBox.fromJson),
    count: json.readInt('count'),
    lastAt: DateTime.fromMicrosecondsSinceEpoch(
      json.readInt('lastAtMicros'),
      isUtc: true,
    ),
    crop: switch (json.readObjectOrNull('crop')) {
      final JsonMap value => MemeCrop.fromJson(value),
      null => null,
    },
  );

  final List<MemeTextBox> boxes;

  /// The part of the picture the [boxes] stand on (#214); `null`: all of it.
  final MemeCrop? crop;

  /// How many players proposed exactly these boxes.
  final int count;
  final DateTime lastAt;

  JsonMap toJson() => {
    'boxes': [for (final box in boxes) box.toJson()],
    'count': count,
    'lastAtMicros': lastAt.microsecondsSinceEpoch,
    'crop': ?crop?.toJson(),
  };

  @override
  List<Object?> get props => [boxes, count, lastAt, crop];
}

/// The feedback on one template.
final class MemeTemplateFeedback extends Equatable {
  const MemeTemplateFeedback({
    this.good = 0,
    this.bad = 0,
    this.proposals = const [],
    this.lastAt,
    this.reviewedAt,
    this.reviewedBad = 0,
  });

  factory MemeTemplateFeedback.fromJson(JsonMap json) => MemeTemplateFeedback(
    good: json.readIntOrNull('good') ?? 0,
    bad: json.readIntOrNull('bad') ?? 0,
    proposals: json['proposals'] == null
        ? const []
        : json.readList('proposals', MemeBoxProposal.fromJson),
    lastAt: switch (json.readIntOrNull('lastAtMicros')) {
      final micros? => DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true),
      null => null,
    },
    reviewedAt: switch (json.readIntOrNull('reviewedAtMicros')) {
      final micros? => DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true),
      null => null,
    },
    reviewedBad: json.readIntOrNull('reviewedBad') ?? 0,
  );

  final int good;
  final int bad;

  /// Box proposals, the most frequent first.
  final List<MemeBoxProposal> proposals;
  final DateTime? lastAt;

  /// When the host kept the template while tidying up (#196), and how many
  /// bad verdicts it had then.
  final DateTime? reviewedAt;
  final int reviewedBad;

  /// Bad verdicts since the host kept the template.
  int get openBad => bad > reviewedBad ? bad - reviewedBad : 0;

  /// Whether a clean up should show the template: never kept before, or
  /// found bad or given new box proposals since.
  bool get needsReview {
    final at = reviewedAt;
    return at == null ||
        openBad > 0 ||
        proposals.any((proposal) => proposal.lastAt.isAfter(at));
  }

  /// Whether players said nothing (a review by the host does not count).
  bool get isEmpty => good == 0 && bad == 0 && proposals.isEmpty;

  /// Share of bad verdicts (0 without verdicts).
  double get badShare => good + bad == 0 ? 0 : bad / (good + bad);

  MemeTemplateFeedback withVerdicts(int good, int bad, DateTime at) =>
      MemeTemplateFeedback(
        good: this.good + good,
        bad: this.bad + bad,
        proposals: proposals,
        lastAt: at,
        reviewedAt: reviewedAt,
        reviewedBad: reviewedBad,
      );

  MemeTemplateFeedback withProposal(
    List<MemeTextBox> boxes,
    DateTime at, {
    MemeCrop? crop,
  }) {
    final next = [...proposals];
    final index = next.indexWhere(
      (p) => p.crop == crop && _sameBoxes(p.boxes, boxes),
    );
    if (index >= 0) {
      final known = next[index];
      next[index] = MemeBoxProposal(
        boxes: known.boxes,
        count: known.count + 1,
        lastAt: at,
        crop: crop,
      );
    } else {
      next.add(MemeBoxProposal(boxes: boxes, count: 1, lastAt: at, crop: crop));
    }
    next.sort((a, b) => b.count.compareTo(a.count));
    return MemeTemplateFeedback(
      good: good,
      bad: bad,
      proposals: next,
      lastAt: at,
      reviewedAt: reviewedAt,
      reviewedBad: reviewedBad,
    );
  }

  MemeTemplateFeedback withoutProposal(MemeBoxProposal proposal) =>
      MemeTemplateFeedback(
        good: good,
        bad: bad,
        proposals: [
          for (final p in proposals)
            if (p != proposal) p,
        ],
        lastAt: lastAt,
        reviewedAt: reviewedAt,
        reviewedBad: reviewedBad,
      );

  /// Without the proposal of exactly [boxes] on [crop], if there is one.
  MemeTemplateFeedback withoutBoxes(List<MemeTextBox> boxes, {MemeCrop? crop}) {
    final known = proposals.where(
      (p) => p.crop == crop && _sameBoxes(p.boxes, boxes),
    );
    return known.isEmpty ? this : withoutProposal(known.first);
  }

  /// Kept by the host at [at]: the verdicts so far are dealt with.
  MemeTemplateFeedback reviewed(DateTime at) => MemeTemplateFeedback(
    good: good,
    bad: bad,
    proposals: proposals,
    lastAt: lastAt,
    reviewedAt: at,
    reviewedBad: bad,
  );

  JsonMap toJson() => {
    if (good > 0) 'good': good,
    if (bad > 0) 'bad': bad,
    if (proposals.isNotEmpty)
      'proposals': [for (final p in proposals) p.toJson()],
    if (lastAt != null) 'lastAtMicros': lastAt!.microsecondsSinceEpoch,
    if (reviewedAt != null)
      'reviewedAtMicros': reviewedAt!.microsecondsSinceEpoch,
    if (reviewedBad > 0) 'reviewedBad': reviewedBad,
  };

  @override
  List<Object?> get props => [
    good,
    bad,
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

/// The verdicts and box suggestions of the party [meme] as feedback per
/// template, to be added to the library ([MemeLibrary.withFeedback]).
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
  return result;
}
