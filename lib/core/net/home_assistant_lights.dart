/// Sets the lights of a room up for the quiz: reads the lights of Home
/// Assistant and writes one automation there that reacts to the `quizmo_*`
/// events. Quizmo still never switches a device itself.
library;

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../models/models.dart';
import 'home_assistant.dart';

/// What a light can show.
enum LightAbility { color, white, brightness, onOff }

/// How much the lights do.
enum LightMood {
  /// Slow changes, never a flash.
  subtle,

  /// Pulses in the final countdown.
  normal,

  /// Flashes, and reacts to jokers, Daily Doubles and teams that go out.
  party,
}

/// A light of Home Assistant.
final class RoomLight {
  const RoomLight({
    required this.entityId,
    required this.name,
    required this.ability,
    this.area,
    this.available = true,
  });

  final String entityId;
  final String name;
  final LightAbility ability;
  final String? area;
  final bool available;

  /// The light of one entry of `/api/states`, `null` for anything else.
  static RoomLight? fromState(Object? state, {Map<String, Object?>? areas}) {
    if (state is! Map) return null;
    final id = state['entity_id'];
    if (id is! String || !id.startsWith('light.')) return null;
    final attributes = state['attributes'];
    final values = attributes is Map ? attributes : const {};
    final name = values['friendly_name'];
    final modes = values['supported_color_modes'];
    final area = areas?[id];
    return RoomLight(
      entityId: id,
      name: name is String && name.trim().isNotEmpty ? name.trim() : id,
      ability: _abilityOf(modes is List ? modes : const []),
      area: area is String && area.trim().isNotEmpty ? area.trim() : null,
      available: state['state'] != 'unavailable',
    );
  }

  static LightAbility _abilityOf(List<Object?> modes) {
    if (modes.any(const {'rgb', 'rgbw', 'rgbww', 'hs', 'xy'}.contains)) {
      return LightAbility.color;
    }
    if (modes.contains('color_temp')) return LightAbility.white;
    if (modes.isNotEmpty && modes.every((mode) => mode == 'onoff')) {
      return LightAbility.onOff;
    }
    return LightAbility.brightness;
  }
}

/// The automation Quizmo finds in Home Assistant.
final class LightSetup {
  const LightSetup({
    required this.lightIds,
    required this.mood,
    required this.editedByHand,
  });

  final Set<String> lightIds;
  final LightMood mood;

  /// Somebody changed the automation in Home Assistant.
  final bool editedByHand;

  factory LightSetup.fromAutomation(JsonMap config) {
    final variables = config['variables'];
    final own = variables is Map ? variables['quizmo'] : null;
    final values = own is Map ? own : const {};
    final lights = values['lights'];
    return LightSetup(
      lightIds: {if (lights is List) ...lights.whereType<String>()},
      mood:
          LightMood.values
              .where((mood) => mood.name == values['mood'])
              .firstOrNull ??
          LightMood.normal,
      editedByHand: values['fingerprint'] != _fingerprint(config),
    );
  }
}

/// Hash of [config] without its id and without the hash itself, so it does not
/// depend on the order of the keys or on the version of Quizmo that wrote it.
String _fingerprint(JsonMap config) {
  Object? canonical(Object? value) => switch (value) {
    final Map<Object?, Object?> map => {
      for (final key in map.keys.map((key) => '$key').toList()..sort())
        if (key != 'fingerprint') key: canonical(map[key]),
    },
    final List<Object?> list => [for (final item in list) canonical(item)],
    final double number when number == number.roundToDouble() => number.toInt(),
    _ => value,
  };
  final content = {...config}..remove('id');
  return sha256.convert(utf8.encode(jsonEncode(canonical(content)))).toString();
}

const _neutral = [255, 214, 170];
const _red = [255, 40, 20];
const _green = [40, 220, 80];
const _gold = [255, 190, 60];

/// Solo games and older events carry no team colour.
const _teamColor =
    '{{ trigger.event.data.rgb | default([255, 190, 60], true) }}';

