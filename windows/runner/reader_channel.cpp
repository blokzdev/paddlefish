#include "reader_channel.h"

#include <flutter/standard_method_codec.h>

#include <cmath>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#pragma warning(push, 0)
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Security.Cryptography.h>
#include <winrt/Windows.Storage.Streams.h>
#pragma warning(pop)

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using winrt::Windows::Graphics::Imaging::BitmapPixelFormat;
using winrt::Windows::Graphics::Imaging::SoftwareBitmap;
using winrt::Windows::Media::Ocr::OcrEngine;
using winrt::Windows::Security::Cryptography::CryptographicBuffer;

struct Outcome {
  EncodableValue seen;
  std::string problem;
};

// A reader for the languages the person uses, or else for any there is.
OcrEngine FindReader() {
  if (auto reader = OcrEngine::TryCreateFromUserProfileLanguages()) {
    return reader;
  }
  for (const auto& language : OcrEngine::AvailableRecognizerLanguages()) {
    if (auto reader = OcrEngine::TryCreateFromLanguage(language)) {
      return reader;
    }
  }
  return nullptr;
}

// |pixels| are shades of gray, one byte each.
Outcome Read(const std::vector<uint8_t>& pixels, int width, int height) {
  const OcrEngine reader = FindReader();
  if (!reader) {
    return {{},
            "Windows has no text reader installed. Add a language with "
            "\"Optical character recognition\" in Settings, under Time & "
            "language."};
  }
  const auto picture = SoftwareBitmap::CreateCopyFromBuffer(
      CryptographicBuffer::CreateFromByteArray(pixels),
      BitmapPixelFormat::Gray8, width, height);
  const auto seen = reader.RecognizeAsync(picture).get();

  // On a tilted picture, boxes are given as if it had been turned straight
  // around its middle first.
  const auto tilt = seen.TextAngle();
  const double angle = tilt ? tilt.Value() * 3.14159265358979 / 180 : 0;
  const double turn_x = std::cos(angle), turn_y = std::sin(angle);

  EncodableList words;
  std::vector<int32_t> lines;
  std::vector<double> corners;
  int32_t number = 0;
  for (const auto& line : seen.Lines()) {
    for (const auto& word : line.Words()) {
      const auto box = word.BoundingRect();
      words.emplace_back(winrt::to_string(word.Text()));
      lines.push_back(number);
      const std::pair<double, double> points[] = {
          {box.X, box.Y},
          {box.X + box.Width, box.Y},
          {box.X + box.Width, box.Y + box.Height},
          {box.X, box.Y + box.Height},
      };
      for (const auto& [px, py] : points) {
        const double x = px - width / 2.0, y = py - height / 2.0;
        corners.push_back(width / 2.0 + x * turn_x - y * turn_y);
        corners.push_back(height / 2.0 + x * turn_y + y * turn_x);
      }
    }
    ++number;
  }
  return {EncodableValue(EncodableMap{
              {EncodableValue("words"), EncodableValue(std::move(words))},
              {EncodableValue("lines"), EncodableValue(std::move(lines))},
              {EncodableValue("corners"), EncodableValue(std::move(corners))},
          }),
          ""};
}

}  // namespace

// Outlives the channel if the window closes while a page is being read.
struct ReaderChannel::Finished {
  std::mutex lock;
  std::vector<
      std::pair<std::unique_ptr<flutter::MethodResult<Value>>, Outcome>>
      all;
};

ReaderChannel::ReaderChannel(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window),
      finished_(std::make_shared<Finished>()),
      channel_(std::make_unique<flutter::MethodChannel<Value>>(
          messenger, "app.paddlefish/reader",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto* arguments = std::get_if<EncodableMap>(call.arguments());
    if (call.method_name() != "read" || !arguments) {
      result->NotImplemented();
      return;
    }
    auto pixels =
        std::get<std::vector<uint8_t>>(arguments->at(Value("pixels")));
    const int width = std::get<int32_t>(arguments->at(Value("width")));
    const int height = std::get<int32_t>(arguments->at(Value("height")));
    std::thread([pixels = std::move(pixels), width, height, window = window_,
                 finished = finished_, result = std::move(result)]() mutable {
      Outcome outcome;
      try {
        winrt::init_apartment();
        outcome = Read(pixels, width, height);
      } catch (const winrt::hresult_error&) {
        outcome.problem = "The text on this page could not be read.";
      }
      {
        const std::lock_guard<std::mutex> hold(finished->lock);
        finished->all.emplace_back(std::move(result), std::move(outcome));
      }
      ::PostMessage(window, kDone, 0, 0);
    }).detach();
  });
}

void ReaderChannel::Answer() {
  decltype(finished_->all) all;
  {
    const std::lock_guard<std::mutex> hold(finished_->lock);
    all.swap(finished_->all);
  }
  for (auto& [result, outcome] : all) {
    if (outcome.problem.empty()) {
      result->Success(outcome.seen);
    } else {
      result->Error("reader", outcome.problem);
    }
  }
}
