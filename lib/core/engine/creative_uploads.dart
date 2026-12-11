/// Pictures of creative tasks (#101) on the host: kept in memory for the
/// round on stage only, never in the server log, the report or the recovery.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/models.dart';

final class CreativeUploads {
  /// Pictures a player may upload per round (a later one replaces).
  static const perPlayer = 3;

  final Map<String, ({MediaAsset asset, String playerId, int round})> _byId =
      {};

  /// Stores [bytes] of [playerId] for the round started at [round] and
  /// returns its asset, or `null` when it is refused (size, type, count).
  MediaAsset? store(
    String playerId,
    int round,
    Uint8List bytes,
    String mimeType,
  ) {
    if (bytes.isEmpty || bytes.length > CreativeQuestion.maxUploadBytes) {
      return null;
    }
    if (mimeType != 'image/jpeg' && mimeType != 'image/png') return null;
    final mine = _byId.entries
        .where((e) => e.value.playerId == playerId && e.value.round == round)
        .toList();
    if (mine.length >= perPlayer) _byId.remove(mine.first.key);
    final asset = MediaAsset(
      id: sha256.convert(bytes).toString(),
      mimeType: mimeType,
      data: base64Encode(bytes),
    );
    try {
      asset.validate();
    } on Object {
      return null;
    }
    _byId[asset.id] = (asset: asset, playerId: playerId, round: round);
    return asset;
  }

  /// The picture [id] with its bytes.
  MediaAsset? operator [](String id) => _byId[id]?.asset;

  /// Whether [answer] only references a picture its author uploaded in the
  /// round started at [round].
  bool allows(AnswerSubmission answer, int? round) {
    if (answer is! CreativeAnswer) return true;
    final id = answer.assetId;
    if (id == null) return true;
    final upload = _byId[id];
    return upload != null &&
        upload.playerId == answer.playerId &&
        upload.round == round;
  }

  /// Forgets the pictures of every other round.
  void keepRound(int? round) =>
      _byId.removeWhere((_, upload) => upload.round != round);
}
