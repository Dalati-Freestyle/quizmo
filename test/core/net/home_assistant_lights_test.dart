/// Lights that react to the quiz: reading them, and the automation Quizmo
/// writes into Home Assistant.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/home_assistant.dart';
import 'package:quizmo/core/net/home_assistant_lights.dart';

import '../../helpers/fake_home_assistant.dart';

const _lamp = RoomLight(
  entityId: 'light.lamp',
  name: 'Lampe',
  ability: LightAbility.brightness,
);
const _sofa = RoomLight(
  entityId: 'light.sofa',
  name: 'Sofa',
  ability: LightAbility.color,
);

JsonMap _automation(
  List<RoomLight> lights, [
  LightMood mood = LightMood.normal,
]) => quizmoLightAutomation(
  lights: lights,
  mood: mood,
  alias: 'Quizmo – Lichter',
  description: '',
);

/// Every map below [value], the value included.
Iterable<Map<Object?, Object?>> _maps(Object? value) sync* {
  if (value is Map) {
    yield value;
    for (final child in value.values) {
      yield* _maps(child);
    }
  } else if (value is List) {
    for (final child in value) {
      yield* _maps(child);
    }
  }
}

void main() {
  late FakeHomeAssistant server;
  HomeAssistantLights api({String token = 'secret'}) => HomeAssistantLights(
    HomeAssistantConfig(
      baseUri: Uri.parse('http://ha.local:8123'),
      token: token,
    ),
    client: server.client,
    checkPause: Duration.zero,
  );
  Matcher fails(LightSetupProblem problem) => throwsA(
    isA<LightSetupException>().having((e) => e.problem, 'problem', problem),
  );

  setUp(() => server = FakeHomeAssistant());

  test('lights come with room and ability, sorted by room', () async {
    final lights = await api().lights();
    expect(
      [for (final l in lights) (l.name, l.area, l.ability, l.available)],
      [
        ('Herd', 'Küche', LightAbility.white, true),
        ('Sofa', 'Wohnzimmer', LightAbility.color, true),
        ('Lampe', null, LightAbility.brightness, false),
        ('Stecker', null, LightAbility.onOff, true),
      ],
    );
  });

  test('only the chosen lights are touched, colours only where possible', () {
    for (final mood in LightMood.values) {
      final config = _automation(const [_lamp, _sofa], mood);
      final targets = <Object?>{};
      for (final map in _maps(config)) {
        if (map['action'] != 'light.turn_on') continue;
        final ids = (map['target']! as Map)['entity_id']! as List;
        targets.addAll(ids);
        expect(
          (map['data']! as Map).containsKey('rgb_color'),
          ids.single == 'light.sofa',
        );
      }
      expect(targets, {'light.lamp', 'light.sofa'});
      final snapshot = _maps(config)
          .firstWhere((map) => map['action'] == 'scene.create');
      expect((snapshot['data']! as Map)['snapshot_entities'], [
        'light.lamp',
        'light.sofa',
      ]);
    }
  });

  test('every trigger has an effect and the other way round', () {
    for (final mood in LightMood.values) {
      final config = _automation(const [_lamp], mood);
      final triggers = {
        for (final trigger in config['triggers']! as List)
          (trigger as Map)['id'],
      };
      final effects = {
        for (final map in _maps(config['actions']))
          if (map['condition'] == 'trigger') map['id'],
      };
      expect(effects, triggers);
    }
  });

  test('subtle never flashes, nothing is faster than twice a second', () {
    expect(
      _maps(_automation(const [_lamp], LightMood.subtle))
          .any((map) => map.containsKey('repeat')),
      isFalse,
    );
    for (final map in _maps(_automation(const [_lamp], LightMood.party))) {
      if (map['repeat'] case final Map<Object?, Object?> repeat) {
        final pause = _maps(repeat['sequence'])
            .map((step) => step['milliseconds'])
            .whereType<int>()
            .fold(0, (sum, part) => sum + part);
        expect(pause, greaterThanOrEqualTo(500));
      }
    }
  });

  test(
    'a stored setup is found again and manual changes are noticed',
    () async {
      expect(await api().current(), isNull);
      await api().save(_automation(const [_lamp, _sofa], LightMood.party));
      final setup = (await api().current())!;
      expect(setup.lightIds, {'light.lamp', 'light.sofa'});
      expect(setup.mood, LightMood.party);
      expect(setup.editedByHand, isFalse);

      server.automation!['mode'] = 'single';
      expect((await api().current())!.editedByHand, isTrue);

      await api().remove();
      expect(server.automation, isNull);
      await api().remove();
    },
  );

  test('a switched off automation is switched on again', () async {
    server.automationState = 'off';
    await api().save(_automation(const [_lamp]));
    expect(server.automationState, 'on');
  });

  test('problems are told apart', () async {
    await expectLater(
      api(token: 'wrong').lights(),
      fails(LightSetupProblem.badToken),
    );
    server.takesAutomations = false;
    await expectLater(
      api().save(_automation(const [_lamp])),
      fails(LightSetupProblem.notSupported),
    );
    server
      ..takesAutomations = true
      ..loadsAutomations = false;
    await expectLater(
      api().save(_automation(const [_lamp])),
      fails(LightSetupProblem.notLoaded),
    );
    server.failWith = 400;
    await expectLater(
      api().save(_automation(const [_lamp])),
      fails(LightSetupProblem.refused),
    );
  });

  test('the automation is plain JSON, so it can be pasted as YAML', () {
    final config = _automation(const [_lamp, _sofa]);
    expect(jsonDecode(jsonEncode(config)), config);
  });

  test('leaving early is the last event, waiting ones are dropped', () async {
    final sender = HomeAssistantSender(
      HomeAssistantConfig(
        baseUri: Uri.parse('http://ha.local:8123'),
        token: 'secret',
      ),
      client: server.client,
    );
    sender.send(const QuizmoEvent('quizmo_hint'));
    sender.send(const QuizmoEvent('quizmo_joker'));
    await sender.closeWith(quizmoAborted);
    sender.send(const QuizmoEvent('quizmo_hint'));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(server.events, ['quizmo_hint', 'quizmo_game_aborted']);
  });
}
