/// One shared editing session of a quiz (#93), owned by the app of the
/// quiz's owner (local first). Pure Dart: the LAN server, the internet relay
/// and the owner's editor all use it.
///
/// * A question being edited is locked for the others ("Anna bearbeitet
///   gerade …"); changes to a question locked by somebody else are refused.
/// * Settings changes carry the state they started from; a concurrent change
///   is refused and shown, never silently overwritten.
/// * Every change has an id: a client resends unconfirmed changes after a
///   reconnect, the session applies each only once. A disconnected client
///   keeps its locks for [lockGrace].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/models.dart';
import 'collab_ops.dart';

/// The owner's own client id.
const String collabOwnerId = 'owner';

final class CollabParticipant {
  const CollabParticipant({
    required this.id,
    required this.name,
    required this.connected,
  });
  final String id;
  final String name;
  final bool connected;

  JsonMap toJson() => {'id': id, 'name': name, 'connected': connected};

  factory CollabParticipant.fromJson(JsonMap json) => CollabParticipant(
    id: json.readString('id'),
    name: json.readString('name'),
    connected: json.readBool('connected', orElse: true),
  );
}

/// [value] (quiz JSON) without media bytes.
Object? stripMediaData(Object? value) => switch (value) {
  final List<Object?> list => [for (final item in list) stripMediaData(item)],
  final Map<String, Object?> map => {
    for (final entry in map.entries)
      if (!(entry.key == 'data' &&
          map['id'] is String &&
          map['mimeType'] is String))
        entry.key: stripMediaData(entry.value),
  },
  _ => value,
};

/// [value] (quiz JSON) with the bytes of every media asset [lookup] knows.
Object? hydrateMedia(Object? value, MediaAsset? Function(String id) lookup) =>
    switch (value) {
      final List<Object?> list => [
        for (final item in list) hydrateMedia(item, lookup),
      ],
      final Map<String, Object?> map
          when map['id'] is String &&
              map['mimeType'] is String &&
              map['data'] == null =>
        {...map, 'data': ?lookup(map['id']! as String)?.data},
      final Map<String, Object?> map => {
        for (final entry in map.entries)
          entry.key: hydrateMedia(entry.value, lookup),
      },
      _ => value,
    };

/// Every media asset with bytes in [quiz].
Map<String, MediaAsset> mediaAssetsOf(Quiz quiz) {
  final found = <String, MediaAsset>{};
  void walk(Object? value) {
    if (value is List) {
      value.forEach(walk);
    } else if (value is Map<String, Object?>) {
      if (value case {
        'id': final String id,
        'mimeType': final String mime,
        'data': final String data,
      }) {
        found[id] = MediaAsset(id: id, mimeType: mime, data: data);
      }
      value.values.forEach(walk);
    }
  }

  walk(quiz.toJson());
  return found;
}

final class CollabSession {
  CollabSession(Quiz quiz, {required this.ownerName, DateTime Function()? now})
    : _quiz = quiz,
      _now = now ?? DateTime.now {
    _clients[collabOwnerId] = (name: ownerName, connected: true, since: null);
  }

  final String ownerName;
  final DateTime Function() _now;
  Quiz _quiz;
  int _revision = 0;
  final Map<String, ({String name, bool connected, DateTime? since})> _clients =
      {};
  final Map<String, String> _locks = {};
  final List<String> _applied = [];
  final Map<String, MediaAsset> _uploads = {};
  final _changes = StreamController<({Quiz quiz, String byClient})>.broadcast(
    sync: true,
  );
  final _states = StreamController<void>.broadcast(sync: true);

  static const lockGrace = Duration(minutes: 2);

  Quiz get quiz => _quiz;
  int get revision => _revision;

  /// Questions being edited: question id → client id.
  Map<String, String> get locks => Map.unmodifiable(_locks);

  List<CollabParticipant> get participants => [
    for (final entry in _clients.entries)
      CollabParticipant(
        id: entry.key,
        name: entry.value.name,
        connected: entry.value.connected,
      ),
  ];

  String nameOf(String clientId) => _clients[clientId]?.name ?? clientId;

  /// The quiz after every accepted change, with who made it.
  Stream<({Quiz quiz, String byClient})> get changes => _changes.stream;