/// The automation that lets [lights] play along.
///
/// The state of the lights is kept in a scene when the quiz starts and comes
/// back at its end. A new event replaces a running effect (`mode: restart`).
/// No effect flashes faster than twice a second (photosensitivity).
JsonMap quizmoLightAutomation({
  required List<RoomLight> lights,
  required LightMood mood,
  required String alias,
  required String description,
}) {
  final ids = [for (final light in lights) light.entityId];
  final colored = [
    for (final light in lights)
      if (light.ability == LightAbility.color) light.entityId,
  ];
  final others = [
    for (final id in ids)
      if (!colored.contains(id)) id,
  ];

  List<JsonMap> show(
    int percent, {
    Object color = _neutral,
    num transition = 1,
  }) {
    JsonMap turnOn(List<String> targets, [Object? rgb]) => {
      'action': 'light.turn_on',
      'target': {'entity_id': targets},
      'data': {
        'brightness_pct': percent,
        'transition': transition,
        'rgb_color': ?rgb,
      },
    };
    final actions = [
      if (others.isNotEmpty) turnOn(others),
      if (colored.isNotEmpty) turnOn(colored, color),
    ];
    return actions.length < 2
        ? actions
        : [
            {'parallel': actions},
          ];
  }

  JsonMap wait(int milliseconds) => {
    'delay': {'milliseconds': milliseconds},
  };
  JsonMap pulse(int count, {Object color = _neutral, int half = 500}) => {
    'repeat': {
      'count': count,
      'sequence': [
        ...show(100, color: color, transition: half >= 500 ? 0.4 : 0),
        wait(half),
        ...show(20, color: color, transition: half >= 500 ? 0.4 : 0),
        wait(half),
      ],
    },
  };

  final base = show(40);
  const scene = 'quizmo_before';
  final restore = <JsonMap>[
    {
      'action': 'scene.turn_on',
      'target': {'entity_id': 'scene.$scene'},
      'data': {'transition': 1},
    },
  ];

  final effects = <String, List<JsonMap>>{
    'start': [
      {
        'action': 'scene.create',
        'data': {'scene_id': scene, 'snapshot_entities': ids},
      },
      ...base,
    ],
    'base': base,
    'countdown': switch (mood) {
      LightMood.subtle => show(15, color: _gold, transition: 10),
      LightMood.normal => [pulse(10, color: _red)],
      LightMood.party => [
        pulse(5, color: _red),
        pulse(10, color: _red, half: 250),
      ],
    },
    'buzzer': switch (mood) {
      LightMood.subtle => show(80, color: _teamColor, transition: 0.5),
      LightMood.normal => show(100, color: _teamColor, transition: 0),
      LightMood.party => [
        pulse(3, color: _teamColor, half: 250),
        ...show(100, color: _teamColor, transition: 0),
      ],
    },
    'correct': switch (mood) {
      LightMood.subtle => show(70, color: _green),
      LightMood.normal => show(100, color: _green, transition: 0.5),
      LightMood.party => [
        pulse(3, color: _green, half: 250),
        ...show(100, color: _green, transition: 0),
      ],
    },
    'wrong': show(
      mood == LightMood.subtle ? 20 : 10,
      color: _red,
      transition: mood == LightMood.subtle ? 1 : 0.5,
    ),
    if (mood == LightMood.party)
      'special': [pulse(2, color: _teamColor, half: 250), ...base],
    'over': [
      if (mood == LightMood.subtle) ...[
        ...show(100, color: _teamColor),
        wait(3000),
      ] else
        pulse(mood == LightMood.party ? 8 : 3, color: _teamColor),
      ...restore,
    ],
    'aborted': restore,
  };

  JsonMap on(String event, String id, [String? result]) => {
    'trigger': 'event',
    'event_type': event,
    if (result != null) 'event_data': {'result': result},
    'id': id,
  };

  final config = <String, Object?>{
    'alias': alias,
    'description': description,
    'triggers': [
      on('quizmo_game_started', 'start'),
      on('quizmo_question_started', 'base'),
      on('quizmo_answers_open', 'base'),
      on('quizmo_answers_closed', 'base'),
      on('quizmo_final_countdown', 'countdown'),
      on('quizmo_buzzer', 'buzzer'),
      on('quizmo_revealed', 'correct', 'correct'),
      on('quizmo_revealed', 'correct', 'mostlyCorrect'),
      on('quizmo_revealed', 'wrong', 'wrong'),
      on('quizmo_revealed', 'wrong', 'mostlyWrong'),
      on('quizmo_revealed', 'base', 'none'),
      on('quizmo_snowflake_revealed', 'correct'),
      if (mood == LightMood.party) ...[
        on('quizmo_joker', 'special'),
        on('quizmo_daily_double', 'special'),
        on('quizmo_team_out', 'special'),
      ],
      on('quizmo_game_over', 'over'),
      on('quizmo_game_aborted', 'aborted'),
    ],
    'conditions': <Object?>[],
    'actions': [
      {
        'choose': [
          for (final MapEntry(key: id, value: sequence) in effects.entries)
            {
              'conditions': [
                {'condition': 'trigger', 'id': id},
              ],
              'sequence': sequence,
            },
        ],
      },
    ],
    'mode': 'restart',
  };
  JsonMap withOwn([String? fingerprint]) => {
    ...config,
    'variables': {
      'quizmo': {'lights': ids, 'mood': mood.name, 'fingerprint': ?fingerprint},
    },
  };
  return withOwn(_fingerprint(withOwn()));
}

