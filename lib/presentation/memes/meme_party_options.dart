/// What the host may add to a Meme-Party: a bonus for drawing seldom, guessing
/// the authors ("Wer war's?") and a finale (#245). In the dialog before
/// hosting, and for the running party as long as it can still be changed.
library;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../common/commit_field.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// Whether a party rewards drawing seldom, whether it guesses the authors,
/// whether it ends with a finale, and the points of the finale's winner (0:
/// the title alone).
typedef MemePartyChoice = ({
  bool rerollBonus,
  bool guess,
  bool finale,
  int finalePoints,
});

/// The last choice on this device: the next party starts with it. Never part
/// of a quiz.
class MemePartyStore {
  /// The store of this app.
  static MemePartyStore instance = MemePartyStore();

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void use(MemePartyStore store) => instance = store;

  static const _rerollBonus = 'quizmo.meme-reroll-bonus.plays';
  static const _guess = 'quizmo.meme-guess.plays';
  static const _finale = 'quizmo.meme-finale.plays';
  static const _finalePoints = 'quizmo.meme-finale.points';

  late final _preferences = SharedPreferencesAsync();

  /// The choice as last known (after [load]); off until somebody wants it.
  MemePartyChoice choice = (
    rerollBonus: false,
    guess: false,
    finale: false,
    finalePoints: 0,
  );

  /// Reads the stored choice; without a storage the one of this run stays.
  Future<MemePartyChoice> load() async {
    try {
      final rerollBonus = await _preferences.getBool(_rerollBonus) ?? false;
      final guess = await _preferences.getBool(_guess) ?? false;
      final finale = await _preferences.getBool(_finale) ?? false;
      final points = await _preferences.getInt(_finalePoints) ?? 0;
      choice = (
        rerollBonus: rerollBonus,
        guess: guess,
        finale: finale,
        finalePoints: points.clamp(0, MemeFinale.maxPoints),
      );
    } on Object {
      // Nothing can be stored here (a private window).
    }
    return choice;
  }

  /// Stores [value] for this party and the next one.
  Future<void> save(MemePartyChoice value) async {
    choice = value;
    try {
      await _preferences.setBool(_rerollBonus, value.rerollBonus);
      await _preferences.setBool(_guess, value.guess);
      await _preferences.setBool(_finale, value.finale);
      await _preferences.setInt(_finalePoints, value.finalePoints);
    } on Object {
      // It still counts for the party that starts now.
    }
  }
}

/// What a finale is, below its switch.
String _finaleExplained(BuildContext context) => context.tr(
  'Nach der letzten Runde tritt von jedem das beste Meme noch einmal an, und alle wählen ihren Favoriten. Meme Buddys zählen dabei nicht. Ab drei Personen.',
);

/// How the bonus for drawing seldom works, with [full] points for the first
/// template.
String _rerollBonusExplained(BuildContext context, int full) {
  final half = MemeRerollBonus.pointsFor(1, full: full);
  return half == 0
      ? context.tr(
          'Wer sein erstes Bild behält, bekommt +{0}. Dafür muss das Meme mindestens einer Person gefallen.',
          [full],
        )
      : context.tr(
          'Wer sein erstes Bild behält, bekommt +{0}, nach einmal Neu ziehen noch +{1}. Dafür muss das Meme mindestens einer Person gefallen.',
          [full, half],
        );
}

/// The switches in the dialog before hosting.
class MemePartySwitches extends StatelessWidget {
  /// Creates the switches.
  const MemePartySwitches({
    required this.choice,
    required this.onChanged,
    super.key,
  });

  final MemePartyChoice choice;
  final ValueChanged<MemePartyChoice> onChanged;

  void _change({
    bool? rerollBonus,
    bool? guess,
    bool? finale,
    int? finalePoints,
  }) => onChanged((
    rerollBonus: rerollBonus ?? choice.rerollBonus,
    guess: guess ?? choice.guess,
    finale: finale ?? choice.finale,
    finalePoints: finalePoints ?? choice.finalePoints,
  ));

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SwitchListTile(
        key: const ValueKey('meme-prepare-reroll-bonus'),
        contentPadding: EdgeInsets.zero,
        value: choice.rerollBonus,
        onChanged: (value) => _change(rerollBonus: value),
        title: Text(context.tr('Bonus für wenig Neuziehen')),
        subtitle: Text(
          _rerollBonusExplained(context, MemeRerollBonus.defaultPoints),
        ),
      ),
      SwitchListTile(
        key: const ValueKey('meme-prepare-guess'),
        contentPadding: EdgeInsets.zero,
        value: choice.guess,
        onChanged: (value) => _change(guess: value),
        title: Text(context.tr("Wer war's?")),
        subtitle: Text(
          context.tr(
            'Beim Bewerten raten alle, von wem das Meme ist. Jeder richtige Tipp gibt einen Punkt, aufgelöst wird am Ende der Runde. Ab drei Personen.',
          ),
        ),
      ),
      SwitchListTile(
        key: const ValueKey('meme-prepare-finale'),
        contentPadding: EdgeInsets.zero,
        value: choice.finale,
        onChanged: (value) => _change(finale: value),
        title: Text(context.tr('Finale um das Meme des Abends')),
        subtitle: Text(_finaleExplained(context)),
      ),
      if (choice.finale)
        SwitchListTile(
          key: const ValueKey('meme-prepare-finale-points'),
          contentPadding: EdgeInsets.zero,
          value: choice.finalePoints > 0,
          onChanged: (value) =>
              _change(finalePoints: value ? MemeFinale.defaultPoints : 0),
          title: Text(context.tr('Das Finale gibt Punkte')),
          subtitle: Text(
            choice.finalePoints > 0
                ? context.tr('{0} Punkte für das Meme des Abends.', [
                    choice.finalePoints,
                  ])
                : context.tr('Es geht nur um den Titel.'),
          ),
        ),
    ],
  );
}

