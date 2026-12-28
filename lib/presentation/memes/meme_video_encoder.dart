/// Moving memes as H.264 videos with the codecs of the device, no library of
/// our own: Windows through Media Foundation, Android through MediaCodec,
/// browsers through WebCodecs (only on secure pages: a player page that a host
/// serves as `http://192.168…` has none). Elsewhere GIF stays.
library;

import 'meme_video_encoder_io.dart'
    if (dart.library.js_interop) 'meme_video_encoder_web.dart';
import 'meme_video_encoder_types.dart';

export 'meme_video_encoder_types.dart';

/// The encoder of this device; tests put their own here.
MemeVideoEncoder memeVideoEncoder = const DeviceMemeVideoEncoder();
