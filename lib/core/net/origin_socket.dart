/// A socket to a Quizmo server that announces the server's own origin.
///
/// The relay accepts publishing sockets only from its own origin (a CSRF
/// guard for browsers). A browser on that origin sends it by itself; the
/// installed app sets it explicitly (conditional export, no `dart:io` on
/// the web).
library;

export 'origin_socket_web.dart' if (dart.library.io) 'origin_socket_io.dart';
