/// What this device may open of the encrypted media on the server (#228):
/// the grants the host sent over the encrypted connection.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../crypto/media_vault.dart';
import '../data/background.dart';
import 'relay_access.dart';
import 'session_uri.dart';

/// Collects the grants of one session; kept across reconnects.
final class BlockGrants {
  final _grants = <String, BlockGrant>{};
  final _waiting = <String, Completer<BlockGrant>>{};

  /// Takes the grants of a message.
  void add(Iterable<BlockGrant> grants) {
    for (final grant in grants) {
      _grants[grant.assetId] = grant;
      _waiting.remove(grant.assetId)?.complete(grant);
    }
  }

  /// The grant for [assetId], once the host sent it; `null` after [timeout].
  Future<BlockGrant?> of(String assetId, {required Duration timeout}) {
    if (_grants[assetId] case final grant?) return Future.value(grant);
    final waiting = _waiting[assetId] ??= Completer();
    return waiting.future
        .then<BlockGrant?>((grant) => grant)
        .timeout(timeout, onTimeout: () => null);
  }

  /// Forgets everything (the device left the room).
  void clear() {
    _grants.clear();
    _waiting.clear();
  }
}

Future<Uint8List> _open(BlockGrant grant, Uint8List block) =>
    runInBackground(() => grant.open(block));

/// The address of [grant]'s block for a device in the room [room].
Uri blockUri(Uri room, BlockGrant grant) {
  final session = sessionUri(room);
  return Uri(
    scheme: session.scheme,
    host: session.host,
    port: session.hasPort ? session.port : null,
    path: '${session.path}/blocks/${grant.blockId}',
  );
}

/// Loads and opens the block of [grant]. Throws when the server does not
/// have it or delivers something else.
Future<Uint8List> loadBlock(
  http.Client client,
  Uri room,
  BlockGrant grant,
) async {
  final response = await client.get(
    blockUri(room, grant),
    headers: RelaySignIns.headersFor(room),
  );
  if (response.statusCode != 200) {
    throw http.ClientException('HTTP ${response.statusCode}');
  }
  return _open(grant, response.bodyBytes);
}
