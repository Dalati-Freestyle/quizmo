/// Frames of a video template for an animated meme export (#147). Only
/// browsers can decode a video into pictures without a native codec; apps
/// get `null` and save the poster as a still picture instead.
library;

export 'meme_video_frames_stub.dart'
    if (dart.library.js_interop) 'meme_video_frames_web.dart';
