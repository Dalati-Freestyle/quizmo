/// What the TV lobby says about joining without a camera.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/spectator/spectator_session_cubit.dart';
import 'package:quizmo/presentation/spectator/tv_page.dart';

void main() {
  Future<void> show(WidgetTester tester, String uri) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: Scaffold(
          body: TvScreen(
            state: SpectatorSessionState(
              status: QuizClientStatus.connected,
              game: GameState(),
            ),
            joinUri: Uri.parse(uri),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a LAN host is typed in', (tester) async {
    await show(tester, 'http://192.168.1.42:8080/?session=x');
    expect(find.text('192.168.1.42:8080'), findsOneWidget);
  });

  testWidgets('the start page of an internet server is no way into the room', (
    tester,
  ) async {
    await show(tester, 'https://quiz.example.com/rooms/abc?session=x');
    expect(find.text('quiz.example.com'), findsNothing);
    expect(
      find.text('oder den Einladungslink der Spielleitung öffnen'),
      findsOneWidget,
    );
  });
}
