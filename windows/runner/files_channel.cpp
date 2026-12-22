#include "files_channel.h"

#include <commdlg.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include "utils.h"

FilesChannel::FilesChannel(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window),
      channel_(std::make_unique<flutter::MethodChannel<Value>>(
          messenger, "app.paddlefish/files",
          &flutter::StandardMethodCodec::GetInstance())) {
  ::DragAcceptFiles(window_, TRUE);
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "choosePrinter") {
      const auto* pages = std::get_if<int32_t>(call.arguments());
      ChoosePrinter(pages ? *pages : 1, std::move(result));
    } else {
      result->NotImplemented();
    }
  });
}

void FilesChannel::OnDrop(HDROP drop) {
  flutter::EncodableList paths;
  const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; ++i) {
    std::wstring path(::DragQueryFileW(drop, i, nullptr, 0), L'\0');
    ::DragQueryFileW(drop, i, path.data(), static_cast<UINT>(path.size() + 1));
    paths.emplace_back(Utf8FromUtf16(path.c_str()));
  }
  ::DragFinish(drop);
  channel_->InvokeMethod("incoming", std::make_unique<Value>(paths));
}

void FilesChannel::ChoosePrinter(
    int page_count, std::unique_ptr<flutter::MethodResult<Value>> result) {
  PRINTPAGERANGE range = {1, static_cast<DWORD>(page_count)};
  PRINTDLGEXW dialog = {};
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = window_;
  dialog.Flags = PD_RETURNDC | PD_USEDEVMODECOPIESANDCOLLATE | PD_NOSELECTION |
                 PD_NOCURRENTPAGE;
  dialog.nMaxPageRanges = 1;
  dialog.lpPageRanges = &range;
  dialog.nMinPage = 1;
  dialog.nMaxPage = page_count;
  dialog.nCopies = 1;
  dialog.nStartPage = START_PAGE_GENERAL;

  const HRESULT shown = ::PrintDlgExW(&dialog);
  if (dialog.hDevMode) ::GlobalFree(dialog.hDevMode);
  if (dialog.hDevNames) ::GlobalFree(dialog.hDevNames);
  if (FAILED(shown)) {
    result->Error("print", "No printer is set up on this computer.");
    return;
  }
  if (dialog.dwResultAction != PD_RESULT_PRINT || !dialog.hDC) {
    if (dialog.hDC) ::DeleteDC(dialog.hDC);
    result->Success();
    return;
  }

  const bool some = (dialog.Flags & PD_PAGENUMS) && dialog.nPageRanges > 0;
  const HDC dc = dialog.hDC;
  result->Success(Value(flutter::EncodableMap{
      {Value("dc"), Value(static_cast<int64_t>(reinterpret_cast<intptr_t>(dc)))},
      {Value("width"), Value(::GetDeviceCaps(dc, HORZRES))},
      {Value("height"), Value(::GetDeviceCaps(dc, VERTRES))},
      {Value("dpiX"), Value(::GetDeviceCaps(dc, LOGPIXELSX))},
      {Value("dpiY"), Value(::GetDeviceCaps(dc, LOGPIXELSY))},
      {Value("from"), Value(some ? static_cast<int>(range.nFromPage) : 1)},
      {Value("to"), Value(some ? static_cast<int>(range.nToPage) : page_count)},
  }));
}
