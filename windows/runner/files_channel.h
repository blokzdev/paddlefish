#ifndef RUNNER_FILES_CHANNEL_H_
#define RUNNER_FILES_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <string>
#include <vector>

// The Windows side of the `app.paddlefish/files` channel: files dropped on the
// window, and the system print dialog.
class FilesChannel {
 public:
  FilesChannel(flutter::BinaryMessenger* messenger, HWND window);

  // Tells the app about files dropped on the window. Takes ownership of |drop|.
  void OnDrop(HDROP drop);

 private:
  using Value = flutter::EncodableValue;

  // Shows the print dialog. Answers with a device context the app must delete,
  // or null if the user backs out.
  void ChoosePrinter(int page_count, int page,
                     std::unique_ptr<flutter::MethodResult<Value>> result);

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
};

#endif  // RUNNER_FILES_CHANNEL_H_
