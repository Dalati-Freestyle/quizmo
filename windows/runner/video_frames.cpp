// Frames of a video template for an animated meme export (#217), called from
// Dart through FFI in a background isolate.
//
// Decodes with Media Foundation, the same codecs the video player uses, and
// writes the scaled frames as raw RGBA one after the other into a file, so
// they never travel through a method channel.

#include <windows.h>

#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <propvarutil.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

using Microsoft::WRL::ComPtr;

namespace {

struct Picture {
  UINT32 width = 0;
  UINT32 height = 0;
  LONG stride = 0;
  // The visible part; decoders pad the picture to whole blocks.
  UINT32 left = 0;
  UINT32 top = 0;
  UINT32 visible_width = 0;
  UINT32 visible_height = 0;
};

bool ReadFormat(IMFSourceReader* reader, Picture* picture) {
  ComPtr<IMFMediaType> type;
  const DWORD stream = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
  if (FAILED(reader->GetCurrentMediaType(stream, &type))) return false;
  if (FAILED(MFGetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, &picture->width,
                                &picture->height))) {
    return false;
  }
  if (picture->width == 0 || picture->height == 0) return false;
  UINT32 stride = 0;
  picture->stride =
      SUCCEEDED(type->GetUINT32(MF_MT_DEFAULT_STRIDE, &stride)) && stride != 0
          ? static_cast<LONG>(static_cast<INT32>(stride))
          : static_cast<LONG>(picture->width * 4);
  picture->left = picture->top = 0;
  picture->visible_width = picture->width;
  picture->visible_height = picture->height;
  MFVideoArea area = {};
  if (SUCCEEDED(type->GetBlob(MF_MT_MINIMUM_DISPLAY_APERTURE,
                              reinterpret_cast<UINT8*>(&area), sizeof(area),
                              nullptr)) &&
      area.Area.cx > 0 && area.Area.cy > 0 && area.OffsetX.value >= 0 &&
      area.OffsetY.value >= 0 &&
      area.OffsetX.value + static_cast<UINT32>(area.Area.cx) <=
          picture->width &&
      area.OffsetY.value + static_cast<UINT32>(area.Area.cy) <=
          picture->height) {
    picture->left = area.OffsetX.value;
    picture->top = area.OffsetY.value;
    picture->visible_width = area.Area.cx;
    picture->visible_height = area.Area.cy;
  }
  return true;
}

// Averages the source pixels below every target pixel: BGRX to opaque RGBA.
bool Scale(IMFSample* sample, const Picture& from, UINT32 width, UINT32 height,
           std::vector<uint8_t>* out) {
  ComPtr<IMFMediaBuffer> buffer;
  if (FAILED(sample->ConvertToContiguousBuffer(&buffer))) return false;
  BYTE* data = nullptr;
  DWORD length = 0;
  if (FAILED(buffer->Lock(&data, nullptr, &length))) return false;
  const size_t pitch = static_cast<size_t>(std::abs(from.stride));
  const bool fits = pitch >= static_cast<size_t>(from.width) * 4 &&
                    length >= pitch * from.height;
  if (fits) {
    // A negative stride stores the picture bottom up.
    const bool flipped = from.stride < 0;
    uint8_t* target = out->data();
    for (UINT32 y = 0; y < height; y++) {
      const UINT32 y0 = static_cast<UINT32>(
          static_cast<uint64_t>(y) * from.visible_height / height);
      const UINT32 y1 = std::max(
          y0 + 1, static_cast<UINT32>(static_cast<uint64_t>(y + 1) *
                                      from.visible_height / height));
      for (UINT32 x = 0; x < width; x++) {
        const UINT32 x0 = static_cast<UINT32>(
            static_cast<uint64_t>(x) * from.visible_width / width);
        const UINT32 x1 = std::max(
            x0 + 1, static_cast<UINT32>(static_cast<uint64_t>(x + 1) *
                                        from.visible_width / width));
        uint32_t b = 0, g = 0, r = 0, n = 0;
        for (UINT32 sy = y0; sy < y1; sy++) {
          const UINT32 row = from.top + sy;
          const BYTE* line =
              data + pitch * (flipped ? from.height - 1 - row : row);
          for (UINT32 sx = x0; sx < x1; sx++) {
            const BYTE* pixel = line + static_cast<size_t>(from.left + sx) * 4;
            b += pixel[0];
            g += pixel[1];
            r += pixel[2];
            n++;
          }
        }
        *target++ = static_cast<uint8_t>(r / n);
        *target++ = static_cast<uint8_t>(g / n);
        *target++ = static_cast<uint8_t>(b / n);
        *target++ = 255;
      }
    }
  }
  buffer->Unlock();
  return fits;
}

