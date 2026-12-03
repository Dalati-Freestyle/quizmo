import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/models/app_release.dart';
import '../../core/net/release_feed.dart';
import 'self_update_result.dart';

export 'self_update_result.dart';

const _channel = MethodChannel('quizmo/system');

/// The download that installs this platform's app.
String? get _assetSuffix => Platform.isWindows
    ? '-windows-x64-setup.exe'
    : Platform.isAndroid
    ? '-android.apk'
    : null;

/// Windows runs the setup, Android the system installer.
bool get selfUpdateSupported => _assetSuffix != null;

/// Downloads the platform's installer of [release], checks its SHA-256
/// against the release's `SHA256SUMS.txt` and starts it. On Windows the
/// setup runs silently, Quizmo exits and the setup starts it again.
Future<SelfUpdateOutcome> installRelease(
  AppRelease release, {
  void Function(double? progress)? onProgress,
}) async {
  final suffix = _assetSuffix;
  final asset = suffix == null ? null : release.assetEndingWith(suffix);
  final sumsAsset = release.assetEndingWith('SHA256SUMS.txt');
  if (asset == null || sumsAsset == null) {
    throw const SelfUpdateException(
      'Für dieses Gerät gibt es in diesem Release keine Installationsdatei.',
    );
  }
  final client = http.Client();
  try {
    final sums = await client
        .get(sumsAsset.url)
        .timeout(const Duration(seconds: 30));
    final expected = sums.statusCode == 200
        ? parseSha256Sums(sums.body)[asset.name]
        : null;
    if (expected == null) {
      throw const SelfUpdateException(
        'Die Prüfsumme des Updates fehlt. Das Update wurde nicht installiert.',
      );
    }
    final dir = Directory(
      p.join((await getTemporaryDirectory()).path, 'quizmo-update'),
    );
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    final file = File(p.join(dir.path, asset.name));
    final response = await client.send(http.Request('GET', asset.url));
    if (response.statusCode != 200) {
      throw SelfUpdateException('Download fehlgeschlagen ({0}).', [
        response.statusCode,
      ]);
    }
    final total = response.contentLength ?? asset.size;
    final digest = _DigestSink();
    final hasher = sha256.startChunkedConversion(digest);
    final sink = file.openWrite();
    var received = 0;
    try {
      await for (final chunk in response.stream) {
        hasher.add(chunk);
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(total == null || total == 0 ? null : received / total);
      }
    } finally {
      await sink.close();
    }
    hasher.close();
    if (digest.value.toString() != expected) {
      file.deleteSync();
      throw const SelfUpdateException(
        'Die Prüfsumme des Updates stimmt nicht. Das Update wurde nicht installiert.',
      );
    }
    if (Platform.isWindows) {
      await Process.start(file.path, const [
        '/SILENT',
        '/SP-',
        '/NOCANCEL',
        '/RELAUNCH=1',
      ], mode: ProcessStartMode.detached);
      // The setup closes Quizmo anyway; exiting lets it replace the files.
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 300), () {
          exit(0);
        }),
      );
      return SelfUpdateOutcome.installerStarted;
    }
    final result = await _channel.invokeMethod<String>('installApk', {
      'path': file.path,
    });
    return switch (result) {
      'started' => SelfUpdateOutcome.installerStarted,
      'permission' => SelfUpdateOutcome.needsInstallPermission,
      _ => throw const SelfUpdateException(
        'Der Installer konnte nicht geöffnet werden.',
      ),
    };
  } on SelfUpdateException {
    rethrow;
  } on Object catch (error) {
    throw SelfUpdateException('Update fehlgeschlagen: {0}', [error]);
  } finally {
    client.close();
  }
}

/// Receives the one digest of a chunked SHA-256 conversion.
final class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
