#ifndef RUNNER_READER_CHANNEL_H_
#define RUNNER_READER_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// The Windows side of the `app.paddlefish/reader` channel: reads the words in a
// picture with the text reader that is part of Windows. Nothing leaves the
// computer.
class ReaderChannel {
 public:
  // Posted to the window when something has been read. Channels may only be
  // answered on the window's own thread.
  static constexpr UINT kDone = WM_APP + 1;

  ReaderChannel(flutter::BinaryMessenger* messenger, HWND window);

  // Hands over everything that has been read.
  void Answer();

 private:
  using Value = flutter::EncodableValue;
  struct Finished;

  HWND window_;
  std::shared_ptr<Finished> finished_;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
};

#endif  // RUNNER_READER_CHANNEL_H_
