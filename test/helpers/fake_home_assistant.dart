/// A Home Assistant with a few lights that keeps automations like the real one.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FakeHomeAssistant {
  Map<String, Object?>? automation;
  final List<String> events = [];
  final List<String> calls = [];

  /// Answers every request with this status instead.
  int? failWith;
  bool takesAutomations = true;
  bool loadsAutomations = true;
  String automationState = 'on';

  Map<String, Object?> _light(
    String id,
    String name,
    List<String> modes, {
    String state = 'off',
  }) => {
    'entity_id': id,
    'state': state,
    'attributes': {'friendly_name': name, 'supported_color_modes': modes},
  };

  late final MockClient client = MockClient((request) async {
    final path = request.url.path;
    calls.add('${request.method} $path');
    http.Response json(Object? value, [int status = 200]) =>
        http.Response.bytes(utf8.encode(jsonEncode(value)), status);
    if (failWith case final status?) return json({'message': 'no'}, status);
    if (request.headers['authorization'] != 'Bearer secret') {
      return http.Response('401: Unauthorized', 401);
    }
    if (path.startsWith('/api/events/')) {
      events.add(path.split('/').last);
      return json({'message': 'fired'});
    }
    if (path == '/api/template') {
      return json({'light.sofa': 'Wohnzimmer', 'light.oven': 'Küche'});
    }
    if (path == '/api/services/automation/turn_on') {
      automationState = 'on';
      return json(<Object?>[]);
    }
    if (path == '/api/states') {
      return json([
        {
          'entity_id': 'sensor.x',
          'state': '1',
          'attributes': <String, Object?>{},
        },
        _light('light.lamp', 'Lampe', ['brightness'], state: 'unavailable'),
        _light('light.sofa', 'Sofa', ['color_temp', 'xy']),
        _light('light.oven', 'Herd', ['color_temp']),
        _light('light.plug', 'Stecker', ['onoff']),
        if (automation != null && loadsAutomations)
          {
            'entity_id': 'automation.quizmo_lichter',
            'state': automationState,
            'attributes': {'id': 'quizmo_lights'},
          },
      ]);
    }
    if (path == '/api/config/automation/config/quizmo_lights' &&
        takesAutomations) {
      switch (request.method) {
        case 'GET' when automation != null:
          return json(automation);
        case 'POST':
          // Home Assistant puts the id in front and reorders the keys.
          final sent = jsonDecode(request.body) as Map<String, Object?>;
          automation = {
            'id': 'quizmo_lights',
            for (final key in sent.keys.toList().reversed) key: sent[key],
          };
          return json({'result': 'ok'});
        case 'DELETE' when automation != null:
          automation = null;
          return json({'result': 'ok'});
      }
    }
    return json({'message': 'Resource not found'}, 404);
  });
}
