/// The web app has no fixed meme sets, see `server_library.dart`.
library;

import 'package:flutter/widgets.dart';

import '../../../core/net/meme_server_store.dart';

/// Whether this app can use the fixed sets of a server.
const bool serverLibrarySupported = false;

/// Always `null`.
Future<MemeServerStore?> openServerLibrary() async => null;

/// Does nothing.
Future<void> showServerLibraryDialog(BuildContext context) async {}