/// The events of "Try it out" with the pause after each.
const lightDemo = <(QuizmoEvent, Duration)>[
  (QuizmoEvent('quizmo_game_started'), Duration(seconds: 2)),
  (
    QuizmoEvent('quizmo_buzzer', {
      'player': 'Quizmo',
      'team': 'Quizmo',
      'color': 'blue',
      'rgb': [63, 111, 216],
    }),
    Duration(seconds: 3),
  ),
  (
    QuizmoEvent('quizmo_final_countdown', {'seconds': 10}),
    Duration(seconds: 6),
  ),
  (
    QuizmoEvent('quizmo_revealed', {
      'answers': 1,
      'correct': 1,
      'result': 'correct',
    }),
    Duration(seconds: 3),
  ),
  (
    QuizmoEvent('quizmo_game_over', {
      'team': 'Quizmo',
      'color': 'blue',
      'rgb': [63, 111, 216],
    }),
    Duration.zero,
  ),
];

/// Why the setup did not work.
enum LightSetupProblem {
  unreachable,
  badToken,
  noAdmin,

  /// This Home Assistant does not take automations over its interface.
  notSupported,

  /// Home Assistant refused the automation.
  refused,

  /// It was stored, but Home Assistant does not run it.
  notLoaded,
}

final class LightSetupException implements Exception {
  const LightSetupException(this.problem, [this.detail = '']);

  final LightSetupProblem problem;
  final String detail;

  @override
  String toString() => 'LightSetupException: ${problem.name} $detail';
}

/// Reads lights and keeps the one automation of Quizmo. It uses the interface
/// of Home Assistant's own automation editor.
final class HomeAssistantLights {
  HomeAssistantLights(
    this.config, {
    http.Client? client,
    this.checkPause = const Duration(milliseconds: 500),
  }) : _client = client ?? http.Client();

  final HomeAssistantConfig config;
  final http.Client _client;
  final Duration checkPause;

  static const automationId = 'quizmo_lights';
  static const _path = '/api/config/automation/config/$automationId';
  static const _areas =
      '{% set ns = namespace(a={}) %}{% for s in states.light %}'
      '{% set ns.a = dict(ns.a, **{s.entity_id: area_name(s.entity_id)}) %}'
      '{% endfor %}{{ ns.a | to_json }}';

