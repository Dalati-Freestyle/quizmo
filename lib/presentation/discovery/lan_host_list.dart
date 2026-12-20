import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/net/lan_discovery.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'lan_discovery_backend.dart';

String lanDiscoveryProblemMessage(LanDiscoveryProblem problem) =>
    switch (problem) {
      LanDiscoveryProblem.unsupported => 'Automatic LAN discovery is unavailable on this platform. Use a QR code, link or host address.',
      LanDiscoveryProblem.permission => 'Allow local network access in system settings, then refresh. You can also use a QR code, link or host address.',
      LanDiscoveryProblem.unavailable => 'LAN discovery failed. Check Wi-Fi, local network permissions and firewall settings, then refresh. Manual joining is still available.',
    };

/// The host address a join form fills in by itself, or `null` to leave
/// [current] alone.
///
/// Only one reachable host is a choice nobody has to make; with several the
/// guest picks (an address already filled in stays), and a host that went
/// away is cleared again.
String? lanAutoFill({required String current, required List<Uri> hosts}) {
  if (hosts.length > 1) return null;
  final next = hosts.length == 1 ? hosts.single.toString() : '';
  return next == current ? null : next;
}

class LanHostList extends StatefulWidget {
  const LanHostList({
    required this.onSelected,
    this.onReachableHosts,
    this.busy = false,
    this.discovery,
    super.key,
  });
  final ValueChanged<Uri> onSelected;

  /// Called with the addresses of every reachable host whenever the list
  /// changes, so a form can fill in the only host there is.
  final ValueChanged<List<Uri>>? onReachableHosts;
  final bool busy;
  final LanDiscoveryCubit? discovery;

  @override
  State<LanHostList> createState() => _LanHostListState();
}

class _LanHostListState extends State<LanHostList> with WidgetsBindingObserver {
  late final _discovery =
      widget.discovery ??
      LanDiscoveryCubit(backend: createLanDiscoveryBackend());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_discovery.browse());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_discovery.setSuspended(state != AppLifecycleState.resumed));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_discovery.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      BlocConsumer<LanDiscoveryCubit, LanDiscoveryState>(
        bloc: _discovery,
        listenWhen: (before, after) => before.hosts != after.hosts,
        listener: (context, state) => widget.onReachableHosts?.call([
          for (final host in state.hosts) ?host.reachableUri,
        ]),
        builder: (context, state) {
          final theme = Theme.of(context);
          final scheme = theme.colorScheme;
          final colors = QuizmoColors.of(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      context.tr('LAN games'),
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: context.tr('Refresh LAN games'),
                    onPressed: widget.busy ? null : _discovery.refresh,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              // The bar keeps its place, so nothing jumps when the search
              // starts or ends.
              SizedBox(
                height: 4,
                child: state.searching
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(QuizmoRadius.pill),
                        child: const LinearProgressIndicator(minHeight: 4),
                      )
                    : null,
              ),
              const SizedBox(height: QuizmoSpace.sm),
              if (state.problem case final problem?)
                _LanNotice(
                  icon: Icons.wifi_off,
                  fill: colors.warningContainer,
                  ink: colors.onWarningContainer,
                  text: context.tr(lanDiscoveryProblemMessage(problem)),
                )
              else ...[
                Text(
                  context.tr(
                    'Select a host, then enter your name to join. If none appears, check that both devices use the same LAN; guest Wi-Fi or blocked multicast can prevent discovery. QR codes, links and manual addresses still work.',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                if (state.hosts.isEmpty && !state.searching)
                  Padding(
                    padding: const EdgeInsets.only(top: QuizmoSpace.md),
                    child: _LanNotice(
                      icon: Icons.search_off,
                      fill: scheme.surfaceContainer,
                      ink: scheme.onSurfaceVariant,
                      text: context.tr('No reachable LAN hosts found yet.'),
                    ),
                  ),
                for (final host in state.hosts)
                  Padding(
                    padding: const EdgeInsets.only(top: QuizmoSpace.sm),
                    child: _LanHostTile(
                      host: host,
                      enabled: !widget.busy,
                      onSelected: widget.onSelected,
                    ),
                  ),
              ],
              const SizedBox(height: QuizmoSpace.lg),
            ],
          );
        },
      );
}

/// A state of the search in words, with an icon.
class _LanNotice extends StatelessWidget {
  const _LanNotice({
    required this.icon,
    required this.fill,
    required this.ink,
    required this.text,
  });

  final IconData icon;
  final Color fill;
  final Color ink;
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.all(QuizmoSpace.md),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: ink),
          const SizedBox(width: QuizmoSpace.md),
          Expanded(
            child: Text(text, style: TextStyle(color: ink, height: 1.4)),
          ),
        ],
      ),
    ),
  );
}

/// A game found in the LAN: name, address and whether it answers.
class _LanHostTile extends StatelessWidget {
  const _LanHostTile({
    required this.host,
    required this.enabled,
    required this.onSelected,
  });

  final LanHost host;
  final bool enabled;
  final ValueChanged<Uri> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    final uri = host.reachableUri;
    final reachable = uri != null;
    final muted = scheme.onSurface.withValues(alpha: 0.6);
    return Material(
      color: reachable ? scheme.surfaceContainer : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: QuizmoSpace.md,
          vertical: QuizmoSpace.xs,
        ),
        leading: Icon(
          reachable ? Icons.lan_outlined : Icons.wifi_off,
          color: reachable ? scheme.primary : muted,
        ),
        title: Text(
          host.service.name,
          style: theme.textTheme.titleMedium?.copyWith(
            color: reachable ? null : muted,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              reachable
                  ? uri.toString()
                  : host.service.addresses
                        .map((uri) => uri.toString())
                        .join('\n'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: reachable ? scheme.onSurfaceVariant : muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Icon(
                  reachable ? Icons.check_circle : Icons.error_outline,
                  size: 16,
                  color: reachable ? colors.success : scheme.error,
                ),
                const SizedBox(width: QuizmoSpace.xs),
                Expanded(
                  child: Text(
                    context.tr(
                      reachable
                          ? 'Reachable'
                          : 'Unreachable - check host or firewall',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: reachable ? colors.success : scheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        trailing: reachable ? const Icon(Icons.chevron_right) : null,
        enabled: enabled && reachable,
        onTap: reachable ? () => onSelected(uri) : null,
      ),
    );
  }
}
