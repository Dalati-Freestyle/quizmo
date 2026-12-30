/// "Vom Host herunterladen" (#209): a player in the LAN who lacks meme sets
/// fetches them straight from the host, one archive per set, and imports each
/// like a ZIP. A browser keeps a download in memory, so it refuses a set above
/// [memeHostDownloadBrowserLimit] with a hint instead of failing. Shown only when the host offers it (the embedded LAN host; never the
/// internet relay or the preview).
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../backend/handover/handover_platform.dart';
import '../../core/handover/handover_client.dart';
import '../../core/models/models.dart';
import '../../core/net/meme_archive_client.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../player/player_session_cubit.dart';
import 'meme_library_access.dart';
import 'meme_library_ui.dart' show importMemeZip;

/// The most a browser downloads of one set: it holds the download in memory
/// and imports it from there. A larger set needs the app or the ZIP import.
const int memeHostDownloadBrowserLimit = 1024 * 1024 * 1024;

/// The button and its progress; nothing while the host offers no sets.
class MemeHostDownload extends StatefulWidget {
  /// Creates the button for the [missing] sets of the host the player is
  /// connected to.
  const MemeHostDownload({required this.missing, super.key});

  /// The sets this device lacks; each is downloaded and imported on its own.
  final List<MemeSetRef> missing;

  @override
  State<MemeHostDownload> createState() => _MemeHostDownloadState();
}

enum _Phase { checking, offered, preparing, loading, importing }

class _MemeHostDownloadState extends State<MemeHostDownload> {
  Uri? _host;

  String? get _credential =>
      context.read<PlayerSessionCubit>().playerCredential;
  _Phase? _phase = _Phase.checking;
  MemeArchiveClient? _client;
  int _received = 0;
  int _total = 0;
  int _index = 0;
  int _count = 0;
  String _setName = '';
  final _errors = <String>[];

  @override
  void initState() {
    super.initState();
    _host = context.read<PlayerSessionCubit>().hostUri;
    final host = _host;
    if (host == null || widget.missing.isEmpty) {
      _phase = null;
      return;
    }
    final probe = MemeArchiveClient(
      host,
      widget.missing.first.id,
      credential: _credential,
    );
    unawaited(
      probe.offered().then((offered) {
        probe.close();
        if (mounted) setState(() => _phase = offered ? _Phase.offered : null);
      }),
    );
  }

  @override
  void dispose() {
    _client?.close();
    super.dispose();
  }

  Future<void> _download() async {
    final sets = [...widget.missing];
    setState(() {
      _errors.clear();
      _count = sets.length;
    });
    for (final (index, ref) in sets.indexed) {
      if (!mounted) return;
      setState(() {
        _index = index + 1;
        _setName = ref.name;
      });
      final taken = await _one(ref);
      // A closed import dialog stops the rest: the player decided.
      if (taken == false) break;
    }
    await MemeLibraryAccess.instance.release();
    if (mounted) setState(() => _phase = _Phase.offered);
  }

  /// Downloads and imports [ref]; `false` when the player closed the import,
  /// `null` when it failed (the error is listed).
  Future<bool?> _one(MemeSetRef ref) async {
    final client = MemeArchiveClient(_host!, ref.id, credential: _credential);
    _client = client;
    setState(() {
      _received = 0;
      _total = 0;
      _phase = _Phase.preparing;
    });
    ({String? path, Object? bytes})? file;
    try {
      final info = await client.info();
      if (info == null) throw const _Gone();
      if (kIsWeb && info.bytes > memeHostDownloadBrowserLimit) {
        throw _TooLarge(info.bytes);
      }
      if (!mounted) return null;
      setState(() {
        _total = info.bytes;
        _phase = _Phase.loading;
      });
      final fetched = await client.fetch(
        info,
        await createHandoverSink(),
        onProgress: (received) {
          if (mounted) setState(() => _received = received);
        },
      );
      file = fetched;
      if (!mounted) return null;
      setState(() => _phase = _Phase.importing);
      return await importMemeZip(context, (
        name: info.name,
        path: fetched.path,
        bytes: fetched.bytes,
      ), quizzes: const []);
    } on Object catch (error) {
      if (!mounted) return null;
      final message = switch (error) {
        _Gone() => context.tr(
          'Die Spielleitung bietet die Sets gerade nicht an.',
        ),
        _TooLarge(:final bytes) => context.tr(
          '{0} ist mit {1} MB zu groß für den Browser. Nutze die Quizmo-App oder importiere die ZIP-Datei.',
          [ref.name, _mb(bytes)],
        ),
        HandoverException() when identical(error, HandoverException.damaged) =>
          context.tr(error.message),
        HandoverException() => context.tr(
          'Der Host ist nicht erreichbar. Sind beide im selben WLAN?',
        ),
        _ => '$error',
      };
      setState(() => _errors.add(message));
      return null;
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
      if (file?.path case final path?) await deleteHandoverFile(path);
    }
  }

  static String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final phase = _phase;
    if (phase == null || phase == _Phase.checking) return const SizedBox();
    final theme = Theme.of(context);
    final busy = phase != _Phase.offered;
    final step = _count > 1
        ? context.tr('Set {0} von {1}: {2}', [_index, _count, _setName])
        : _setName;
    final status = switch (phase) {
      _Phase.preparing => context.tr(
        'Die Spielleitung bereitet die Sets vor …',
      ),
      _Phase.loading => context.tr('{0} von {1} MB geladen', [
        _mb(_received),
        _mb(_total),
      ]),
      _Phase.importing => context.tr('Meme-Sets werden importiert'),
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.only(top: QuizmoSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            key: const ValueKey('meme-host-download'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: busy ? null : _download,
            icon: const Icon(Icons.download_outlined),
            label: Text(context.tr('Vom Host herunterladen')),
          ),
          if (status != null) ...[
            const SizedBox(height: QuizmoSpace.sm),
            LinearProgressIndicator(
              value: phase == _Phase.loading && _total > 0
                  ? _received / _total
                  : null,
            ),
            const SizedBox(height: QuizmoSpace.xs),
            Semantics(
              liveRegion: true,
              child: Text('$step · $status', style: theme.textTheme.bodySmall),
            ),
          ],
          for (final error in _errors) ...[
            const SizedBox(height: QuizmoSpace.sm),
            Semantics(
              liveRegion: true,
              child: Row(
                key: const ValueKey('meme-host-download-error'),
                children: [
                  Icon(Icons.error_outline, color: theme.colorScheme.error),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(child: Text(error)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

final class _Gone implements Exception {
  const _Gone();
}

final class _TooLarge implements Exception {
  const _TooLarge(this.bytes);
  final int bytes;
}
