/// Serves a web build for the Wasm comparison (#120) with the host's own
/// MIME types (`mimeTypeFor`), without caching headers:
///
/// ```text
/// dart run tool/bench/serve_web.dart <build dir> <port>
/// ```
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:quizmo/backend/handlers/static_handlers.dart';

Future<void> main(List<String> args) async {
  final root = Directory(args[0]).absolute.path;
  final server = await HttpServer.bind(
    InternetAddress.loopbackIPv4,
    int.parse(args[1]),
  );
  stdout.writeln('serving $root on http://127.0.0.1:${server.port}');
  await for (final request in server) {
    var path = Uri.decodeComponent(request.uri.path);
    if (path.endsWith('/')) path += 'index.html';
    final file = File(p.normalize(p.join(root, path.substring(1))));
    if (!p.isWithin(root, file.path) || !file.existsSync()) {
      request.response.statusCode = 404;
      await request.response.close();
      continue;
    }
    request.response.headers
      ..set('content-type', mimeTypeFor(path))
      ..set('cache-control', 'no-cache');
    if (path.endsWith('index.html')) {
      // Records when Flutter shows its first frame, for the measurement.
      final html = (await file.readAsString()).replaceFirst(
        '</head>',
        '<script>addEventListener("flutter-first-frame",'
            '()=>{window.__firstFrame=performance.now()})</script></head>',
      );
      request.response.write(html);
      await request.response.close();
      continue;
    }
    await request.response.addStream(file.openRead());
    await request.response.close();
  }
}