  /// All lights, sorted by room and name.
  Future<List<RoomLight>> lights() async {
    final states = await _states();
    final areas = await _areaNames();
    final lights = [
      for (final state in states) ?RoomLight.fromState(state, areas: areas),
    ];
    int text(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    lights.sort((a, b) {
      // Lights without a room come last.
      if ((a.area == null) != (b.area == null)) return a.area == null ? 1 : -1;
      final area = text(a.area ?? '', b.area ?? '');
      return area != 0 ? area : text(a.name, b.name);
    });
    return lights;
  }

  /// The automation as it is now, `null` without one.
  Future<LightSetup?> current() async {
    final response = await _send('GET', _path);
    if (response.statusCode == 404) return null;
    _check(response);
    final json = _decode(response);
    if (json is! Map) {
      throw const LightSetupException(LightSetupProblem.notSupported);
    }
    return LightSetup.fromAutomation(json.cast<String, Object?>());
  }

  /// Creates or replaces the automation and waits until it runs.
  Future<void> save(JsonMap automation) async {
    final response = await _send('POST', _path, automation);
    if (response.statusCode == 404 || response.statusCode == 405) {
      throw const LightSetupException(LightSetupProblem.notSupported);
    }
    _check(response);
    // Home Assistant loads it in the background.
    for (var attempt = 0; attempt < 8; attempt++) {
      if (attempt > 0) await Future<void>.delayed(checkPause);
      for (final state in await _states()) {
        if (state is! Map) continue;
        final attributes = state['attributes'];
        if (attributes is! Map || attributes['id'] != automationId) continue;
        if (state['state'] == 'on') return;
        if (state['state'] == 'off') {
          _check(
            await _send('POST', '/api/services/automation/turn_on', {
              'entity_id': state['entity_id'],
            }),
          );
          return;
        }
      }
    }
    throw const LightSetupException(LightSetupProblem.notLoaded);
  }

  Future<void> remove() async {
    final response = await _send('DELETE', _path);
    // Already gone is as good as removed.
    if (response.statusCode == 404) return;
    if (response.statusCode == 400 && await current() == null) return;
    _check(response);
  }

  Future<List<Object?>> _states() async {
    final response = await _send('GET', '/api/states');
    _check(response);
    final json = _decode(response);
    if (json is! List) {
      throw const LightSetupException(LightSetupProblem.notSupported);
    }
    return json;
  }

  /// Room names only help to recognise a light, so failing is fine.
  Future<Map<String, Object?>> _areaNames() async {
    try {
      final response = await _send('POST', '/api/template', {
        'template': _areas,
      });
      if (response.statusCode != 200) return const {};
      final json = _decode(response);
      return json is Map ? json.cast<String, Object?>() : const {};
    } on LightSetupException {
      return const {};
    }
  }

  Object? _decode(http.Response response) {
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const LightSetupException(LightSetupProblem.notSupported);
    }
  }

  Future<http.Response> _send(
    String method,
    String path, [
    JsonMap? body,
  ]) async {
    try {
      final request = http.Request(method, config.baseUri.resolve(path))
        ..headers['authorization'] = 'Bearer ${config.token.trim()}';
      if (body != null) {
        request.headers['content-type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      return await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 10));
    } on Exception catch (error) {
      throw LightSetupException(LightSetupProblem.unreachable, '$error');
    }
  }

  void _check(http.Response response) {
    final status = response.statusCode;
    if (status >= 200 && status < 300) return;
    if (status == 401) {
      // Home Assistant also answers 401 when the account is no admin.
      throw const LightSetupException(LightSetupProblem.badToken);
    }
    if (status == 403) {
      throw const LightSetupException(LightSetupProblem.noAdmin);
    }
    if (status == 404) {
      throw const LightSetupException(LightSetupProblem.notSupported);
    }
    var detail = 'HTTP $status';
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      if (json is Map && json['message'] is String) {
        detail = json['message'] as String;
      }
    } on FormatException {
      // The status says enough.
    }
    throw LightSetupException(LightSetupProblem.refused, detail);
  }

  void close() => _client.close();
}
