#include "video_reader.h"

using Microsoft::WRL::ComPtr;

HRESULT OpenVideo(const wchar_t* source, ComPtr<IMFSourceReader>* reader) {
  ComPtr<IMFAttributes> attributes;
  HRESULT hr = MFCreateAttributes(&attributes, 1);
  if (FAILED(hr)) return hr;
  hr = attributes->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE);
  if (FAILED(hr)) return hr;
  hr = MFCreateSourceReaderFromURL(source, attributes.Get(),
                                   reader->ReleaseAndGetAddressOf());
  if (FAILED(hr)) return hr;
  const DWORD stream = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
  (*reader)->SetStreamSelection(
      static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS), FALSE);
  (*reader)->SetStreamSelection(stream, TRUE);
  ComPtr<IMFMediaType> wanted;
  hr = MFCreateMediaType(&wanted);
  if (FAILED(hr)) return hr;
  hr = wanted->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  if (FAILED(hr)) return hr;
  hr = wanted->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
  if (FAILED(hr)) return hr;
  return (*reader)->SetCurrentMediaType(stream, nullptr, wanted.Get());
}

bool ReadVideoFormat(IMFSourceReader* reader, VideoPicture* picture) {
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
