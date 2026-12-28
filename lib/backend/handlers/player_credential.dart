/// Which joined player sends a request beside the socket (#209, #211): the
/// meme routes serve only players of this party. The player proves itself
/// with its id and resume token in [playerCredentialHeader]
/// (`<playerId>:<token>`), checked against the hash the host keeps.
library;

import 'package:shelf/shelf.dart';

import '../../core/data/session_recovery.dart' show hashResumeToken;
import '../../core/engine/quiz_engine_bloc.dart';

/// The header that carries `<playerId>:<resume token>`. Never logged, never in
/// an address (a header stays out of server logs and browser histories).
const playerCredentialHeader = 'x-quizmo-player';

/// The header that carries the read credential of a watching TV (#192), under
/// the same rules.
const tvCredentialHeader = 'x-quizmo-tv';

/// The header value for [playerId] and [resumeToken].
String playerCredential(String playerId, String resumeToken) =>
    '$playerId:$resumeToken';

/// The id of the joined player who sent [request], or `null`.
String? joinedPlayerOf(Request request, QuizEngineBloc engine) {
  final value = request.headers[playerCredentialHeader];
  if (value == null || value.length > 512) return null;
  final split = value.indexOf(':');
  if (split <= 0) return null;
  final playerId = value.substring(0, split);
  final token = value.substring(split + 1);
  final hash = engine.resumeTokenHashes[playerId];
  if (hash == null || token.isEmpty || hashResumeToken(token) != hash) {
    return null;
  }
  return engine.state.game.players.containsKey(playerId) ? playerId : null;
}
