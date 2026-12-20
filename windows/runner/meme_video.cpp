// Moving memes as MP4 files (H.264, no sound), called from Dart through FFI.
//
// Windows brings decoder and encoder (Media Foundation); one picture is held
// at a time. A video template is read, cut, scaled, covered with the texts
// and written in one go (QuizmoMemeVideo); the frames of GIF and WebP
// templates come finished from Dart, one by one (QuizmoVideoOpen, -Add,
// -Close).

#include "video_reader.h"

#include <codecapi.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <memory>
#include <new>
#include <vector>

using Microsoft::WRL::ComPtr;

namespace {

// 0 to 100, the encoder's own scale.
constexpr UINT32 kQuality = 70;

constexpr LONGLONG kSecond = 10000000;  // Media Foundation counts 100 ns.

class VideoWriter {
 public:
  bool Open(const wchar_t* target, UINT32 width, UINT32 height, double fps) {
    if (width < 2 || height < 2 || width % 2 != 0 || height % 2 != 0) {
      return false;
    }
    width_ = width;
    height_ = height;
    const UINT32 rate =
        static_cast<UINT32>(std::lround(std::clamp(fps, 1.0, 120.0) * 1000));
    if (FAILED(
            MFCreateSinkWriterFromURL(target, nullptr, nullptr, &writer_))) {
      return false;
    }
    ComPtr<IMFMediaType> output;
    ComPtr<IMFMediaType> input;
    if (!Describe(MFVideoFormat_H264, rate, &output) ||
        !Describe(MFVideoFormat_NV12, rate, &input)) {
      return false;
    }
    // Only a hint: the quality below decides.
    const double bits = 0.1 * width * height * rate / 1000;
    if (FAILED(output->SetUINT32(
            MF_MT_AVG_BITRATE,
            static_cast<UINT32>(std::clamp(bits, 300000.0, 8000000.0)))) ||
        FAILED(output->SetUINT32(MF_MT_MPEG2_PROFILE,
                                 eAVEncH264VProfile_High)) ||
        FAILED(writer_->AddStream(output.Get(), &stream_))) {
      return false;
    }
    ComPtr<IMFAttributes> settings;
    if (FAILED(MFCreateAttributes(&settings, 2)) ||
        FAILED(settings->SetUINT32(CODECAPI_AVEncCommonRateControlMode,
                                   eAVEncCommonRateControlMode_Quality)) ||
        FAILED(settings->SetUINT32(CODECAPI_AVEncCommonQuality, kQuality))) {
      return false;
    }
    return SUCCEEDED(writer_->SetInputMediaType(stream_, input.Get(),
                                                settings.Get())) &&
           SUCCEEDED(writer_->BeginWriting());
  }

  // Adds an opaque RGBA picture of the size of the video.
  bool Add(const uint8_t* rgba, LONGLONG time, LONGLONG duration) {
    const DWORD size = width_ * height_ * 3 / 2;
    ComPtr<IMFMediaBuffer> buffer;
    ComPtr<IMFSample> sample;
    BYTE* out = nullptr;
    if (FAILED(MFCreateMemoryBuffer(size, &buffer)) ||
        FAILED(buffer->Lock(&out, nullptr, nullptr))) {
      return false;
    }
    ToNv12(rgba, out);
    buffer->Unlock();
    return SUCCEEDED(buffer->SetCurrentLength(size)) &&
           SUCCEEDED(MFCreateSample(&sample)) &&
           SUCCEEDED(sample->AddBuffer(buffer.Get())) &&
           SUCCEEDED(sample->SetSampleTime(time)) &&
           SUCCEEDED(sample->SetSampleDuration(duration)) &&
           SUCCEEDED(writer_->WriteSample(stream_, sample.Get()));
  }

  bool Finish() { return SUCCEEDED(writer_->Finalize()); }

