#ifndef RUNNER_VIDEO_AREA_H_
#define RUNNER_VIDEO_AREA_H_

#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// A native window over a part of the Flutter view, in which another program
// shows a video. Mouse, keys and dropped files go through it to Flutter. The
// channel "video_area" controls it: lib/src/desktop/window_video_area.dart.
class VideoArea {
 public:
  VideoArea(HWND window, flutter::FlutterViewController* controller);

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
  WINDOWPLACEMENT placement_ = {sizeof(placement_)};  // before full screen
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_VIDEO_AREA_H_
