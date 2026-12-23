#include "video_area.h"

#include <flutter/standard_method_codec.h>

#include <cmath>

namespace {

constexpr wchar_t kClass[] = L"RIFE_VIDEO_AREA";

// mpv disables its window in ours, so that the mouse finds this one; it lets
// the mouse through to the window behind, Flutter's.
LRESULT CALLBACK Procedure(HWND window, UINT message, WPARAM wparam,
                           LPARAM lparam) {
  if (message == WM_NCHITTEST) return HTTRANSPARENT;
  return DefWindowProc(window, message, wparam, lparam);
}

}  // namespace

VideoArea::VideoArea(HWND window, flutter::FlutterViewController* controller)
    : window_(window),
      view_(controller->view()->GetNativeWindow()),
      channel_(std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          controller->engine()->messenger(), "video_area",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler(
      [this](const Call& call, std::unique_ptr<Result> result) {
        Respond(call, std::move(result));
      });
}

void VideoArea::Respond(const Call& call, std::unique_ptr<Result> result) {
  if (call.method_name() == "create") {
    if (!area_) Create();
    // All handles fit into 32 bits, and mpv takes no negative number
    const auto handle = static_cast<uint32_t>(reinterpret_cast<uintptr_t>(area_));
    return result->Success(flutter::EncodableValue(static_cast<int64_t>(handle)));
  }
  if (call.method_name() == "place") {
    const auto& place = std::get<flutter::EncodableList>(*call.arguments());
    const auto logical = [&](size_t i) { return std::get<int32_t>(place[i]); };
    const double scale = GetDpiForWindow(view_) / 96.0;
    const auto pixels = [&](int32_t edge) {
      return static_cast<int>(std::lround(edge * scale));
    };
    const int left = pixels(logical(0)), top = pixels(logical(1));
    SetWindowPos(area_, HWND_TOP, left, top,
                 pixels(logical(0) + logical(2)) - left,
                 pixels(logical(1) + logical(3)) - top,
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
    return result->Success();
  }
  if (call.method_name() == "hide") {
    ShowWindow(area_, SW_HIDE);
    return result->Success();
  }
  if (call.method_name() == "setFullScreen") {
    SetFullScreen(std::get<bool>(*call.arguments()));
    return result->Success();
  }
  result->NotImplemented();
}

void VideoArea::Create() {
  WNDCLASS window_class = {};
  window_class.lpszClassName = kClass;
  window_class.lpfnWndProc = Procedure;
  window_class.hInstance = GetModuleHandle(nullptr);
  window_class.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
  RegisterClass(&window_class);
  // Inside Flutter's window, which takes the dropped files: Windows looks for
  // that window from the one under the mouse outwards.
  area_ = CreateWindow(kClass, nullptr, WS_CHILD | WS_CLIPCHILDREN, 0, 0, 1, 1,
                       view_, nullptr, window_class.hInstance, nullptr);
}

void VideoArea::SetFullScreen(bool on) {
  if (on == full_screen_) return;
  full_screen_ = on;
  const LONG_PTR style = GetWindowLongPtr(window_, GWL_STYLE);
  if (on) {
    GetWindowPlacement(window_, &placement_);
    MONITORINFO monitor = {sizeof(monitor)};
    GetMonitorInfo(MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST),
                   &monitor);
    const RECT& r = monitor.rcMonitor;
    SetWindowLongPtr(window_, GWL_STYLE, style & ~WS_OVERLAPPEDWINDOW);
    SetWindowPos(window_, HWND_TOP, r.left, r.top, r.right - r.left,
                 r.bottom - r.top, SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  } else {
    SetWindowLongPtr(window_, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
    SetWindowPlacement(window_, &placement_);
    SetWindowPos(window_, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
  }
}
