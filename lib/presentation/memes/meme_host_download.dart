/// "Vom Host herunterladen" (#209): a player in the LAN who lacks meme sets
/// fetches the party's archive straight from the host and imports it like a
/// ZIP. Shown only when the host offers it (the embedded LAN host; never the
/// internet relay or the preview).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../backend/handover/handover_platform.dart';
import '../../core/handover/handover_client.dart';
import '../../core/net/meme_archive_client.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../player/player_session_cubit.dart';
import 'meme_library_ui.dart' show importMemeZip;

/// The button and its progress; nothing while the host offers no sets.
class MemeHostDownload extends StatefulWidget {
  /// Creates the button for the host the player is connected to.
  const MemeHostDownload({super.key});

  @override
  State<MemeHostDownload> createState() => _MemeHostDownloadState();
}

enum _Phase { checking, offered, preparing, loading, importing }

class _MemeHostDownloadState extends State<MemeHostDownload> {
  Uri? _host;
  _Phase? _phase = _Phase.checking;
  MemeArchiveClient? _client;
  int _received = 0;
  int _total = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _host = context.read<PlayerSessionCubit>().hostUri;
    final host = _host;
    if (host == null) {
      _phase = null;
      return;
    }
    final probe = MemeArchiveClient(host);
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
    final client = MemeArchiveClient(_host!);
    _client = client;
    setState(() {
      _error = null;
      _received = 0;
      _phase = _Phase.preparing;
    });
    ({String? path, Object? bytes})? file;
    try {
      final info = await client.info();
      if (info == null) throw const _Gone();
      if (!mounted) return;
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
      if (!mounted) return;
      setState(() => _phase = _Phase.importing);
      final taken = await importMemeZip(context, (
        name: info.name,
        path: fetched.path,
        bytes: fetched.bytes,
      ), quizzes: const []);
      if (!mounted) return;
      setState(() => _phase = _Phase.offered);
      if (!taken) return;
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.offered;
        _error = switch (error) {
          _Gone() => 'Die Spielleitung bietet die Sets gerade nicht an.',
          HandoverException()
              when identical(error, HandoverException.damaged) =>
            error.message,
          HandoverException() =>
            'Der Host ist nicht erreichbar. Sind beide im selben WLAN?',
          _ => '$error',
        };
      });
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
      if (file?.path case final path?) await deleteHandoverFile(path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final phase = _phase;
    if (phase == null || phase == _Phase.checking) return const SizedBox();
    final theme = Theme.of(context);
    final busy = phase != _Phase.offered;
    String mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);
    final status = switch (phase) {
      _Phase.preparing => context.tr(
        'Die Spielleitung bereitet die Sets vor …',
      ),
      _Phase.loading => context.tr('{0} von {1} MB geladen', [
        mb(_received),
        mb(_total),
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
              child: Text(status, style: theme.textTheme.bodySmall),
            ),
          ],
          if (_error case final error?) ...[
            const SizedBox(height: QuizmoSpace.sm),
            Semantics(
              liveRegion: true,
              child: Row(
                key: const ValueKey('meme-host-download-error'),
                children: [
                  Icon(Icons.error_outline, color: theme.colorScheme.error),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(child: Text(context.tr(error))),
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
