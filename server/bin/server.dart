import 'dart:async';
import 'dart:io';

// The standalone dependency graph in server/ shares these pure Dart sources.
// ignore: avoid_relative_lib_imports
import '../../lib/backend/fixed_blocks.dart';
// ignore: avoid_relative_lib_imports
import '../../lib/backend/internet_server.dart';
// ignore: avoid_relative_lib_imports
import '../../lib/backend/library_store.dart';
// ignore: avoid_relative_lib_imports
import '../../lib/backend/room_blocks.dart';
// ignore: avoid_relative_lib_imports
import '../../lib/backend/web_client_bundle_io.dart';
// ignore: avoid_relative_lib_imports
import '../../lib/backend/self_paced_host.dart';

Future<void> main() async {
  final origin = Platform.environment['PUBLIC_ORIGIN'];
  if (origin == null) {
    throw ArgumentError('Set PUBLIC_ORIGIN=https://quiz.example.com');
  }
  final accessKey = Platform.environment['QUIZMO_ACCESS_KEY'];
  // Self-paced runs (#113) survive restarts in this directory (a volume).
  final dataDir = Platform.environment['QUIZMO_DATA_DIR'];
  final selfPaced = SelfPacedHost(
    directory: dataDir == null || dataDir.isEmpty ? null : Directory(dataDir),
    accessKey: accessKey == null || accessKey.isEmpty ? null : accessKey,
  );
  await selfPaced.load();
  if (dataDir == null || dataDir.isEmpty) {
    stdout.writeln('QUIZMO_DATA_DIR not set: self-paced runs live in memory.');
  }
  // Most devices per room (#152); a value that is no valid number stops
  // the start with a message.
  final maxGuests = InternetServer.maxGuestsFrom(
    Platform.environment['QUIZMO_MAX_ROOM_DEVICES'],
  );
  // Encrypted media of the open rooms (#228), deleted with them.
  final blockLimits = BlockLimits.fromSetting(
    Platform.environment['QUIZMO_ROOM_MEDIA_MB'],
  );
  // Fixed meme sets, encrypted by tool/import_meme_store.dart.
  final fixedBlocks = FixedBlocks(
    dataDir == null || dataDir.isEmpty ? null : Directory('$dataDir/memes'),
  );
  if (fixedBlocks.hasReadableSets) {
    stdout.writeln(
      'WARNING: $dataDir/memes holds the unencrypted meme sets of an older '
      'version. They are no longer served: delete them and import them again.',
    );
  }
  // Devices and bots that may change those sets (#260); without tokens nobody.
  final writers = LibraryWriters.fromSetting(
    Platform.environment['QUIZMO_LIBRARY_TOKENS'],
  );
  final libraryBytes = LibraryStore.bytesFromSetting(
    Platform.environment['QUIZMO_LIBRARY_GB'],
  );
  if (writers != null && (dataDir == null || dataDir.isEmpty)) {
    throw ArgumentError('QUIZMO_LIBRARY_TOKENS needs QUIZMO_DATA_DIR.');
  }
  if (writers != null) {
    stdout.writeln('Meme sets may be changed by: ${writers.names.join(', ')}');
  }
  final server = InternetServer(
    library: writers == null
        ? null
        : LibraryStore(
            Directory('$dataDir/memes'),
            writers: writers,
            maxTotalBytes: libraryBytes,
          ),
    blocks: dataDir == null || dataDir.isEmpty || blockLimits == null
        ? null
        : RoomBlocks(Directory('$dataDir/rooms'), limits: blockLimits),
    publicOrigin: Uri.parse(origin),
    maxGuests: maxGuests,
    restartGrace: const Duration(minutes: 2),
    accessKey: accessKey == null || accessKey.isEmpty ? null : accessKey,
    selfPaced: selfPaced,
    fixedBlocks: fixedBlocks,
    webClient: DirectoryWebClientBundle(
      Directory(Platform.environment['WEB_ROOT'] ?? 'build/web'),
    ),
  );
  final port = await server.start(
    port: int.parse(Platform.environment['PORT'] ?? '8080'),
    address: Platform.environment['BIND_ADDRESS'] ?? '127.0.0.1',
  );
  stdout.writeln(
    'Quizmo relay listening on port $port for $origin '
    '(at most $maxGuests devices per room)',
  );
  final subscriptions = <StreamSubscription<ProcessSignal>>[];
  Future<void> shutdown(ProcessSignal _) async {
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
    await selfPaced.flush();
    await server.close();
  }

  subscriptions.add(ProcessSignal.sigint.watch().listen(shutdown));
  if (!Platform.isWindows) {
    subscriptions.add(ProcessSignal.sigterm.watch().listen(shutdown));
  }
}
