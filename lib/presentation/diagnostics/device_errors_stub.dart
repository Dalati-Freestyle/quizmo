import 'package:flutter/foundation.dart';

import '../../core/diagnostics/diagnostic_log.dart';

/// Name of the operating system.
String devicePlatform() => defaultTargetPlatform.name;

/// Only a browser page has errors outside of Flutter.
void listenForPageErrors(DiagnosticLog log) {}
