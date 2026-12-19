/// Downloads the meme sets of a party from the host in the LAN (#209): asks
/// what the host offers, waits while it writes the archive and fetches it in
/// `range` pieces, checked against its SHA-256 (see
/// `backend/handlers/meme_archive_handler.dart`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../handover/handover_client.dart';
import '../models/json.dart';

/// What the host offers.
final class MemeArchiveInfo {
  /// Creates the description.
  const MemeArchiveInfo({
    required this.name,
    required this.bytes,
    required this.sha256,
  });

  /// Reads the host's answer; `null` when it is not an offer (an older host,
  /// the internet relay, the web player's page).
  static MemeArchiveInfo? tryParse(String body) {
    try {
      final json = jsonDecode(body);
      if (json is! JsonMap) return null;
      final name = json['name'];
      final bytes = json['bytes'];
      final sha256 = json['sha256'];
      if (name is! String || bytes is! int || sha256 is! String) return null;
      if (bytes <= 0 || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256)) {
        return null;
      }
      return MemeArchiveInfo(name: name, bytes: bytes, sha256: sha256);
    } on FormatException {
      return null;
    }
  }

  /// A name for the archive (the sets).
  final String name;

  /// The size of the archive.
  final int bytes;

  /// Its SHA-256, hex.
  final String sha256;
}

/// One meme set of the party, from the host at [host].
final class MemeArchiveClient {
  /// Creates the client for the set [setId] of the host's address (the
  /// player's base address).
  MemeArchiveClient(
    Uri host,
    String setId, {
    this.credential,
    http.Client? client,
    this.pollInterval = const Duration(seconds: 1),
    this.pieceBytes = 4 * 1024 * 1024,
  }) : _info = _address(host, '/api/memes/archive', setId),
       _file = _address(host, '/api/memes/archive/file', setId),
       _http = client ?? http.Client();

  static Uri _address(Uri host, String path, String setId) => Uri(
    scheme: host.scheme,
    host: host.host,
    port: host.port,
    path: path,
    queryParameters: {'set': setId},
  );

  final Uri _info;
  final Uri _file;
  final http.Client _http;

  /// `<playerId>:<resume token>`: the host serves joined players only.
  final String? credential;

  Map<String, String> get _headers => {'x-quizmo-player': ?credential};

  /// How long to wait before asking again while the host writes the archive.
  final Duration pollInterval;

  /// The size of one `range` request.
  final int pieceBytes;

  bool _closed = false;

  /// Whether the host offers the set at all; asks without letting the host
  /// write anything. Failures mean "no".
  Future<bool> offered() async {
    try {
      final response = await _http
          .get(
            _info.replace(
              queryParameters: {..._info.queryParameters, 'check': '1'},
            ),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return false;
      final json = jsonDecode(response.body);
      return json is JsonMap && json['offered'] == true;
    } on Object {
      return false;
    }
  }

  /// What the host offers, after it wrote the archive; `null` when it offers
  /// nothing. [onPreparing] is called while the host is still writing.
  Future<MemeArchiveInfo?> info({void Function()? onPreparing}) async {
    while (!_closed) {
      final http.Response response;
      try {
        response = await _http
            .get(_info, headers: _headers)
            .timeout(const Duration(seconds: 15));
      } on Object {
        throw HandoverException.unreachable;
      }
      switch (response.statusCode) {
        case 200:
          return MemeArchiveInfo.tryParse(response.body);
        case 202:
          onPreparing?.call();
          await Future<void>.delayed(pollInterval);
        default:
          return null;
      }
    }
    return null;
  }

  /// Fetches the archive of [info] into [sink]; on any failure the sink is
  /// emptied and a [HandoverException] says why.
  Future<({String? path, Uint8List? bytes})> fetch(
    MemeArchiveInfo info,
    HandoverSink sink, {
    void Function(int received)? onProgress,
  }) => fetchInRanges(
    _http,
    _file,
    bytes: info.bytes,
    sha256: info.sha256,
    sink: sink,
    pieceBytes: pieceBytes,
    headers: _headers,
    timeout: const Duration(seconds: 60),
    onProgress: onProgress,
    cancelled: () => _closed,
  );

  /// Stops a running download.
  void close() {
    if (_closed) return;
    _closed = true;
    _http.close();
  }
}