 private:
  bool Describe(const GUID& format, UINT32 rate, ComPtr<IMFMediaType>* out) {
    ComPtr<IMFMediaType> type;
    if (FAILED(MFCreateMediaType(&type)) ||
        FAILED(type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video)) ||
        FAILED(type->SetGUID(MF_MT_SUBTYPE, format)) ||
        FAILED(type->SetUINT32(MF_MT_INTERLACE_MODE,
                               MFVideoInterlace_Progressive)) ||
        FAILED(type->SetUINT32(MF_MT_YUV_MATRIX,
                               MFVideoTransferMatrix_BT709)) ||
        FAILED(type->SetUINT32(MF_MT_VIDEO_PRIMARIES,
                               MFVideoPrimaries_BT709)) ||
        FAILED(type->SetUINT32(MF_MT_TRANSFER_FUNCTION,
                               MFVideoTransFunc_709)) ||
        FAILED(type->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE,
                               MFNominalRange_16_235)) ||
        FAILED(MFSetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, width_,
                                  height_)) ||
        FAILED(MFSetAttributeRatio(type.Get(), MF_MT_FRAME_RATE, rate,
                                   1000)) ||
        FAILED(MFSetAttributeRatio(type.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1,
                                   1))) {
      return false;
    }
    *out = type;
    return true;
  }

  // BT.709, limited range, as the types say.
  void ToNv12(const uint8_t* rgba, uint8_t* out) const {
    const size_t pitch = static_cast<size_t>(width_) * 4;
    uint8_t* luma = out;
    uint8_t* chroma = out + static_cast<size_t>(width_) * height_;
    for (UINT32 y = 0; y < height_; y++) {
      const uint8_t* p = rgba + pitch * y;
      for (UINT32 x = 0; x < width_; x++, p += 4) {
        *luma++ = static_cast<uint8_t>(
            (11966 * p[0] + 40254 * p[1] + 4064 * p[2] + (16 << 16) + 32768) >>
            16);
      }
    }
    for (UINT32 y = 0; y < height_; y += 2) {
      const uint8_t* p = rgba + pitch * y;
      const uint8_t* q = p + pitch;
      for (UINT32 x = 0; x < width_; x += 2, p += 8, q += 8) {
        const int r = p[0] + p[4] + q[0] + q[4];
        const int g = p[1] + p[5] + q[1] + q[5];
        const int b = p[2] + p[6] + q[2] + q[6];
        *chroma++ = static_cast<uint8_t>(
            (-6596 * r - 22189 * g + 28785 * b + (512 << 16) + 131072) >> 18);
        *chroma++ = static_cast<uint8_t>(
            (28785 * r - 26145 * g - 2640 * b + (512 << 16) + 131072) >> 18);
      }
    }
  }

  ComPtr<IMFSinkWriter> writer_;
  DWORD stream_ = 0;
  UINT32 width_ = 0;
  UINT32 height_ = 0;
};

// Which source pixels make up one target pixel, and how much of each.
struct Share {
  size_t first = 0;
  std::vector<uint32_t> weights;  // Sum: 4096.
};

// Maps the part [start, start + length) of `from` pixels onto `to` pixels:
// an average when scaling down, a blend of neighbours when scaling up.
std::vector<Share> Shares(size_t from, double start, double length, size_t to) {
  std::vector<Share> shares(to);
  const double step = length / static_cast<double>(to);
  const double reach = std::max(1.0, step) / 2;
  const double last = static_cast<double>(from - 1);
  for (size_t i = 0; i < to; i++) {
    const double centre = start + (static_cast<double>(i) + 0.5) * step;
    const double begin = centre - reach;
    const double end = centre + reach;
    const double low = std::clamp(std::floor(begin + 1e-6), 0.0, last);
    const double high = std::clamp(std::ceil(end - 1e-6) - 1, low, last);
    Share& share = shares[i];
    share.first = static_cast<size_t>(low);
    const size_t count = static_cast<size_t>(high - low) + 1;
    std::vector<double> parts(count);
    double sum = 0;
    for (size_t k = 0; k < count; k++) {
      const double pixel = low + static_cast<double>(k);
      parts[k] =
          std::max(0.0, std::min(end, pixel + 1) - std::max(begin, pixel));
      sum += parts[k];
    }
    if (sum <= 0) {
      parts[0] = sum = 1;
    }
    uint32_t given = 0;
    size_t largest = 0;
    share.weights.resize(count);
    for (size_t k = 0; k < count; k++) {
      share.weights[k] =
          static_cast<uint32_t>(std::lround(parts[k] / sum * 4096));
      given += share.weights[k];
      if (parts[k] > parts[largest]) largest = k;
    }
    share.weights[largest] += 4096 - given;
  }
  return shares;
}

struct Job {
  UINT32 width;
  UINT32 height;
  // The shown part of the upright picture, as shares of it.
  double left;
  double top;
  double right;
  double bottom;
  // Clockwise turn that makes the stored picture upright.
  int rotation;
  // The texts: premultiplied RGBA of the size of the video.
  const uint8_t* overlay;
};

// Turns, cuts and scales decoded pictures and lays the texts over them.
class Composer {
 public:
  explicit Composer(const Job& job)
      : job_(job), out_(static_cast<size_t>(job.width) * job.height * 4) {}

