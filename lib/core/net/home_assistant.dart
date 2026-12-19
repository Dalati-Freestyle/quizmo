/// Sends quiz events to Home Assistant (#111) through its REST API
/// (`POST /api/events/<type>` with a long-lived access token). Only the host
/// device talks to Home Assistant, in the LAN; players, TVs and the internet
/// relay never do.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/models.dart';

/// Where and how to reach Home Assistant.
final class HomeAssistantConfig {
  const HomeAssistantConfig({
    required this.baseUri,
    required this.token,
    this.enabled = true,
  });

  final Uri baseUri;
  final String token;
  final bool enabled;

  bool get isUsable =>
      enabled &&
      token.trim().isNotEmpty &&
      (baseUri.scheme == 'http' || baseUri.scheme == 'https') &&
      baseUri.host.isNotEmpty;
}

/// Fire and forget: events never block the game. They are sent one after the
/// other with a small gap (Zigbee and Hue dislike bursts); when too many
/// queue up, the oldest are dropped.
final class HomeAssistantSender {
  HomeAssistantSender(
    this.config, {
    http.Client? client,
    this.onError,
    this.gap = const Duration(milliseconds: 120),
  }) : _client = client ?? http.Client();

  final HomeAssistantConfig config;
  final http.Client _client;
  final void Function(String message)? onError;
  final Duration gap;

  static const maxQueue = 20;
  final List<QuizmoEvent> _queue = [];
  bool _sending = false;
  bool _closed = false;

  /// Queues [event].
  void send(QuizmoEvent event) {
    if (_closed || !config.isUsable) return;
    _queue.add(event);
    if (_queue.length > maxQueue) _queue.removeAt(0);
    if (!_sending) unawaited(_drain());
  }

  /// Sends [event] now and reports whether Home Assistant accepted it.
  Future<String?> test(QuizmoEvent event) async {
    try {
      final response = await _post(event).timeout(const Duration(seconds: 5));
      return response.statusCode >= 200 && response.statusCode < 300
          ? null
          : 'HTTP ${response.statusCode}';
    } on Object catch (error) {
      return '$error';
    }
  }

  Future<http.Response> _post(QuizmoEvent event) => _client.post(
    config.baseUri.resolve('/api/events/${event.type}'),
    headers: {
      'authorization': 'Bearer ${config.token.trim()}',
      'content-type': 'application/json',
    },
    body: jsonEncode(event.data),
  );

  Future<void> _drain() async {
    _sending = true;
    while (_queue.isNotEmpty && !_closed) {
      final event = _queue.removeAt(0);
      try {
        final response = await _post(event).timeout(const Duration(seconds: 3));
        if (response.statusCode >= 300) {
          onError?.call('Home Assistant: HTTP ${response.statusCode}');
        }
      } on Object catch (error) {
        onError?.call('Home Assistant: $error');
      }
      await Future<void>.delayed(gap);
    }
    _sending = false;
  }

  /// Drops what still waits, sends [event] as the last one and closes.
  Future<void> closeWith(QuizmoEvent event) async {
    if (_closed) return;
    _closed = true;
    _queue.clear();
    if (config.isUsable) await test(event);
    _client.close();
  }

  void close() {
    _closed = true;
    _queue.clear();
    _client.close();
  }
}
