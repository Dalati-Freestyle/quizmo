import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/room_limits.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/settings/room_limit_settings.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    RoomLimitSettingsStore.useStore(RoomLimitSettingsStore());
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: [AppLocalizations.delegate],
        home: Scaffold(
          body: SingleChildScrollView(child: RoomLimitSettings()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  const devices = ValueKey('settings-room-devices');
  const reserved = ValueKey('settings-room-reserved');
  const unmeasured = ValueKey('settings-room-unmeasured');

  String text(WidgetTester tester, Key key) =>
      tester.widget<TextField>(find.byKey(key)).controller!.text;

  test('what the host types is only a limit when both numbers are valid', () {
    expect(
      roomLimitsFromInput('200', '8'),
      const RoomLimits(devices: 200, reservedScreens: 8),
    );
    expect(roomLimitsFromInput(' 64 ', ' 0 '), isNotNull);
    expect(roomLimitsFromInput('', '8'), isNull);
    expect(roomLimitsFromInput('1', '0'), isNull);
    expect(roomLimitsFromInput('${RoomLimits.maxDevices + 1}', '8'), isNull);
    expect(roomLimitsFromInput('200', ''), isNull);
    expect(roomLimitsFromInput('200', '33'), isNull);
    // The reserve must leave a place for a player.
    expect(roomLimitsFromInput('4', '4'), isNull);
    expect(roomLimitsFromInput('4', '3'), isNotNull);
  });

  test('stored numbers outside the range fall back to the default', () {
    expect(RoomLimitSettingsStore.limitsFrom(), const RoomLimits());
    expect(
      RoomLimitSettingsStore.limitsFrom(devices: 99999, reservedScreens: 8),
      const RoomLimits(),
    );
    expect(
      RoomLimitSettingsStore.limitsFrom(devices: 300),
      const RoomLimits(devices: 300, reservedScreens: 8),
    );
    expect(
      RoomLimitSettingsStore.limitsFrom(devices: 10, reservedScreens: 500),
      const RoomLimits(devices: 10, reservedScreens: 9),
    );
  });

  testWidgets('the default is shown and a valid change is stored', (
    tester,
  ) async {
    await pump(tester);
    expect(text(tester, devices), '128');
    expect(text(tester, reserved), '8');
    expect(find.text('Up to 120 player devices.'), findsOneWidget);

    await tester.enterText(find.byKey(devices), '200');
    await tester.pumpAndSettle();
    expect(find.text('Up to 192 player devices.'), findsOneWidget);
    await tester.enterText(find.byKey(reserved), '12');
    await tester.pumpAndSettle();
    expect(find.text('Up to 188 player devices.'), findsOneWidget);

    // Survives a restart of the app.
    expect(
      await RoomLimitSettingsStore().load(),
      const RoomLimits(devices: 200, reservedScreens: 12),
    );
  });

  testWidgets('an invalid number is explained and never stored', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byKey(devices), '9999');
    await tester.pumpAndSettle();
    expect(find.text('Enter a whole number from 2 to 300.'), findsOneWidget);
    expect(await RoomLimitSettingsStore().load(), const RoomLimits());

    await tester.enterText(find.byKey(devices), '');
    await tester.pumpAndSettle();
    expect(find.text('Enter a whole number from 2 to 300.'), findsOneWidget);

    await tester.enterText(find.byKey(devices), '100');
    await tester.enterText(find.byKey(reserved), '40');
    await tester.pumpAndSettle();
    expect(find.text('Enter a whole number from 0 to 32.'), findsOneWidget);
    // The valid total was stored with the reserve that was valid before.
    expect(
      await RoomLimitSettingsStore().load(),
      const RoomLimits(devices: 100, reservedScreens: 8),
    );

    // Letters do not even reach the field.
    await tester.enterText(find.byKey(reserved), 'abc');
    await tester.pumpAndSettle();
    expect(text(tester, reserved), '');
  });

  testWidgets('more than the default warns where nothing was measured', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await pump(tester);
    expect(find.byKey(unmeasured), findsNothing);
    await tester.enterText(find.byKey(devices), '129');
    await tester.pumpAndSettle();
    expect(find.byKey(unmeasured), findsOneWidget);
    await tester.enterText(find.byKey(devices), '128');
    await tester.pumpAndSettle();
    expect(find.byKey(unmeasured), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the desktop app, which was measured, does not warn', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pump(tester);
    await tester.enterText(find.byKey(devices), '300');
    await tester.pumpAndSettle();
    expect(find.byKey(unmeasured), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