  /// Fires when quiz, locks or participants change.
  Stream<void> get states => _states.stream;

  void join(String clientId, String name) {
    _clients[clientId] = (name: name, connected: true, since: null);
    _states.add(null);
  }

  /// The client is gone for now; its locks wait [lockGrace] for it.
  void leave(String clientId) {
    final client = _clients[clientId];
    if (client == null) return;
    _clients[clientId] = (name: client.name, connected: false, since: _now());
    _states.add(null);
  }

  /// Releases the locks of clients that stayed away too long.
  void expireLocks() {
    final now = _now();
    final gone = {
      for (final entry in _clients.entries)
        if (!entry.value.connected &&
            entry.value.since != null &&
            now.difference(entry.value.since!) >= lockGrace)
          entry.key,
    };
    final before = _locks.length;
    _locks.removeWhere((_, holder) => gone.contains(holder));
    _clients.removeWhere((id, _) => gone.contains(id));
    if (_locks.length != before || gone.isNotEmpty) _states.add(null);
  }

  /// Locks [questionId] for [clientId]; returns the name of somebody else
  /// who edits it, or `null` when the lock is granted.
  String? lock(String clientId, String questionId) {
    final holder = _locks[questionId];
    if (holder != null && holder != clientId) return nameOf(holder);
    _locks[questionId] = clientId;
    _states.add(null);
    return null;
  }

  void unlock(String clientId, String questionId) {
    if (_locks[questionId] == clientId) {
      _locks.remove(questionId);
      _states.add(null);
    }
  }

  /// Stores a picture or file a collaborator uploads before using it.
  MediaAsset? storeUpload(Uint8List bytes, String mimeType) {
    if (bytes.isEmpty || bytes.length > 64 * 1024 * 1024) return null;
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
    return _uploads[asset.id] = asset;
  }

  /// The bytes of media asset [id], from the quiz or an upload.
  MediaAsset? asset(String id) => _uploads[id] ?? mediaAssetsOf(_quiz)[id];

  /// Applies [op] of [clientId] (once per [opId]); returns why it was
  /// refused, or `null`.
  String? apply(String clientId, String opId, CollabOp op) {
    if (_applied.contains(opId)) return null;
    final question = op.questionId;
    if (question != null) {
      final holder = _locks[question];
      if (holder != null && holder != clientId) {
        return '${nameOf(holder)} bearbeitet diese Frage gerade.';
      }
    }
    // Media of the change come without bytes; they are known or uploaded.
    final known = mediaAssetsOf(_quiz)..addAll(_uploads);
    final hydrated = switch (op) {
      ReplaceQuestionOp(:final question) => ReplaceQuestionOp(
        _hydrateQuestion(question, known),
      ),
      InsertQuestionOp(:final index, :final question) => InsertQuestionOp(
        index,
        _hydrateQuestion(question, known),
      ),
      ReplaceSettingsOp(:final settings, :final baseHash) => ReplaceSettingsOp(
        settings: hydrateMedia(settings, (id) => known[id])! as JsonMap,
        baseHash: baseHash,
      ),
      RemoveQuestionOp() || ReorderQuestionsOp() => op,
    };
    final result = applyOp(_quiz, hydrated);
    if (result.quiz == null) return result.refusal;
    _quiz = result.quiz!;
    _revision++;
    _applied.add(opId);
    if (_applied.length > 500) _applied.removeAt(0);
    if (op is RemoveQuestionOp) _locks.remove(op.id);
    _changes.add((quiz: _quiz, byClient: clientId));
    _states.add(null);
    return null;
  }

  Question _hydrateQuestion(Question question, Map<String, MediaAsset> known) =>
      Question.fromJson(
        hydrateMedia(question.toJson(), (id) => known[id])! as JsonMap,
      );

  /// The owner's own editor changed the draft: applied directly, but locks
  /// of others still hold (the owner's editor asks for a lock first).
  void ownerChanged(Quiz draft) {
    if (identical(draft, _quiz) || draft == _quiz) return;
    _quiz = draft;
    _revision++;
    _states.add(null);
  }

  Future<void> close() async {
    await _changes.close();
    await _states.close();
  }
}
