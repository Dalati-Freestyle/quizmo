/// Live scanning in browsers.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

/// Whether `openLiveCamera` is worth a try: on phones and tablets, and only on
/// secure pages (HTTPS).
bool get offersLiveCamera => switch (defaultTargetPlatform) {
  TargetPlatform.android || TargetPlatform.iOS => _mayUseCamera(),
  _ => false,
};

bool _mayUseCamera() {
  try {
    if (!web.window.isSecureContext) return false;
    if (!web.window.navigator.hasProperty('mediaDevices'.toJS).toDart) {
      return false;
    }
    // The proxy of a server may forbid the camera (`Permissions-Policy`).
    // Only Chromium tells; elsewhere opening the camera fails and says so.
    if (!web.document.hasProperty('featurePolicy'.toJS).toDart) return true;
    return web.document
        .getProperty<JSObject>('featurePolicy'.toJS)
        .callMethod<JSBoolean>('allowsFeature'.toJS, 'camera'.toJS)
        .toDart;
  } on Object {
    return false;
  }
}
