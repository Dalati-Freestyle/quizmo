/// What a device remembers of self-paced runs (#113): its device key, its
/// participations and the runs it published (with the owner key).
library;

import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// A run this device published.
final class OwnedSelfPacedRun {
  const OwnedSelfPacedRun({
    required this.id,
    required this.title,
    required this.origin,
    required this.ownerKey,
    required this.deadline,
    required this.link,
  });

  static OwnedSelfPacedRun? fromJson(Object? json) => switch (json) {
    {
      'id': final String id,
      'title': final String title,
      'origin': final String origin,
      'ownerKey': final String ownerKey,
      'deadlineMicros': final int deadline,
      'link': final String link,
    } =>
      OwnedSelfPacedRun(
        id: id,
        title: title,
        origin: Uri.parse(origin),
        ownerKey: ownerKey,
        deadline: DateTime.fromMicrosecondsSinceEpoch(deadline, isUtc: true),
        link: Uri.parse(link),
      ),
    _ => null,
  };

  final String id;
  final String title;
  final Uri origin;
  final String ownerKey;
  final DateTime deadline;
  final Uri link;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'origin': '$origin',
    'ownerKey': ownerKey,
    'deadlineMicros': deadline.microsecondsSinceEpoch,
    'link': '$link',
  };
}

class SelfPacedStore {
  SelfPacedStore({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _preferences;

  static const _deviceKey = 'quizmo.selfpaced.device';
  static const _ownedKey = 'quizmo.selfpaced.owned';
  static const _serverKey = 'quizmo.selfpaced.server';
  static String _runKey(String id) => 'quizmo.selfpaced.run.$id';

  /// A random key per device: one participation per device and run.
  Future<String> deviceKey() async {
    final existing = await _preferences.getString(_deviceKey);
    if (existing != null && existing.length >= 16) return existing;
    final random = Random.secure();
    final key = [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    await _preferences.setString(_deviceKey, key);
    return key;
  }

  Future<({String participantId, String token})?> participation(
    String run,
  ) async {
    final value = await _preferences.getString(_runKey(run));
    final parts = value?.split('.');
    if (parts == null || parts.length != 2) return null;
    return (participantId: parts[0], token: parts[1]);
  }

  Future<void> saveParticipation(
    String run,
    String participantId,
    String token,
  ) => _preferences.setString(_runKey(run), '$participantId.$token');

  Future<List<OwnedSelfPacedRun>> ownedRuns() async {
    final raw = await _preferences.getString(_ownedKey);
    if (raw == null) return const [];
    try {
      return [
        for (final entry in jsonDecode(raw) as List<Object?>)
          ?OwnedSelfPacedRun.fromJson(entry),
      ];
    } on FormatException {
      return const [];
    }
  }

  Future<void> addOwnedRun(OwnedSelfPacedRun run) async {
    final runs = [run, ...await ownedRuns()].take(50).toList();
    await _preferences.setString(
      _ownedKey,
      jsonEncode([for (final r in runs) r.toJson()]),
    );
  }

  Future<void> removeOwnedRun(String id) async {
    final runs = [
      for (final r in await ownedRuns())
        if (r.id != id) r,
    ];
    await _preferences.setString(
      _ownedKey,
      jsonEncode([for (final r in runs) r.toJson()]),
    );
  }

  Future<String?> lastServer() => _preferences.getString(_serverKey);
  Future<void> saveServer(String origin) =>
      _preferences.setString(_serverKey, origin);
}
