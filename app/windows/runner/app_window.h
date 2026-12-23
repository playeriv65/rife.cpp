#ifndef RUNNER_APP_WINDOW_H_
#define RUNNER_APP_WINDOW_H_

#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// Lets Flutter control its window, and leave a part of it to another program
// that shows a video there; mouse, keys and dropped files go through that to
// Flutter. The channel "app_window": lib/src/desktop/native_window.dart.
class AppWindow {
 public:
  AppWindow(HWND window, flutter::FlutterViewController* controller);

  // Of the top-level window: tells Flutter when the user drags it or its edge.
  void Watch(UINT message);

 private:
  using Call = flutter::MethodCall<flutter::EncodableValue>;
  using Result = flutter::MethodResult<flutter::EncodableValue>;

  void Respond(const Call& call, std::unique_ptr<Result> result);
  void Create();
  void SetFullScreen(bool on);

  HWND window_;  // the top-level one
  HWND view_;    // Flutter's
  HWND area_ = nullptr;
  bool full_screen_ = false;
  bool dragged_ = false;
  WINDOWPLACEMENT placement_ = {sizeof(placement_)};  // before full screen
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_APP_WINDOW_H_
