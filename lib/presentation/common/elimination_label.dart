import '../../core/models/models.dart';

/// "Eliminated at question N" for a poker or knock-out participant that is
/// out, else `null`.
String? eliminationLabel(
  String Function(String key, [List<Object?> args]) tr,
  GameState game,
  String id,
) => eliminatedAtLabel(tr, game.eliminatedAt(id));

/// "3 Leben" for a knock-out participant still in the game, else `null`.
String? livesLabel(
  String Function(String key, [List<Object?> args]) tr,
  GameState game,
  String id,
) => switch (game.knockout) {
  final knockout? when !knockout.isOut(id) => tr('{0} ♥ Leben', [
    knockout.livesOf(id),
  ]),
  _ => null,
};

/// The same for a stored moment ([ProtocolStanding.eliminatedAt]).
String? eliminatedAtLabel(
  String Function(String key, [List<Object?> args]) tr,
  int? question,
) => switch (question) {
  null => null,
  0 => tr('Ausgeschieden'),
  final number => tr('Ausgeschieden bei Frage {0}', [number]),
};
