import 'package:equatable/equatable.dart';

import 'json.dart';

/// What happened to the roster (#78, #79).
enum RosterChangeKind {
  teamRenamed,
  playerRenamed,
  teamCreated,
  teamRemoved,
  teamsMerged,

  /// The host drew the teams at random (#166); `after` is their number.
  teamsDrawn,
  teamRecolored;

  static RosterChangeKind fromName(String name) => values.firstWhere(
    (kind) => kind.name == name,
    orElse: () => throw JsonContractException('Unknown roster change "$name".'),
  );
}

/// One entry of the roster log: a renamed, created, removed or merged team
/// or a renamed player. Host-only while the game runs; the final protocol
/// lists it so that renames stay traceable while reports use final names.
final class RosterChange extends Equatable {
  const RosterChange({
    required this.kind,
    required this.atHostMicros,
    required this.subjectId,
    this.before,
    this.after,
    this.targetId,
    this.byHost = false,
  });

  factory RosterChange.fromJson(JsonMap json) => RosterChange(
    kind: RosterChangeKind.fromName(json.readString('kind')),
    atHostMicros: json.readInt('atHostMicros'),
    subjectId: json.readString('subjectId'),
    before: json.readStringOrNull('before'),
    after: json.readStringOrNull('after'),
    targetId: json.readStringOrNull('targetId'),
    byHost: json.readBool('byHost', orElse: false),
  );

  final RosterChangeKind kind;
  final int atHostMicros;

  /// The team or player that changed (the team merged away for a merge).
  final String subjectId;

  /// Name (or colour) before the change; for a merge the name of the team
  /// that was merged away.
  final String? before;

  /// Name (or colour) after the change; for a merge the name of the team
  /// that took the members.
  final String? after;

  /// The team that received the members of a merge or removal.
  final String? targetId;

  /// Whether the host made the change (otherwise a player renamed the team).
  final bool byHost;

  /// Whether [teamId] renamed itself through a player.
  bool isPlayerRenameOf(String teamId) =>
      kind == RosterChangeKind.teamRenamed && !byHost && subjectId == teamId;

  JsonMap toJson() => {
    'kind': kind.name,
    'atHostMicros': atHostMicros,
    'subjectId': subjectId,
    if (before != null) 'before': before,
    if (after != null) 'after': after,
    if (targetId != null) 'targetId': targetId,
    if (byHost) 'byHost': true,
  };

  @override
  List<Object?> get props => [
    kind,
    atHostMicros,
    subjectId,
    before,
    after,
    targetId,
    byHost,
  ];
}
