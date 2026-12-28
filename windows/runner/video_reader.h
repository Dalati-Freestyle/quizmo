// What the GIF export (video_frames.cpp) and the MP4 export (meme_video.cpp)
// of memes share: reading a video with Media Foundation as RGB pictures.

#ifndef RUNNER_VIDEO_READER_H_
#define RUNNER_VIDEO_READER_H_

#include <windows.h>

#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wrl/client.h>

struct VideoPicture {
  UINT32 width = 0;
  UINT32 height = 0;
  // Negative when the picture is stored bottom up.
  LONG stride = 0;
  // The visible part; decoders pad the picture to whole blocks.
  UINT32 left = 0;
  UINT32 top = 0;
  UINT32 visible_width = 0;
  UINT32 visible_height = 0;
};

// Opens the video track of the file at `source` as BGRX pictures.
HRESULT OpenVideo(const wchar_t* source,
                  Microsoft::WRL::ComPtr<IMFSourceReader>* reader);

// The format of the pictures `reader` gives now.
bool ReadVideoFormat(IMFSourceReader* reader, VideoPicture* picture);

#endif  // RUNNER_VIDEO_READER_H_
