/// Platform independent access to the bundled Flutter Web player.
///
/// The embedded host can serve the player client itself, so a guest only needs
/// the LAN address — no app store install, no separate web server. Where those
/// files come from differs per platform (Flutter asset bundle on a phone, a
/// plain directory in Docker), therefore the server only depends on this
/// interface.
///
/// This library is deliberately free of both `dart:io` and Flutter imports so
/// that it can be referenced from the web safe `server_contract.dart` side of
/// the conditional export in `server_launcher.dart`.
library;

import 'dart:convert';
import 'dart:typed_data';

/// A source of static files for the `/` route of the embedded host.
abstract interface class WebClientBundle {
  /// Human readable origin of the files, shown in the server log.
  String get description;

  /// Loads the bundle and returns the number of files it contains.
  ///
  /// Implementations must be idempotent: calling this twice does not re-read
  /// the underlying storage. Returning `0` means "nothing to serve", which the
  /// server reports as a warning instead of an error.
  Future<int> prepare();

  /// Returns the bytes of [path], or `null` when the bundle has no such file.
  ///
  /// [path] is always relative and never starts with a slash, for example
  /// `index.html` or `assets/fonts/MaterialIcons-Regular.otf`.
  Future<Uint8List?> read(String path);
}

/// A bundle that can tell about a file without reading it, so a browser that
/// has the file already costs nothing (#216).
abstract interface class DescribedWebClientBundle implements WebClientBundle {
  /// What is known about [path], or `null` when the bundle has no such file.
  Future<WebFileInfo?> describe(String path);
}

/// A file of a [DescribedWebClientBundle].
final class WebFileInfo {
  /// Creates the description of one file.
  const WebFileInfo({required this.tag, this.gzip});

  /// Changes whenever the content does; hexadecimal digits only.
  final String tag;

  /// The file as a gzip stream when the bundle holds it compressed and that
  /// saves something; the host never compresses anything itself.
  final Uint8List? gzip;
}

/// A bundle backed by an in-memory map, used by tests and as an empty default.
final class InMemoryWebClientBundle implements WebClientBundle {
  /// Creates a bundle that serves [files] keyed by relative path.
  const InMemoryWebClientBundle(
    this.files, {
    this.description = 'in-memory bundle',
  });

  /// Creates a bundle that serves nothing.
  const InMemoryWebClientBundle.empty()
    : files = const {},
      description = 'empty bundle';

  /// File contents keyed by relative path.
  final Map<String, Uint8List> files;

  @override
  final String description;

  @override
  Future<int> prepare() async => files.length;

  @override
  Future<Uint8List?> read(String path) async => files[path];
}

/// Returns `version+build` from the `version.json` that `flutter build web`
/// writes into the bundle, or `null` when the bundle has none or it is
/// unreadable.
///
/// The host compares this with its own version: the web player (and with it
/// the TV screen) is a separate build packed into the host, and a host built
/// without re-running `tool/bundle_web_client.dart` silently serves an old
/// player that lacks newer features.
Future<String?> readWebClientVersion(WebClientBundle bundle) async {
  try {
    final bytes = await bundle.read('version.json');
    if (bytes == null) return null;
    final json = jsonDecode(utf8.decode(bytes));
    if (json is! Map<String, Object?>) return null;
    final version = json['version'];
    if (version is! String || version.isEmpty) return null;
    final build = json['build_number'];
    return build is String && build.isNotEmpty ? '$version+$build' : version;
  } on Object {
    return null;
  }
}
