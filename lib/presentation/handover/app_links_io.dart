import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('quizmo/links');

/// Calls [onLink] for the link that started the app and for every later one.
void listenForAppLinks(void Function(String link) onLink) {
  if (!Platform.isAndroid) return;
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'link' && call.arguments is String) {
      onLink(call.arguments as String);
    }
  });
  unawaited(
    _channel.invokeMethod<String>('take').then<void>((link) {
      if (link != null) onLink(link);
    }, onError: (Object _) {}),
  );
}
