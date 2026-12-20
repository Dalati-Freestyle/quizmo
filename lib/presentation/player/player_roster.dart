/// Who is in the game, on the player device (#142): a small button at the
/// top of the column that shows or hides the list. Hidden by default and per
/// device; it sits apart from the answer buttons and never covers an input.
library;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/models.dart';
import '../common/player_avatar.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// The device's choice: list shown or hidden (hidden by default).
class PlayerRosterSettings {
  PlayerRosterSettings({bool? initial}) {
    if (initial != null) {
      visible.value = initial;
      _loaded = true;
    }
  }

  static PlayerRosterSettings instance = PlayerRosterSettings();

  static const _key = 'quizmo.player.show-roster';
  late final _preferences = SharedPreferencesAsync();
  final visible = ValueNotifier<bool>(false);
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      visible.value = await _preferences.getBool(_key) ?? false;
    } on Object {
      // Unknown: the list stays hidden.
    }
  }

  Future<void> save(bool value) async {
    visible.value = value;
    try {
      await _preferences.setBool(_key, value);
    } on Object {
      // The choice holds until the app restarts.
    }
  }
}

/// The toggle and, when shown, the list of [game]'s players by team. With
/// [inlineToggle] off the toggle lives elsewhere (the app bar of the player
/// page, [PlayerRosterButton]) and nothing takes room while hidden.
class PlayerRoster extends StatefulWidget {
  const PlayerRoster({
    required this.game,
    this.playerId,
    this.settings,
    this.inlineToggle = true,
    super.key,
  });

  final GameState game;

  /// This device's player, marked in the list.
  final String? playerId;

  /// Defaults to [PlayerRosterSettings.instance].
  final PlayerRosterSettings? settings;

  /// Whether the column shows its own toggle above the list.
  final bool inlineToggle;

  @override
  State<PlayerRoster> createState() => _PlayerRosterState();
}

class _PlayerRosterState extends State<PlayerRoster> {
  PlayerRosterSettings get _settings =>
      widget.settings ?? PlayerRosterSettings.instance;

  @override
  void initState() {
    super.initState();
    _settings.load();
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final players = _playersOf(game);
    if (players.isEmpty) return const SizedBox.shrink();
    return ValueListenableBuilder<bool>(
      valueListenable: _settings.visible,
      builder: (context, visible, _) {
        if (!visible && !widget.inlineToggle) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.inlineToggle)
                Align(
                  alignment: Alignment.centerRight,
                  child: _InlineToggle(
                    players: players,
                    visible: visible,
                    onPressed: () => _settings.save(!visible),
                  ),
                ),
              if (visible)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: Card(
                    key: const ValueKey('player-roster'),
                    margin: const EdgeInsets.only(bottom: QuizmoSpace.sm),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(QuizmoSpace.md),
                      child: _RosterBody(
                        game: game,
                        players: players,
                        playerId: widget.playerId,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

List<Player> _playersOf(GameState game) => [
  for (final id in game.orderedPlayerIds) ?game.players[id],
];

class _InlineToggle extends StatelessWidget {
  const _InlineToggle({
    required this.players,
    required this.visible,
    required this.onPressed,
  });

  final List<Player> players;
  final bool visible;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    key: const ValueKey('player-roster-toggle'),
    onPressed: onPressed,
    icon: Icon(visible ? Icons.expand_less : Icons.group_outlined),
    label: Text(
      visible
          ? context.tr('Mitspielende ausblenden')
          : context.tr('{0} von {1} Mitspielenden online', [
              players.where((p) => p.isConnected).length,
              players.length,
            ]),
    ),
  );
}

/// The toggle for an app bar: a people icon with the number of players.
class PlayerRosterButton extends StatefulWidget {
  const PlayerRosterButton({required this.game, this.settings, super.key});

  final GameState game;
  final PlayerRosterSettings? settings;

  @override
  State<PlayerRosterButton> createState() => _PlayerRosterButtonState();
}

class _PlayerRosterButtonState extends State<PlayerRosterButton> {
  PlayerRosterSettings get _settings =>
      widget.settings ?? PlayerRosterSettings.instance;

  @override
  void initState() {
    super.initState();
    _settings.load();
  }

  @override
  Widget build(BuildContext context) {
    final players = _playersOf(widget.game);
    if (players.isEmpty) return const SizedBox.shrink();
    final online = players.where((p) => p.isConnected).length;
    return ValueListenableBuilder<bool>(
      valueListenable: _settings.visible,
      builder: (context, visible, _) => IconButton(
        key: const ValueKey('player-roster-toggle'),
        isSelected: visible,
        tooltip: visible
            ? context.tr('Mitspielende ausblenden')
            : context.tr('{0} von {1} Mitspielenden online', [
                online,
                players.length,
              ]),
        onPressed: () => _settings.save(!visible),
        icon: Badge.count(
          count: online,
          child: const Icon(Icons.group_outlined),
        ),
        selectedIcon: Badge.count(
          count: online,
          child: const Icon(Icons.group),
        ),
      ),
    );
  }
}

class _RosterBody extends StatelessWidget {
  const _RosterBody({
    required this.game,
    required this.players,
    required this.playerId,
  });

  final GameState game;
  final List<Player> players;
  final String? playerId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final byTeam = <String?, List<Player>>{};
    for (final player in players) {
      final team = game.teams.containsKey(player.teamId) ? player.teamId : null;
      byTeam.putIfAbsent(team, () => []).add(player);
    }
    Widget chip(Player player) {
      final me = player.id == playerId;
      final name = me ? context.tr('{0} (du)', [player.name]) : player.name;
      // Online or not: an icon and words, not only a colour.
      return Semantics(
        label: player.isConnected
            ? context.tr('{0}, online', [name])
            : context.tr('{0}, nicht verbunden', [name]),
        excludeSemantics: true,
        child: Chip(
          visualDensity: VisualDensity.compact,
          avatar: Icon(
            player.isConnected ? Icons.circle : Icons.circle_outlined,
            size: 12,
            color: player.isConnected
                ? QuizmoColors.of(context).success
                : theme.colorScheme.onSurfaceVariant,
          ),
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PlayerAvatar(player.id, gap: QuizmoSpace.xs),
              Flexible(
                child: Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: me ? FontWeight.w700 : null,
                    fontStyle: player.isConnected ? null : FontStyle.italic,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final MapEntry(key: teamId, value: members) in byTeam.entries) ...[
          if (teamId != null)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.xs),
              child: Row(
                children: [
                  Icon(
                    Icons.shield,
                    size: 14,
                    color: paintedTeamColor(
                      context,
                      game.teams[teamId]!.colorValue,
                    ),
                  ),
                  const SizedBox(width: QuizmoSpace.xs),
                  Text(
                    game.teams[teamId]!.name,
                    style: theme.textTheme.labelLarge,
                  ),
                ],
              ),
            ),
          Wrap(
            spacing: QuizmoSpace.xs,
            runSpacing: QuizmoSpace.xs,
            children: [for (final player in members) chip(player)],
          ),
        ],
      ],
    );
  }
}
