#ifndef RUNNER_APP_WINDOW_H_
#define RUNNER_APP_WINDOW_H_

#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <vector>

// Lets Flutter control its window, and leave a part of it to another program
// that shows a video there; mouse, keys and dropped files go through that to
// Flutter. The channel "app_window": lib/src/desktop/native_window.dart.
class AppWindow {
 public:
  AppWindow(HWND window, flutter::FlutterViewController* controller);
  ~AppWindow();

  // Messages of the top-level window: what the user drags.
  void Watch(UINT message, WPARAM wparam);

 private:
  using Call = flutter::MethodCall<flutter::EncodableValue>;
  using Result = flutter::MethodResult<flutter::EncodableValue>;

  void Respond(const Call& call, std::unique_ptr<Result> result);
  void Create();
  void PlaceArea(const RECT& place);
  void Stretch(int width, int height);
  void LayOut();
  static LRESULT CALLBACK ViewProcedure(HWND window, UINT message,
                                        WPARAM wparam, LPARAM lparam,
                                        UINT_PTR id, DWORD_PTR self);
  bool CopyPicture(int width, int height, const std::vector<uint8_t>& pixels);
  void SetFullScreen(bool on);
  void SetSmall(const double* ratio);

  HWND window_;  // the top-level one
  HWND view_;    // Flutter's
  HWND area_ = nullptr;
  bool full_screen_ = false;
  bool dragged_ = false;
  // While an edge is dragged Flutter keeps the size `laid_out_`: it makes its
  // surface anew for every other one, and the window would wait for that at
  // every step. Windows stretches its last frame meanwhile.
  bool sizing_ = false;
  SIZE laid_out_ = {};
  RECT place_ = {};  // of the picture in that size
  WINDOWPLACEMENT placement_ = {sizeof(placement_)};  // before full screen
  bool small_ = false;
  WINDOWPLACEMENT before_small_ = {sizeof(before_small_)};
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_APP_WINDOW_H_
