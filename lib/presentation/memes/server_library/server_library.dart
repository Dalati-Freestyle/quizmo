/// The fixed meme sets of the own server (#228): their key, their settings and
/// the access to them, in installed apps and in browsers.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/crypto/library_key.dart';
import '../../../core/net/meme_library_writer.dart';
import '../../../core/net/meme_server_store.dart';
import '../../../core/net/relay_access.dart';
import '../../../core/net/sealed_meme_store.dart';
import '../../settings/internet_host/internet_host_store.dart';
import 'library_key_store.dart';
import 'library_write_token.dart';

export 'server_library_dialog.dart' show showServerLibraryDialog;

/// The server whose sets this device uses: the one that is set up in an
/// installed app, always the one of its page in a browser. `null` without
/// one.
Future<RelayAccess?> libraryServer() async {
  if (!kIsWeb) return (await InternetHostStore.instance.load()).access;
  final origin = parseRelayOrigin(Uri.base.origin);
  return origin == null ? null : RelayAccess(origin: origin);
}

/// Whether this device can use the fixed sets of a server. A page from a host
/// in the local network cannot: there is no server behind it, and browsers
/// offer encryption only to HTTPS pages.
bool get serverLibrarySupported =>
    !kIsWeb || parseRelayOrigin(Uri.base.origin) != null;

SealedMemeStore? _store;

/// The fixed sets of the server set up on this device; `null` without a
/// server or a key. The same store as long as neither changes.
Future<MemeServerStore?> openServerLibrary() async {
  final access = await libraryServer();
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

/// Changes the sets of that server (#260): with [token], or with the one this
/// device has. `null` in browsers, without a server, a key or a token. The
/// caller closes it.
Future<MemeLibraryWriter?> openLibraryWriter({String? token}) async {
  final access = kIsWeb ? null : await libraryServer();
  final keys = LibraryKeyStore.instance;
  final key = await keys.load();
  if (access == null || key == null) return null;
  final known =
      token ?? await LibraryWriteTokenStore.instance.load(access.origin);
  if (known == null) return null;
  return MemeLibraryWriter(
    access: access,
    key: key,
    token: known,
    newest: keys.newest,
    onNewer: (number) => unawaited(keys.noteNewest(key, number)),
  );
}

bool _same(SealedMemeStore store, RelayAccess access, LibraryKey key) =>
    store.key == key &&
    store.access.origin == access.origin &&
    mapEquals(store.access.headers, access.headers);
