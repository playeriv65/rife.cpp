#include "app_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>

#include <cmath>
#include <string>

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

namespace {

constexpr wchar_t kClass[] = L"RIFE_PICTURE";

// mpv disables its window in ours, so that the mouse finds this one; it lets
// the mouse through to the window behind, Flutter's.
LRESULT CALLBACK Procedure(HWND window, UINT message, WPARAM wparam,
                           LPARAM lparam) {
  if (message == WM_NCHITTEST) return HTTRANSPARENT;
  return DefWindowProc(window, message, wparam, lparam);
}

}  // namespace

AppWindow::AppWindow(HWND window, flutter::FlutterViewController* controller)
    : window_(window),
      view_(controller->view()->GetNativeWindow()),
      channel_(std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          controller->engine()->messenger(), "app_window",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler(
      [this](const Call& call, std::unique_ptr<Result> result) {
        Respond(call, std::move(result));
      });
}

void AppWindow::Respond(const Call& call, std::unique_ptr<Result> result) {
  if (call.method_name() == "createPicture") {
    if (!area_) Create();
    // All handles fit into 32 bits, and mpv takes no negative number
    const auto handle = static_cast<uint32_t>(reinterpret_cast<uintptr_t>(area_));
    return result->Success(flutter::EncodableValue(static_cast<int64_t>(handle)));
  }
  if (call.method_name() == "placePicture") {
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
  if (call.method_name() == "hidePicture") {
    ShowWindow(area_, SW_HIDE);
    return result->Success();
  }
  if (call.method_name() == "setFullScreen") {
    SetFullScreen(std::get<bool>(*call.arguments()));
    return result->Success();
  }
  if (call.method_name() == "setTitle") {
    const std::string& title = std::get<std::string>(*call.arguments());
    const int length = static_cast<int>(title.size());
    std::wstring wide(
        MultiByteToWideChar(CP_UTF8, 0, title.data(), length, nullptr, 0), 0);
    MultiByteToWideChar(CP_UTF8, 0, title.data(), length, wide.data(),
                        static_cast<int>(wide.size()));
    SetWindowText(window_, wide.c_str());
    return result->Success();
  }
  if (call.method_name() == "setDark") {
    if (std::get<bool>(*call.arguments())) {
      const BOOL dark = TRUE;
      DwmSetWindowAttribute(window_, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark,
                            sizeof(dark));
    } else {
      SendMessage(window_, WM_DWMCOLORIZATIONCOLORCHANGED, 0, 0);
    }
    return result->Success();
  }
  result->NotImplemented();
}

void AppWindow::Watch(UINT message) {
  const char* drag = nullptr;
  if (message == WM_EXITSIZEMOVE) drag = "none";
  if (message == WM_MOVING && !dragged_) drag = "move";
  if (message == WM_SIZING && !dragged_) drag = "size";
  if (!drag) return;
  dragged_ = message != WM_EXITSIZEMOVE;
  channel_->InvokeMethod("dragged",
                         std::make_unique<flutter::EncodableValue>(drag));
}

void AppWindow::Create() {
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

void AppWindow::SetFullScreen(bool on) {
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