/// Bonus, guessing and finale of the running party (host settings), as long as
/// they can still be changed.
class MemePartyOptions extends StatelessWidget {
  /// Creates the settings.
  const MemePartyOptions({required this.meme, required this.engine, super.key});

  final MemeState meme;
  final QuizEngineBloc engine;

  @override
  Widget build(BuildContext context) {
    final open = meme.finale == null && meme.phase != MemePhase.finished;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const ValueKey('meme-reroll-bonus'),
          contentPadding: EdgeInsets.zero,
          value: meme.playsRerollBonus,
          onChanged: meme.mayChangeRerollBonus
              ? (value) => engine.add(
                  SetMemeRerollBonusEvent(
                    plays: value,
                    points: meme.rerollBonusPoints,
                  ),
                )
              : null,
          title: Text(context.tr('Bonus für wenig Neuziehen')),
          subtitle: Text(
            meme.phase == MemePhase.writing || meme.phase == MemePhase.voting
                ? context.tr('Lässt sich nach dieser Runde wieder ändern.')
                : meme.rerolls == 0
                ? context.tr(
                    'Neu ziehen ist ausgeschaltet, deshalb gibt es gerade keinen Bonus.',
                  )
                : _rerollBonusExplained(context, meme.rerollBonusPoints),
          ),
        ),
        if (meme.playsRerollBonus && meme.mayChangeRerollBonus)
          _points(
            key: 'meme-reroll-bonus-points-${meme.rerollBonusPoints}',
            label: context.tr('Bonus fürs erste Bild (Punkte)'),
            value: meme.rerollBonusPoints,
            least: 1,
            most: MemeRerollBonus.maxPoints,
            change: (points) =>
                SetMemeRerollBonusEvent(plays: true, points: points),
          ),
        SwitchListTile(
          key: const ValueKey('meme-guess'),
          contentPadding: EdgeInsets.zero,
          value: meme.playsGuess,
          onChanged: meme.mayChangeGuess
              ? (value) => engine.add(
                  SetMemeGuessEvent(plays: value, points: meme.guessPoints),
                )
              : null,
          title: Text(context.tr("Wer war's?")),
          subtitle: Text(
            meme.phase == MemePhase.voting
                ? context.tr('Lässt sich nach dieser Bewertung wieder ändern.')
                : context.tr(
                    'Beim Bewerten raten alle, von wem das Meme ist. Aufgelöst wird am Ende der Runde. Ab drei Personen.',
                  ),
          ),
        ),
        if (meme.playsGuess && meme.mayChangeGuess)
          _points(
            key: 'meme-guess-points-${meme.guessPoints}',
            label: context.tr('Punkte pro richtigem Tipp (0 = nur zum Spaß)'),
            value: meme.guessPoints,
            most: MemeGuessResult.maxPoints,
            change: (points) => SetMemeGuessEvent(plays: true, points: points),
          ),
        SwitchListTile(
          key: const ValueKey('meme-finale'),
          contentPadding: EdgeInsets.zero,
          value: meme.playsFinale,
          onChanged: open
              ? (value) => engine.add(
                  SetMemeFinaleEvent(plays: value, points: meme.finalePoints),
                )
              : null,
          title: Text(context.tr('Finale um das Meme des Abends')),
          subtitle: Text(_finaleExplained(context)),
        ),
        if (meme.playsFinale && open)
          _points(
            key: 'meme-finale-points-${meme.finalePoints}',
            label: context.tr('Punkte im Finale (0 = nur der Titel)'),
            value: meme.finalePoints,
            most: MemeFinale.maxPoints,
            change: (points) => SetMemeFinaleEvent(plays: true, points: points),
          ),
      ],
    );
  }

  /// The number below a switch that is on.
  Widget _points({
    required String key,
    required String label,
    required int value,
    int least = 0,
    required int most,
    required QuizEngineEvent Function(int points) change,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.sm),
    child: Align(
      alignment: Alignment.centerLeft,
      child: SizedBox(
        width: 330,
        child: CommitField(
          key: ValueKey(key),
          initialValue: '$value',
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: label),
          onCommit: (text) {
            final points = int.tryParse(text);
            if (points == null || points < least || points > most) return false;
            engine.add(change(points));
            return true;
          },
        ),
      ),
    ),
  );
}