  const uint8_t* Compose(IMFSample* sample, const VideoPicture& from) {
    ComPtr<IMFMediaBuffer> buffer;
    if (FAILED(sample->ConvertToContiguousBuffer(&buffer))) return nullptr;
    BYTE* data = nullptr;
    DWORD length = 0;
    if (FAILED(buffer->Lock(&data, nullptr, &length))) return nullptr;
    const size_t pitch = static_cast<size_t>(std::abs(from.stride));
    const bool fits = pitch >= static_cast<size_t>(from.width) * 4 &&
                      length >= pitch * from.height;
    if (fits) Copy(data, pitch, from);
    buffer->Unlock();
    if (!fits) return nullptr;
    Scale();
    Cover();
    return out_.data();
  }

 private:
  // The visible part, upright, as RGB.
  void Copy(const BYTE* data, size_t pitch, const VideoPicture& from) {
    const size_t w = from.visible_width;
    const size_t h = from.visible_height;
    const bool turned = job_.rotation == 90 || job_.rotation == 270;
    const size_t width = turned ? h : w;
    const size_t height = turned ? w : h;
    if (width != width_ || height != height_) {
      width_ = width;
      height_ = height;
      upright_.resize(width * height * 3);
      across_ = Shares(width, job_.left * static_cast<double>(width),
                       (job_.right - job_.left) * static_cast<double>(width),
                       job_.width);
      down_ = Shares(height, job_.top * static_cast<double>(height),
                     (job_.bottom - job_.top) * static_cast<double>(height),
                     job_.height);
    }
    for (size_t y = 0; y < h; y++) {
      const size_t row = from.top + y;
      const BYTE* pixel =
          data + pitch * (from.stride < 0 ? from.height - 1 - row : row) +
          static_cast<size_t>(from.left) * 4;
      for (size_t x = 0; x < w; x++, pixel += 4) {
        size_t at = 0;
        switch (job_.rotation) {
          case 90:
            at = x * width + (h - 1 - y);
            break;
          case 180:
            at = (h - 1 - y) * width + (w - 1 - x);
            break;
          case 270:
            at = (w - 1 - x) * width + y;
            break;
          default:
            at = y * width + x;
        }
        uint8_t* target = upright_.data() + at * 3;
        target[0] = pixel[2];
        target[1] = pixel[1];
        target[2] = pixel[0];
      }
    }
  }

  // Across first, only the rows the part needs, then down.
  void Scale() {
    const size_t first = down_.front().first;
    const size_t end = down_.back().first + down_.back().weights.size();
    const size_t stride = static_cast<size_t>(job_.width) * 3;
    rows_.resize((end - first) * stride);
    uint16_t* row = rows_.data();
    for (size_t y = first; y < end; y++) {
      const uint8_t* line = upright_.data() + y * width_ * 3;
      for (const Share& share : across_) {
        uint32_t r = 0, g = 0, b = 0;
        const uint8_t* pixel = line + share.first * 3;
        for (const uint32_t weight : share.weights) {
          r += weight * pixel[0];
          g += weight * pixel[1];
          b += weight * pixel[2];
          pixel += 3;
        }
        *row++ = static_cast<uint16_t>(r >> 4);
        *row++ = static_cast<uint16_t>(g >> 4);
        *row++ = static_cast<uint16_t>(b >> 4);
      }
    }
    uint8_t* target = out_.data();
    for (const Share& share : down_) {
      const uint16_t* column = rows_.data() + (share.first - first) * stride;
      for (UINT32 x = 0; x < job_.width; x++, column += 3) {
        uint32_t r = 0, g = 0, b = 0;
        const uint16_t* pixel = column;
        for (const uint32_t weight : share.weights) {
          r += weight * pixel[0];
          g += weight * pixel[1];
          b += weight * pixel[2];
          pixel += stride;
        }
        *target++ = static_cast<uint8_t>((r + 524288) >> 20);
        *target++ = static_cast<uint8_t>((g + 524288) >> 20);
        *target++ = static_cast<uint8_t>((b + 524288) >> 20);
        *target++ = 255;
      }
    }
  }

  void Cover() {
    const uint8_t* text = job_.overlay;
    uint8_t* target = out_.data();
    for (size_t i = 0; i < out_.size(); i += 4) {
      const uint32_t rest = 255u - text[i + 3];
      if (rest == 255) continue;
      for (size_t c = 0; c < 3; c++) {
        target[i + c] = static_cast<uint8_t>(
            std::min(255u, text[i + c] + (target[i + c] * rest + 127) / 255));
      }
    }
  }

