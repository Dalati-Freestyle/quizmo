import 'dart:typed_data';

import '../../core/handover/handover_client.dart';
import '../../core/handover/handover_session.dart';
import '../web_client_bundle.dart';
import 'handover_handler.dart' show HandoverMedia;

/// Browsers only receive.
const bool handoverSupported = false;

/// The name a browser suggests for itself.
String handoverDeviceName() => 'Browser';

/// Keeps the incoming file in memory.
Future<HandoverSink> createHandoverSink() async => _MemorySink();

final class _MemorySink implements HandoverSink {
  final _builder = BytesBuilder(copy: false);

  @override
  Future<void> add(Uint8List piece) async => _builder.add(piece);

  @override
  Future<({String? path, Uint8List? bytes})> finish() async =>
      (path: null, bytes: _builder.takeBytes());

  @override
  Future<void> discard() async => _builder.clear();
}

/// The file at [path]; never in a browser.
Future<Uint8List> readHandoverFile(String path) =>
    throw UnsupportedError('No local files in a browser.');

/// Throws the received file away.
Future<void> deleteHandoverFile(String path) async {}

/// Never in a browser.
final class HandoverServer {
  HandoverServer._();

  static Future<HandoverServer> start({
    required Future<Uint8List?> Function(String path) file,
    required HandoverOffer Function(String sha256, int bytes) offer,
    HandoverMedia? media,
    WebClientBundle? webClient,
    int port = 0,
    void Function(String message)? log,
  }) => throw UnsupportedError('Browsers cannot send.');

  HandoverSession get session => throw UnsupportedError('Browser');
  List<Uri> get links => const [];
  Future<void> stop() async {}
}
