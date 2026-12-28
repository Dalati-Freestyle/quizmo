/// The way back from the system browser into the app (#229): on Android the
/// link `quizmo://signin`, elsewhere a port of this device that listens until
/// the sign-in is over.
library;

export 'sign_in_return_stub.dart' if (dart.library.io) 'sign_in_return_io.dart';
