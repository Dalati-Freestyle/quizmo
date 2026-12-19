/// Plays the short sounds of the game on this device. Resolved through
/// conditional exports (Rule 4): Web Audio in browsers, just_audio in the apps.
library;

import 'sound_output_app.dart'
    if (dart.library.js_interop) 'sound_output_web.dart';
import 'sound_output_base.dart';

export 'sound_output_base.dart';

/// The sound of this device.
SoundOutput openSoundOutput() =>
    // ignore: invalid_use_of_visible_for_testing_member
    (soundOutputOverride ?? createSoundOutput)();