  const Job job_;
  size_t width_ = 0;
  size_t height_ = 0;
  std::vector<uint8_t> upright_;
  std::vector<Share> across_;
  std::vector<Share> down_;
  std::vector<uint16_t> rows_;
  std::vector<uint8_t> out_;
};

int32_t Transcode(const wchar_t* source, const wchar_t* target, const Job& job,
                  double fps, int32_t max_ms) {
  ComPtr<IMFSourceReader> reader;
  if (FAILED(OpenVideo(source, &reader))) return -1;
  VideoPicture format;
  if (!ReadVideoFormat(reader.Get(), &format)) return -2;
  VideoWriter writer;
  if (!writer.Open(target, job.width, job.height, fps)) return -3;
  Composer composer(job);
  const DWORD stream = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
  const LONGLONG usual =
      std::llround(static_cast<double>(kSecond) / std::clamp(fps, 1.0, 120.0));
  const LONGLONG limit = static_cast<LONGLONG>(max_ms) * 10000;
  LONGLONG first = -1;
  int32_t count = 0;
  while (true) {
    DWORD flags = 0;
    LONGLONG time = 0;
    ComPtr<IMFSample> sample;
    // Half a video is no meme: any error gives up.
    if (FAILED(reader->ReadSample(stream, 0, nullptr, &flags, &time,
                                  &sample)) ||
        (flags & MF_SOURCE_READERF_ERROR)) {
      return -4;
    }
    if ((flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) &&
        !ReadVideoFormat(reader.Get(), &format)) {
      return -4;
    }
    if (sample) {
      if (first < 0) first = time;
      time -= first;
      if (time >= limit) break;
      LONGLONG duration = 0;
      if (FAILED(sample->GetSampleDuration(&duration)) || duration <= 0) {
        duration = usual;
      }
      const uint8_t* picture = composer.Compose(sample.Get(), format);
      if (picture == nullptr) return -5;
      if (!writer.Add(picture, time, duration)) return -6;
      count++;
    }
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
  }
  if (count == 0) return -7;
  return writer.Finish() ? count : -8;
}

}  // namespace

// Writes the video at `source` with the texts to `target` (MP4) and returns
// its number of frames, or a negative number when that is not possible.
extern "C" __declspec(dllexport) int32_t QuizmoMemeVideo(
    const wchar_t* source, const wchar_t* target, const uint8_t* overlay,
    int32_t width, int32_t height, double left, double top, double right,
    double bottom, int32_t rotation, double fps, int32_t max_ms) {
  if (width < 2 || height < 2 || max_ms <= 0 || !(fps > 0) ||
      !(left >= 0 && top >= 0 && right <= 1 && bottom <= 1) ||
      !(left < right && top < bottom)) {
    return -10;
  }
  const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  int32_t count = -11;
  if (SUCCEEDED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) {
    const Job job = {static_cast<UINT32>(width),
                     static_cast<UINT32>(height),
                     left,
                     top,
                     right,
                     bottom,
                     rotation,
                     overlay};
    count = Transcode(source, target, job, fps, max_ms);
    MFShutdown();
  }
  if (SUCCEEDED(com)) CoUninitialize();
  return count;
}

// Starts an MP4 at `target`; `nullptr` when Windows cannot encode it. Every
// video opened must be closed.
extern "C" __declspec(dllexport) void* QuizmoVideoOpen(const wchar_t* target,
                                                       int32_t width,
                                                       int32_t height,
                                                       double fps) {
  if (width < 2 || height < 2 || !(fps > 0)) return nullptr;
  if (FAILED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) return nullptr;
  std::unique_ptr<VideoWriter> writer(new (std::nothrow) VideoWriter());
  if (writer && writer->Open(target, static_cast<UINT32>(width),
                             static_cast<UINT32>(height), fps)) {
    return writer.release();
  }
  writer.reset();
  MFShutdown();
  return nullptr;
}

// Adds an opaque RGBA picture; times in microseconds. 1 when it was taken.
extern "C" __declspec(dllexport) int32_t QuizmoVideoAdd(void* video,
                                                        const uint8_t* rgba,
                                                        int64_t time,
                                                        int64_t duration) {
  return static_cast<VideoWriter*>(video)->Add(rgba, time * 10, duration * 10)
             ? 1
             : 0;
}

// Ends the video; with `keep` the file is completed. 1 when it was.
extern "C" __declspec(dllexport) int32_t QuizmoVideoClose(void* video,
                                                          int32_t keep) {
  std::unique_ptr<VideoWriter> writer(static_cast<VideoWriter*>(video));
  const bool done = keep != 0 && writer->Finish();
  writer.reset();
  MFShutdown();
  return done ? 1 : 0;
}