int32_t Capture(const wchar_t* source, FILE* out, int32_t max_side, int32_t fps,
                int32_t max_ms, int32_t* out_width, int32_t* out_height) {
  ComPtr<IMFAttributes> attributes;
  ComPtr<IMFSourceReader> reader;
  if (FAILED(MFCreateAttributes(&attributes, 1)) ||
      FAILED(attributes->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING,
                                   TRUE)) ||
      FAILED(MFCreateSourceReaderFromURL(source, attributes.Get(), &reader))) {
    return -1;
  }
  const DWORD stream = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
  reader->SetStreamSelection(
      static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS), FALSE);
  reader->SetStreamSelection(stream, TRUE);
  ComPtr<IMFMediaType> wanted;
  if (FAILED(MFCreateMediaType(&wanted)) ||
      FAILED(wanted->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video)) ||
      FAILED(wanted->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32)) ||
      FAILED(reader->SetCurrentMediaType(stream, nullptr, wanted.Get()))) {
    return -2;
  }
  Picture format;
  if (!ReadFormat(reader.Get(), &format)) return -3;
  const double scale =
      std::min(1.0, static_cast<double>(max_side) /
                        std::max(format.visible_width, format.visible_height));
  const UINT32 width = std::max<UINT32>(
      1, static_cast<UINT32>(std::lround(format.visible_width * scale)));
  const UINT32 height = std::max<UINT32>(
      1, static_cast<UINT32>(std::lround(format.visible_height * scale)));
  *out_width = static_cast<int32_t>(width);
  *out_height = static_cast<int32_t>(height);

  std::vector<uint8_t> frame(static_cast<size_t>(width) * height * 4);
  const LONGLONG step = 10000000LL / fps;
  const LONGLONG limit = static_cast<LONGLONG>(max_ms) * 10000;
  LONGLONG first = -1;
  LONGLONG next = 0;
  int32_t count = 0;
  while (next < limit) {
    DWORD flags = 0;
    LONGLONG time = 0;
    ComPtr<IMFSample> sample;
    if (FAILED(reader->ReadSample(stream, 0, nullptr, &flags, &time,
                                  &sample)) ||
        (flags & MF_SOURCE_READERF_ERROR)) {
      break;
    }
    if ((flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) &&
        !ReadFormat(reader.Get(), &format)) {
      break;
    }
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    if (!sample) continue;
    if (first < 0) first = time;
    time -= first;
    if (time < next) continue;
    if (!Scale(sample.Get(), format, width, height, &frame)) return -4;
    // A slow video repeats its picture, so the speed stays right.
    while (next <= time && next < limit) {
      if (fwrite(frame.data(), 1, frame.size(), out) != frame.size()) return -5;
      count++;
      next += step;
    }
  }
  return count;
}

}  // namespace

// Writes the frames of the video at `source` to `target` and returns how many
// there are, or a negative number when the video cannot be read.
extern "C" __declspec(dllexport) int32_t QuizmoVideoFrames(
    const wchar_t* source, const wchar_t* target, int32_t max_side, int32_t fps,
    int32_t max_ms, int32_t* width, int32_t* height) {
  if (max_side <= 0 || fps <= 0 || max_ms <= 0) return -10;
  const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  int32_t count = -11;
  if (SUCCEEDED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) {
    FILE* out = nullptr;
    if (_wfopen_s(&out, target, L"wb") == 0 && out != nullptr) {
      count = Capture(source, out, max_side, fps, max_ms, width, height);
      if (fclose(out) != 0 && count > 0) count = -5;
    }
    MFShutdown();
  }
  if (SUCCEEDED(com)) CoUninitialize();
  return count;
}
