/// Installed apps: the fixed meme sets of the own server, see
/// `server_library.dart`.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/crypto/library_key.dart';
import '../../../core/net/meme_server_store.dart';
import '../../../core/net/relay_access.dart';
import '../../../core/net/sealed_meme_store.dart';
import '../../settings/internet_host/internet_host_store.dart';
import 'library_key_store.dart';

export 'server_library_dialog.dart' show showServerLibraryDialog;

/// Whether this app can use the fixed sets of a server.
const bool serverLibrarySupported = true;

SealedMemeStore? _store;

/// The fixed sets of the server set up on this device; `null` without a
/// server or a key. The same store as long as neither changes.
Future<MemeServerStore?> openServerLibrary() async {
  final access = (await InternetHostStore.instance.load()).access;
  final keys = LibraryKeyStore.instance;
  final key = await keys.load();
  if (access == null || key == null) {
    _store?.close();
    return _store = null;
  }
  if (_store case final store? when _same(store, access, key)) return store;
  _store?.close();
  return _store = SealedMemeStore(
    access: access,
    key: key,
    newest: keys.newest,
    onNewer: (number) => unawaited(keys.noteNewest(key, number)),
  );
}

bool _same(SealedMemeStore store, RelayAccess access, LibraryKey key) =>
    store.key == key &&
    store.access.origin == access.origin &&
    mapEquals(store.access.headers, access.headers);
