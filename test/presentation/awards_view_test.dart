/// The awards (#165) on the player's page and on the TV.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/awards_view.dart';
import 'package:quizmo/presentation/spectator/tv_final_stage.dart';

const _awards = <Award>[
  FastestBuzzerAward(
    winners: [AwardWinner(id: 'a', name: 'Ada')],
    elapsedMicros: 412000,
    question: 'Wer war es?',
  ),
  StreakAward(
    winners: [
      AwardWinner(id: 'b', name: 'Ben'),
      AwardWinner(id: 'c', name: 'Cem'),
    ],
    count: 5,
  ),
];

void main() {
  testWidgets('the list names the winners and marks the own award', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(340, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AwardsList(awards: _awards, ownIds: {'c'}),
        ),
      ),
    );
    expect(find.textContaining('Ada: 0.41 Sekunden'), findsOneWidget);
    expect(find.text('Längste Serie · für dich!'), findsOneWidget);
    expect(find.text('Schnellster Buzzer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the TV shows the awards first, then the standings', (
    tester,
  ) async {
    const protocol = GameProtocol(
      title: 'Quiz',
      generatedAtMicros: 0,
      format: ProtocolFormat.standard,
      teamMode: false,
      standings: [
        ProtocolStanding(
          id: 'a',
          name: 'Ada',
          isTeam: false,
          score: 10,
          place: 1,
        ),
      ],
      questions: [],
      corrections: [],
      awards: _awards,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FittedBox(
            child: SizedBox(
              width: 1800,
              height: 960,
              child: TvFinalStage(protocol: protocol),
            ),
          ),
        ),
      ),
    );
    await tester.pump(TvAwardsStage.step * 3);
    expect(find.byKey(const ValueKey('tv-awards')), findsOneWidget);
    expect(find.text('Ben, Cem'), findsOneWidget);
    expect(find.text('Endstand'), findsNothing);
    await tester.pump(TvAwardsStage.durationFor(2));
    await tester.pump(const Duration(seconds: 6));
    expect(find.byKey(const ValueKey('tv-awards')), findsNothing);
    expect(find.text('Endstand'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
