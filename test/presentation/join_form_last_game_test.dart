/// The join form while the app still looks for the host of the last game.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/net/lan_discovery.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_store.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('stays usable and takes the game found in the LAN', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final last = Uri.parse('http://192.168.2.99:8080');
    await PlayerSessionStore().save(
      SavedPlayerSession(host: last, name: 'Ada', playerId: 'p', token: 't'),
    );

    const channel = MethodChannel('com.haberey/nsd');
    final messenger = tester.binding.defaultBinaryMessenger;
    void call(String method, Map<String, Object?> arguments) => unawaited(
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, arguments),
        ),
        (_) {},
      ),
    );
    var hostRuns = false;
    messenger.setMockMethodCallHandler(channel, (request) async {
      final handle = (request.arguments as Map)['handle'] as String;
      final service = {
        'handle': handle,
        'service.name': 'Living room',
        'service.type': lanServiceType,
        'service.port': 8080,
      };
      switch (request.method) {
        case 'startDiscovery':
          call('onDiscoveryStartSuccessful', {'handle': handle});
          if (hostRuns) call('onServiceDiscovered', service);
        case 'stopDiscovery':
          call('onDiscoveryStopSuccessful', {'handle': handle});
        case 'resolve':
          call('onResolveSuccessful', {
            ...service,
            'service.host': '192.168.2.20',
            'service.addresses': '192.168.2.20',
          });
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    String address() => tester
        .widget<TextFormField>(find.byType(TextFormField).last)
        .controller!
        .text;
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            home: PlayerPage(initialHostUri: last, restoresSession: true),
          ),
        );
        await settle();
        expect(
          find.byKey(const ValueKey('looking-for-last-game')),
          findsOneWidget,
        );
        final submit = find.widgetWithIcon(FilledButton, Icons.login);
        expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);

        // Finding nothing does not clear the address of the last game.
        await tester.pump(const Duration(seconds: 9));
        expect(address(), last.toString());

        hostRuns = true;
        await tester.tap(find.byIcon(Icons.refresh));
        await settle();
        expect(address(), 'http://192.168.2.20:8080');

        // A new search knows no host for a moment; the address stays.
        hostRuns = false;
        await tester.tap(find.byIcon(Icons.refresh));
        await settle();
        expect(address(), 'http://192.168.2.20:8080');
        await tester.pump(const Duration(seconds: 9));
        expect(address(), isEmpty);

        await tester.pumpWidget(const SizedBox());
        await settle();
      },
      () => MockClient(
        (request) async => http.Response(
          jsonEncode({
            'status': 'ok',
            'serverName': 'Living room',
            'hostTimeMicros': 1,
            'players': 0,
          }),
          request.url.host == '192.168.2.20' ? 200 : 500,
        ),
      ),
    );
  });
}
