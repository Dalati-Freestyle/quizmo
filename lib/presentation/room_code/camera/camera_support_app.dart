/// Live scanning in the installed apps: Android only.
library;

import 'dart:io';

/// Whether `openLiveCamera` is worth a try.
bool get offersLiveCamera => Platform.isAndroid;
