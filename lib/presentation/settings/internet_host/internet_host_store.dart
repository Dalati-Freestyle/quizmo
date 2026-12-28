/// Where this app hosts (#229): in the local network or on an own Quizmo
/// server, with the server's address and sign-in. Per device, in the secure
/// storage, never part of a quiz, a link or a log.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/net/relay_access.dart';

/// The stored choice.
final class InternetHostConfig {
  /// Creates the choice; the local network is the default.
  const InternetHostConfig({this.onServer = false, this.origin, this.signIn});

  /// Whether the next room opens on the server instead of the local network.
  final bool onServer;

  /// The server, or `null` while none is set up.
  final Uri? origin;

  /// Its sign-in.
  final RelaySignIn? signIn;

  /// The server with its sign-in, or `null` while none is set up.
  RelayAccess? get access => switch (origin) {
    final origin? => RelayAccess(origin: origin, signIn: signIn),
    null => null,
  };

  /// The same server for another place of the next room.
  InternetHostConfig withPlace({required bool onServer}) =>
      InternetHostConfig(onServer: onServer, origin: origin, signIn: signIn);

  /// Another server; a sign-in never moves on to a different one.
  InternetHostConfig withServer(Uri? server, {RelaySignIn? signIn}) =>
      InternetHostConfig(
        onServer: server != null && onServer,
        origin: server,
        signIn: signIn ?? (server == origin ? this.signIn : null),
      );
}

/// Reads and writes the choice of this device.
class InternetHostStore {
  /// Creates the store.
  InternetHostStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  /// The store of this app.
  static InternetHostStore instance = InternetHostStore();

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useStore(InternetHostStore store) => instance = store;

  static const _key = 'quizmo.internetHost.v1';
  final FlutterSecureStorage _storage;

  /// The choice as last known (after [load]).
  final ValueNotifier<InternetHostConfig> value = ValueNotifier(
    const InternetHostConfig(),
  );

  /// Reads the stored choice; the local network when it cannot be read.
  Future<InternetHostConfig> load() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw != null) {
        final json = jsonDecode(raw) as Map<String, dynamic>;
        final origin = parseRelayOrigin(json['server'] as String? ?? '');
        value.value = InternetHostConfig(
          onServer: origin != null && json['onServer'] == true,
          origin: origin,
          signIn: origin == null ? null : RelaySignIn.fromJson(json['signIn']),
        );
      }
    } on Object {
      // Unreadable: keep what is known.
    }
    return value.value;
  }

  /// Stores [config]. It counts for this run of the app even when the
  /// storage refuses.
  Future<void> save(InternetHostConfig config) async {
    value.value = config;
    await _storage.write(
      key: _key,
      value: jsonEncode({
        'onServer': config.onServer,
        'server': ?config.origin?.toString(),
        'signIn': ?config.signIn?.toJson(),
      }),
    );
  }

  /// Where the next room opens, for `HostServerCubit`.
  Future<RelayAccess?> relayAccess() async {
    final config = await load();
    return config.onServer ? config.access : null;
  }
}
