import 'dart:async';
import 'dart:io';

import 'app_sign_in_links.dart';

/// One sign-in waiting for its way back.
final class SignInReturn {
  SignInReturn._(this._server, this._doneText) {
    if (_server case final server?) {
      _requests = server.listen(_answer);
    } else {
      _links = AppSignInLinks.data.listen(_complete);
    }
  }

  /// Starts waiting; [doneText] is what the browser shows afterwards.
  static Future<SignInReturn> open({
    String doneText = 'Quizmo',
    bool? appLinks,
  }) async => SignInReturn._(
    appLinks ?? Platform.isAndroid
        ? null
        // This device only, on any free port.
        : await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    doneText,
  );

  final HttpServer? _server;
  final String _doneText;
  StreamSubscription<HttpRequest>? _requests;
  StreamSubscription<String>? _links;
  final _data = Completer<String>();

  /// Port of this device, or `null` for the app link.
  int? get port => _server?.port;

  /// The data the page handed over.
  Future<String> get data => _data.future;

  void _complete(String data) {
    if (!_data.isCompleted) _data.complete(data);
  }

  Future<void> _answer(HttpRequest request) async {
    final data = request.uri.queryParameters['data'];
    final response = request.response;
    response.headers.set('cache-control', 'no-store');
    if (request.method != 'GET' ||
        request.uri.path != '/signin' ||
        data == null) {
      response.statusCode = HttpStatus.notFound;
    } else {
      response.headers.contentType = ContentType(
        'text',
        'plain',
        charset: 'utf-8',
      );
      response.write(_doneText);
      _complete(data);
    }
    await response.close();
  }

  /// Stops waiting.
  Future<void> close() async {
    await _requests?.cancel();
    await _links?.cancel();
    await _server?.close();
  }
}
