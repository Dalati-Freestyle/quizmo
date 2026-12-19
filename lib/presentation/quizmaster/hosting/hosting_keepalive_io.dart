/// Android: a foreground service while a room is open (#211).
library;

import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('quizmo/system');

/// Called when the room opened; failures only cost the background guarantee.
Future<void> hostingStarted({
  required String title,
  required String text,
}) async {
  if (!Platform.isAndroid) return;
  try {
    await _channel.invokeMethod<bool>('hostingStarted', {
      'title': title,
      'text': text,
    });
  } on Object {
    // The game still runs while the app stays in front.
  }
}

/// Called when the room closed.
Future<void> hostingStopped() async {
  if (!Platform.isAndroid) return;
  try {
    await _channel.invokeMethod<bool>('hostingStopped');
  } on Object {
    // Nothing was running.
  }
}
