/// Frames of a video template for an animated meme export (#147, #217):
/// browsers draw them into a canvas, Windows reads them with Media
/// Foundation, Android with its media retriever. Elsewhere there are none and
/// the poster is saved as a still picture instead.
library;

export 'meme_video_frames_types.dart';
export 'meme_video_frames_io.dart'
    if (dart.library.js_interop) 'meme_video_frames_web.dart';
