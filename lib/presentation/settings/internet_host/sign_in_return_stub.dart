import 'dart:async';

/// One sign-in waiting for its way back; a browser needs none.
final class SignInReturn {
  SignInReturn._();

  /// Never available here.
  static Future<SignInReturn> open({String doneText = '', bool? appLinks}) =>
      throw UnsupportedError('A browser signs in by itself.');

  /// Port of this device, or `null` for the app link.
  int? get port => null;

  /// The data the page handed over.
  Future<String> get data => Completer<String>().future;

  /// Stops waiting.
  Future<void> close() async {}
}
