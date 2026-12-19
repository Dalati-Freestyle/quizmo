/// No disk cache where there is no storage.
library;

import '../../core/net/meme_lan_store.dart';

/// Most bytes the cache keeps.
const int memePictureDiskBytes = 1536 * 1024 * 1024;

/// The disk cache of this device, or `null`.
MemePictureDisk? createMemePictureDisk() => null;

/// Makes the numbers of the picture source readable for measurements.
void publishMemeStats(String json) {}
